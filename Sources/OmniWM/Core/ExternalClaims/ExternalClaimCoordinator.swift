// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMExternalClaims
import os

@MainActor
final class ExternalClaimCoordinator {
    struct HeldWindow: Equatable {
        let token: WindowToken
        let axRef: AXWindowRef
        let originalState: WindowState?
    }

    private struct PendingAdoption {
        let releasedAt: UInt64
        var lastFrame: CGRect?
        var lastFrameChangeAt: UInt64
    }

    private struct PendingRestore {
        let state: WindowState
        let axRef: AXWindowRef
    }

    private struct Acknowledged {
        let generation: UInt64
        let skipped: [ExternalClaimSkippedResource]
    }

    private weak var controller: WMController?
    private let store: ExternalClaimStore
    private let watcher: ExternalClaimWatcher
    private var displayResolver = ExternalClaimDisplayResolver()
    private let logger = Logger(subsystem: "com.barut.OmniWM", category: "ExternalClaims")

    private(set) var isEnabled = false
    private var heldWindows: [WindowToken: HeldWindow] = [:]
    private var pendingRestores: [WindowToken: PendingRestore] = [:]
    private var windowBindings: [ExternalClaimWindowKey: AXWindowRef] = [:]
    private var pendingWindowKeys: Set<ExternalClaimWindowKey> = []
    private var previouslyClaimedWindowKeys: Set<ExternalClaimWindowKey> = []
    private var retiredWindowKeys: Set<ExternalClaimWindowKey> = []
    private(set) var resolvedDisplayClaims: [ExternalClaimDisplay] = []
    private(set) var unresolvedReservationReasons: [UUID: String] = [:]
    private var acknowledged: [UUID: Acknowledged] = [:]
    private var acknowledgementTask: Task<Void, Never>?
    private var pendingAdoptions: [WindowToken: PendingAdoption] = [:]
    private var adoptionTask: Task<Void, Never>?
    var adoptionFrameReader: (AXWindowRef) -> CGRect? = { AXWindowService.fastFrame($0) }
    var adoptionClock: () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
    var rawMonitorProvider: () -> [Monitor] = { Monitor.rawCurrent() }
    var mainDisplayIDProvider: () -> UInt32 = { CGMainDisplayID() }

    init(controller: WMController, store: ExternalClaimStore = ExternalClaimStore()) {
        self.controller = controller
        self.store = store
        watcher = ExternalClaimWatcher(store: store)
    }

    var snapshot: ExternalClaimSnapshot {
        store.snapshot
    }

    var currentSession: UUID? {
        store.currentSession
    }

    var heldWindowCount: Int {
        heldWindows.count
    }

    var boundWindowClaimCount: Int {
        windowBindings.count
    }

    var unboundWindowClaims: [ExternalClaimWindow] {
        snapshot.windows.filter {
            windowBindings[ExternalClaimWindowKey(id: $0.id, ownerPID: $0.ownerPID)] == nil
        }
    }

    func heldWindow(for token: WindowToken) -> HeldWindow? {
        heldWindows[token]
    }

    func restoreHint(for token: WindowToken, axRef: AXWindowRef) -> WindowState? {
        guard let pending = pendingRestores[token],
              sameAXWindowIdentity(pending.axRef, axRef),
              controller?.workspaceManager.descriptor(for: pending.state.workspaceId) != nil
        else { return nil }
        return pending.state
    }

    func consumeRestoreHint(for token: WindowToken, axRef: AXWindowRef) {
        guard let pending = pendingRestores[token],
              sameAXWindowIdentity(pending.axRef, axRef)
        else { return }
        pendingRestores.removeValue(forKey: token)
    }

    func bindWindowForTesting(
        _ key: ExternalClaimWindowKey,
        axRef: AXWindowRef,
        snapshot: ExternalClaimSnapshot
    ) {
        windowBindings[key] = axRef
        pendingWindowKeys.remove(key)
        installResolvedGate(snapshot)
    }

    var pendingAdoptionCount: Int {
        pendingAdoptions.count
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        guard !isEnabled else { return }
        do {
            cancelAcknowledgementWork()
            cancelAdoptionWork()
            acknowledged = [:]
            let snapshot = try store.start()
            ExternalClaimGate.shared.install(snapshot)
            do {
                try watcher.start { [weak self] snapshot in
                    self?.applyAcceptedSnapshot(snapshot)
                }
            } catch {
                _ = store.stop()
                ExternalClaimGate.shared.install(.empty)
                throw error
            }
            isEnabled = true
            displayResolver.reset(session: store.currentSession)
            refreshWindowBindings(snapshot)
            installResolvedGate(snapshot)
            handleClaimsChanged(revision: snapshot.revision)
        } catch {
            isEnabled = false
            displayResolver.reset(session: nil)
            resolvedDisplayClaims = []
            unresolvedReservationReasons = [:]
            clearWindowBindings()
            ExternalClaimGate.shared.install(.empty)
            logger.error("Could not start external claims")
        }
    }

    func stop() {
        guard isEnabled else { return }
        cancelAcknowledgementWork()
        cancelAdoptionWork()
        watcher.stop()
        let snapshot = store.stop()
        acknowledged = [:]
        displayResolver.reset(session: nil)
        resolvedDisplayClaims = []
        unresolvedReservationReasons = [:]
        clearWindowBindings()
        pendingAdoptions = [:]
        ExternalClaimGate.shared.install(snapshot)
        isEnabled = false
        EventIntake.post(.externalClaimsChanged(revision: snapshot.revision))
    }

    func applyAcceptedSnapshot(_ snapshot: ExternalClaimSnapshot) {
        guard snapshot.revision == store.snapshot.revision else { return }
        cancelAcknowledgementWork()
        let producerIDs = Set(snapshot.producers.map(\.identity.id))
        acknowledged = acknowledged.filter { producerIDs.contains($0.key) }
        refreshWindowBindings(snapshot)
        installResolvedGate(snapshot)
        EventIntake.post(.externalClaimsChanged(revision: snapshot.revision))
    }

    func handleClaimsChanged(revision: UInt64) {
        guard revision == store.snapshot.revision else { return }
        if isEnabled {
            withholdManagedWindowsIfNeeded()
        }
        restoreReleasedHeldWindowsIfNeeded()
        controller?.reconcileExternalClaimTopology()
        if isEnabled {
            scheduleAcknowledgements()
        }
    }

    func refreshDisplayResolution() {
        guard isEnabled else { return }
        installResolvedGate(store.snapshot)
        scheduleAcknowledgements()
    }

    private func cancelAcknowledgementWork() {
        acknowledgementTask?.cancel()
        acknowledgementTask = nil
    }

    func scheduleAcknowledgements() {
        acknowledgementTask?.cancel()
        acknowledgementTask = nil
        guard isEnabled, controller?.hasStartedServices == true else { return }
        let revision = store.snapshot.revision
        acknowledgementTask = Task { @MainActor [weak self] in
            for _ in 0 ..< 200 {
                guard let self, !Task.isCancelled, self.isEnabled else { return }
                let snapshot = self.store.snapshot
                guard snapshot.revision == revision else { return }
                self.refreshWindowBindings(snapshot)
                self.installResolvedGate(snapshot)
                let waiting = self.writeReadyAcknowledgements(snapshot)
                if !waiting { return }
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return
                }
            }
        }
    }

    @discardableResult
    func writeReadyAcknowledgements(_ snapshot: ExternalClaimSnapshot) -> Bool {
        guard store.currentSession != nil, let controller else { return false }
        let mainDisplayID = mainDisplayIDProvider()
        let rawMonitors = rawMonitorProvider()
        var anyWaiting = false
        let producerIDs = Set(snapshot.producers.map(\.identity.id))
        acknowledged = acknowledged.filter { producerIDs.contains($0.key) }

        for producer in snapshot.producers {
            var skipped = skippedDisplays(
                producer.displays, rawMonitors: rawMonitors, mainDisplayID: mainDisplayID
            )
            var waiting = false

            for reservation in producer.displayReservations {
                if let reason = unresolvedReservationReasons[reservation.token] {
                    skipped.append(ExternalClaimSkippedResource(
                        kind: .reservation, token: reservation.token, reason: reason
                    ))
                }
            }
            for reservation in producer.windowOwnerReservations {
                if let reason = ExternalClaimGate.shared.unresolvedOwnerReservationReason(
                    token: reservation.token
                ) {
                    skipped.append(ExternalClaimSkippedResource(
                        kind: .reservation, token: reservation.token, reason: reason
                    ))
                }
            }
            for window in producer.windows {
                let key = ExternalClaimWindowKey(id: window.id, ownerPID: window.ownerPID)
                if windowBindings[key] == nil {
                    if pendingWindowKeys.contains(key) {
                        waiting = true
                        continue
                    }
                    skipped.append(ExternalClaimSkippedResource(
                        kind: .window, id: window.id, ownerPID: window.ownerPID,
                        reason: "windowNotPresent"
                    ))
                    continue
                }
                let token = WindowToken(pid: window.ownerPID, windowId: Int(window.id))
                if !ExternalClaimGate.shared.skyLightMoveIsSettled(
                    windowID: window.id,
                    observedBounds: SkyLight.shared.getWindowBounds(window.id)
                ) {
                    waiting = true
                    continue
                }
                if controller.axManager.isAwaitingFrameWrite(Int(window.id))
                    || WindowFocusDispatcher.shared.hasPendingSubmission(
                        ownerPID: window.ownerPID, windowID: Int(window.id)
                    )
                    || AppAXContextRegistry.contexts[window.ownerPID]?
                    .hasPendingRetryRaise(for: Int(window.id)) == true
                    || controller.intentLedger.activeManagedRequest(for: token) != nil
                {
                    waiting = true
                }
            }

            if waiting {
                anyWaiting = true
                continue
            }
            let previous = acknowledged[producer.identity.id]
            if previous?.generation == producer.generation, previous?.skipped == skipped {
                continue
            }
            if store.writeAcknowledgement(
                producerID: producer.identity.id,
                generation: producer.generation,
                skipped: skipped
            ) {
                acknowledged[producer.identity.id] = Acknowledged(
                    generation: producer.generation, skipped: skipped
                )
            } else {
                anyWaiting = true
            }
        }
        return anyWaiting
    }

    private func skippedDisplays(
        _ claims: [ExternalClaimDisplay],
        rawMonitors: [Monitor],
        mainDisplayID: UInt32
    ) -> [ExternalClaimSkippedResource] {
        claims.compactMap { display in
            if display.id == mainDisplayID {
                return ExternalClaimSkippedResource(
                    kind: .display, id: display.id, reason: "mainDisplay"
                )
            }
            guard let raw = rawMonitors.first(where: { $0.displayId == display.id }) else {
                return ExternalClaimSkippedResource(
                    kind: .display, id: display.id, reason: "displayNotPresent"
                )
            }
            guard display.matches(
                id: raw.displayId,
                uuid: raw.displayUUID.flatMap(UUID.init(uuidString:))
            ) else {
                return ExternalClaimSkippedResource(
                    kind: .display, id: display.id, reason: "displayMismatch"
                )
            }
            return nil
        }
    }

    @discardableResult
    func holdIfClaimed(
        token: WindowToken,
        axRef: AXWindowRef,
        allowingOwnerReservation: Bool = false
    ) -> Bool {
        refreshBeforeAdmissionDecision()
        let key = ExternalClaimWindowKey(
            id: UInt32(axRef.windowId), ownerPID: token.pid
        )
        if let held = heldWindows[token] {
            if sameAXWindowIdentity(held.axRef, axRef) {
                return true
            }
            heldWindows.removeValue(forKey: token)
            pendingAdoptions.removeValue(forKey: token)
            if let restore = pendingRestores[token],
               !sameAXWindowIdentity(restore.axRef, axRef)
            {
                pendingRestores.removeValue(forKey: token)
            }
        }
        if let restore = pendingRestores[token],
           !sameAXWindowIdentity(restore.axRef, axRef)
        {
            pendingRestores.removeValue(forKey: token)
        }
        if let bound = windowBindings[key], !sameAXWindowIdentity(bound, axRef) {
            windowBindings.removeValue(forKey: key)
            pendingWindowKeys.remove(key)
            retiredWindowKeys.insert(key)
            installResolvedGate(store.snapshot)
            return false
        }
        let claimed = ExternalClaimGate.shared.claims(window: axRef)
        let ownerReserved = !claimed && allowingOwnerReservation
            && controller?.workspaceManager.entry(forWindowId: token.windowId) == nil
            && ExternalClaimGate.shared.reserveNewWindowForOwner(axRef, ownerPID: token.pid)
        guard claimed || ownerReserved else { return false }
        logger.debug(
            "Held new window \(token.windowId) of pid \(token.pid), owner reservation: \(ownerReserved)"
        )
        if let held = heldWindows[token], sameAXWindowIdentity(held.axRef, axRef) {
            return true
        }
        heldWindows[token] = HeldWindow(
            token: token,
            axRef: axRef,
            originalState: controller?.workspaceManager.entry(for: token)
        )
        return true
    }

    /// A producer can write a claim and the watcher can post its main-actor
    /// callback after admission has already begun. The admission decision
    /// reads the directory itself so the decision cannot use a stale snapshot.
    private func refreshBeforeAdmissionDecision() {
        guard isEnabled else { return }
        let snapshot = store.refreshNow()
        guard snapshot.revision != ExternalClaimGate.shared.snapshot().revision else { return }
        applyAcceptedSnapshot(snapshot)
    }

    // An inactive native space must not defer a new window before the claim
    // gate sees its external claim or live owner reservation.
    func claimsNewWindowAdmission(windowId: UInt32, ownerPID: pid_t) -> Bool {
        guard let controller, isEnabled,
              controller.workspaceManager.entry(forWindowId: Int(windowId)) == nil
        else { return false }
        refreshBeforeAdmissionDecision()
        return ExternalClaimGate.shared.claims(windowID: windowId, ownerPID: ownerPID)
            || ExternalClaimGate.shared.hasOwnerReservation(ownerPID: ownerPID)
    }

    func withholdManagedWindowsIfNeeded() {
        guard let controller, isEnabled else { return }
        let claimed = controller.workspaceManager.allEntries().filter { entry in
            guard let axRef = entry.axRef else { return false }
            return ExternalClaimGate.shared.claims(window: axRef)
        }
        guard !claimed.isEmpty else { return }

        for entry in claimed {
            guard let axRef = entry.axRef else { continue }
            pendingAdoptions.removeValue(forKey: entry.token)
            heldWindows[entry.token] = HeldWindow(
                token: entry.token,
                axRef: axRef,
                originalState: entry
            )
        }

        var affectedWorkspaces: Set<WorkspaceDescriptor.ID> = []
        controller.workspaceManager.withEngineMutationScope(label: "external_claim_hold") {
            for entry in claimed {
                switch controller.workspaceManager.activeLayoutKind(for: entry.workspaceId) {
                case .niri:
                    controller.niriEngine?.removeWindow(
                        token: entry.token, in: entry.workspaceId
                    )
                case .dwindle:
                    controller.dwindleEngine?.removeWindow(
                        token: entry.token, from: entry.workspaceId
                    )
                }
                if controller.workspaceManager.removeWindowForExternalHold(
                    pid: entry.pid, windowId: entry.windowId
                ) != nil {
                    affectedWorkspaces.insert(entry.workspaceId)
                }
            }
        }
        if !affectedWorkspaces.isEmpty {
            controller.layoutRefreshController.requestRelayout(
                reason: .layoutConfigChanged,
                affectedWorkspaceIds: affectedWorkspaces
            )
        }
    }

    func restoreReleasedHeldWindowsIfNeeded() {
        guard controller != nil else { return }
        for (token, held) in heldWindows {
            if ExternalClaimGate.shared.claims(window: held.axRef) {
                pendingAdoptions.removeValue(forKey: token)
                continue
            }
            if pendingAdoptions[token] == nil {
                let now = adoptionClock()
                pendingAdoptions[token] = PendingAdoption(
                    releasedAt: now,
                    lastFrame: adoptionFrameReader(held.axRef),
                    lastFrameChangeAt: now
                )
            }
        }
        startAdoptionTaskIfNeeded()
    }

    private func startAdoptionTaskIfNeeded() {
        guard adoptionTask == nil, !pendingAdoptions.isEmpty else { return }
        adoptionTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.pendingAdoptions.isEmpty {
                    self.adoptionTask = nil
                    return
                }
                self.adoptReadyWindows()
                do {
                    try await Task.sleep(for: .milliseconds(100))
                } catch {
                    return
                }
            }
        }
    }

    func adoptReadyWindows() {
        guard let controller else { return }
        let now = adoptionClock()
        let eligibleMonitors = Monitor.current()
        var adoptedAny = false

        for (token, var adoption) in pendingAdoptions {
            guard let held = heldWindows[token] else {
                pendingAdoptions.removeValue(forKey: token)
                continue
            }
            if ExternalClaimGate.shared.claims(window: held.axRef) {
                pendingAdoptions.removeValue(forKey: token)
                continue
            }
            if controller.workspaceManager.entry(for: token) != nil {
                pendingAdoptions.removeValue(forKey: token)
                heldWindows.removeValue(forKey: token)
                continue
            }
            guard let frame = adoptionFrameReader(held.axRef) else {
                pendingAdoptions.removeValue(forKey: token)
                heldWindows.removeValue(forKey: token)
                continue
            }
            if adoption.lastFrame != frame {
                adoption.lastFrame = frame
                adoption.lastFrameChangeAt = now
            }
            pendingAdoptions[token] = adoption
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let centerOnEligibleDisplay = eligibleMonitors.contains {
                $0.frame.contains(center)
            }
            let stableDuration = now &- adoption.lastFrameChangeAt
            let releasedDuration = now &- adoption.releasedAt
            let frameIsStable = stableDuration >= 100_000_000
            let fallbackElapsed = releasedDuration >= 1_000_000_000 && frameIsStable
            guard (centerOnEligibleDisplay && frameIsStable) || fallbackElapsed else { continue }

            if let originalState = held.originalState {
                pendingRestores[token] = PendingRestore(
                    state: originalState, axRef: held.axRef
                )
            }
            pendingAdoptions.removeValue(forKey: token)
            heldWindows.removeValue(forKey: token)
            adoptedAny = true
        }
        if adoptedAny {
            controller.layoutRefreshController.requestFullRescan(reason: .staleFullRescan)
        }
    }

    private func cancelAdoptionWork() {
        adoptionTask?.cancel()
        adoptionTask = nil
        pendingAdoptions = [:]
    }

    private func installResolvedGate(_ snapshot: ExternalClaimSnapshot) {
        let rawMonitors = rawMonitorProvider()
        let rawDisplays = rawMonitors.map(ExternalClaimRawDisplay.init(monitor:))
        let resolution = displayResolver.update(
            snapshot: snapshot,
            rawDisplays: rawDisplays,
            session: store.currentSession
        )
        resolvedDisplayClaims = resolution.boundDisplays
        unresolvedReservationReasons = resolution.unresolvedReservations
        ExternalClaimGate.shared.install(
            snapshot,
            reservedDisplays: resolution.boundDisplays,
            parkingObstacles: rawMonitors.map {
                ExternalClaimParkingObstacle(id: $0.id, frame: $0.frame)
            },
            windowBindings: windowBindings,
            pendingWindowKeys: pendingWindowKeys
        )
    }

    private func refreshWindowBindings(_ snapshot: ExternalClaimSnapshot) {
        let keys = Set(snapshot.windows.map {
            ExternalClaimWindowKey(id: $0.id, ownerPID: $0.ownerPID)
        })
        let removed = previouslyClaimedWindowKeys.subtracting(keys)
        retiredWindowKeys.subtract(removed)
        windowBindings = windowBindings.filter { keys.contains($0.key) }
        pendingWindowKeys.formIntersection(keys)
        previouslyClaimedWindowKeys = keys

        for key in keys where !retiredWindowKeys.contains(key) {
            let info = SkyLight.shared.queryWindowInfo(key.id)
            guard let info, info.pid == key.ownerPID else {
                if windowBindings[key] != nil || pendingWindowKeys.contains(key) {
                    windowBindings.removeValue(forKey: key)
                    pendingWindowKeys.remove(key)
                    retiredWindowKeys.insert(key)
                }
                continue
            }
            guard let axRef = AXWindowService.axWindowRef(
                for: key.id, pid: key.ownerPID
            ) else {
                pendingWindowKeys.insert(key)
                continue
            }
            if let existing = windowBindings[key], !sameAXWindowIdentity(existing, axRef) {
                windowBindings.removeValue(forKey: key)
                pendingWindowKeys.remove(key)
                retiredWindowKeys.insert(key)
                continue
            }
            windowBindings[key] = axRef
            pendingWindowKeys.remove(key)
        }
    }

    private func clearWindowBindings() {
        windowBindings = [:]
        pendingWindowKeys = []
        previouslyClaimedWindowKeys = []
        retiredWindowKeys = []
    }
}

extension WMController {
    func updateExternalClaimsEnabled(_ enabled: Bool) {
        externalClaimCoordinator.setEnabled(enabled)
    }

    func stopExternalClaims() {
        externalClaimCoordinator.stop()
    }

    func reconcileExternalClaimTopology() {
        guard hasStartedServices else { return }
        externalClaimCoordinator.refreshDisplayResolution()
        let current = Monitor.current()
        serviceLifecycleManager.monitorConfiguration.applyMonitorConfigurationChanged(
            currentMonitors: current
        )
    }
}
