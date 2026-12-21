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
        var provisional: ProvisionalHold?
    }

    struct ProvisionalHold: Equatable {
        let displayId: UInt32
        let deadline: UInt64
        let snapshotRevision: UInt64
    }

    private struct PendingAdoption {
        let releasedAt: UInt64
        var lastFrame: CGRect?
        var lastFrameChangeAt: UInt64
        var forcedReleaseAt: UInt64?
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
    private var provisionalHoldTask: Task<Void, Never>?
    private var releasedHeldWindows: [ExternalClaimWindowKey: AXWindowRef] = [:]
    var provisionalHoldDuration: UInt64 = 5_000_000_000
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
            cancelProvisionalHoldWork()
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
        cancelProvisionalHoldWork()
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
        let producerIDs = Set(snapshot.producers.map(\.identity.id))
        let acknowledgedCount = acknowledged.count
        acknowledged = acknowledged.filter { producerIDs.contains($0.key) }
        guard snapshot.revision == store.snapshot.revision else {
            if acknowledged.count != acknowledgedCount {
                scheduleAcknowledgements()
            }
            return
        }
        cancelAcknowledgementWork()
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

    // A matched display is claim authority for a new window on it until an
    // exact window claim arrives. Raw monitors matter here: `Monitor.current`
    // has already removed claimed displays from OmniWM's topology.
    private func effectiveClaimedDisplayId(containing frame: CGRect?) -> UInt32? {
        guard isEnabled,
              let frame = WindowAdmissionGeometryEvidence.usableFrame(frame)
        else { return nil }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let mainDisplayId = mainDisplayIDProvider()
        return rawMonitorProvider().first { monitor in
            monitor.displayId != mainDisplayId
                && !monitor.isMain
                && monitor.frame.contains(center)
                && ExternalClaimGate.shared.claims(
                    displayID: monitor.displayId,
                    uuid: monitor.displayUUID.flatMap(UUID.init(uuidString:)),
                    mainDisplayID: mainDisplayId
                )
        }?.displayId
    }

    private func canHoldProvisionally(
        token: WindowToken,
        axRef: AXWindowRef,
        frame: CGRect?
    ) -> UInt32? {
        guard let controller,
              controller.workspaceManager.entry(forWindowId: token.windowId) == nil,
              !controller.isOwnedWindow(windowNumber: token.windowId),
              let displayId = effectiveClaimedDisplayId(containing: frame)
        else { return nil }
        let key = ExternalClaimWindowKey(id: UInt32(axRef.windowId), ownerPID: token.pid)
        if let released = releasedHeldWindows[key], sameAXWindowIdentity(released, axRef) {
            return nil
        }
        return displayId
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
        allowingOwnerReservation: Bool = false,
        frame: CGRect? = nil,
        windowServerFrame: CGRect? = nil
    ) -> Bool {
        refreshBeforeAdmissionDecision()
        let key = ExternalClaimWindowKey(
            id: UInt32(axRef.windowId), ownerPID: token.pid
        )
        if let held = heldWindows[token] {
            if sameAXWindowIdentity(held.axRef, axRef) {
                promoteProvisionalHoldIfClaimed(token)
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
        if let released = releasedHeldWindows[key], !sameAXWindowIdentity(released, axRef) {
            releasedHeldWindows.removeValue(forKey: key)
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
        let provisionalDisplayId: UInt32?
        if claimed || ownerReserved || !isEnabled {
            provisionalDisplayId = nil
        } else {
            let appKitFrame = frame
                ?? windowServerFrame.flatMap {
                    WindowAdmissionGeometryEvidence.usableAppKitFrame(fromWindowServer: $0)
                }
                ?? adoptionFrameReader(axRef)
            provisionalDisplayId = canHoldProvisionally(
                token: token, axRef: axRef, frame: appKitFrame
            )
        }
        guard claimed || ownerReserved || provisionalDisplayId != nil else { return false }
        logger.debug(
            "Held new window \(token.windowId) of pid \(token.pid), owner reservation: \(ownerReserved), provisional display: \(provisionalDisplayId.map(String.init) ?? "none")"
        )
        if let held = heldWindows[token], sameAXWindowIdentity(held.axRef, axRef) {
            return true
        }
        let provisional = provisionalDisplayId.map {
            ProvisionalHold(
                displayId: $0,
                deadline: adoptionClock() &+ provisionalHoldDuration,
                snapshotRevision: store.snapshot.revision
            )
        }
        heldWindows[token] = HeldWindow(
            token: token,
            axRef: axRef,
            originalState: controller?.workspaceManager.entry(for: token),
            provisional: provisional
        )
        if provisional != nil {
            pendingAdoptions.removeValue(forKey: token)
            scheduleProvisionalHoldDeadline()
        }
        return true
    }

    // An exact window claim or a live owner reservation takes over a
    // provisional hold. The hold stays in place until the exact claim ends.
    @discardableResult
    private func promoteProvisionalHoldIfClaimed(_ token: WindowToken) -> Bool {
        guard let held = heldWindows[token], held.provisional != nil else { return false }
        if ExternalClaimGate.shared.claims(window: held.axRef) {
            heldWindows[token]?.provisional = nil
            pendingAdoptions.removeValue(forKey: token)
            return true
        }
        guard controller?.workspaceManager.entry(forWindowId: token.windowId) == nil,
              ExternalClaimGate.shared.hasOwnerReservation(ownerPID: token.pid),
              ExternalClaimGate.shared.reserveNewWindowForOwner(held.axRef, ownerPID: token.pid)
        else { return false }
        heldWindows[token]?.provisional = nil
        pendingAdoptions.removeValue(forKey: token)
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
    func claimsNewWindowAdmission(
        windowId: UInt32, ownerPID: pid_t, appKitFrame: CGRect? = nil
    ) -> Bool {
        guard let controller, isEnabled,
              controller.workspaceManager.entry(forWindowId: Int(windowId)) == nil
        else { return false }
        refreshBeforeAdmissionDecision()
        return ExternalClaimGate.shared.claims(windowID: windowId, ownerPID: ownerPID)
            || ExternalClaimGate.shared.hasOwnerReservation(ownerPID: ownerPID)
            || heldWindows[WindowToken(pid: ownerPID, windowId: Int(windowId))]?.provisional != nil
            || (effectiveClaimedDisplayId(containing: appKitFrame) != nil
                && !releasedHeldWindows.keys.contains {
                    $0.id == windowId && $0.ownerPID == ownerPID
                })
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
                originalState: entry,
                provisional: nil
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
        let snapshot = store.snapshot
        let now = adoptionClock()
        for (token, held) in heldWindows {
            if ExternalClaimGate.shared.claims(window: held.axRef) {
                if held.provisional != nil {
                    heldWindows[token]?.provisional = nil
                }
                pendingAdoptions.removeValue(forKey: token)
                continue
            }
            if let provisional = held.provisional {
                if promoteProvisionalHoldIfClaimed(token) {
                    pendingAdoptions.removeValue(forKey: token)
                    continue
                }
                guard now >= provisional.deadline
                    || snapshot.revision != provisional.snapshotRevision
                else { continue }
                heldWindows[token]?.provisional = nil
                markReleasedHeldWindow(token: token, axRef: held.axRef)
            } else if pendingAdoptions[token] == nil {
                markReleasedHeldWindow(token: token, axRef: held.axRef)
            }
            if pendingAdoptions[token] == nil {
                pendingAdoptions[token] = PendingAdoption(
                    releasedAt: now,
                    lastFrame: adoptionFrameReader(held.axRef),
                    lastFrameChangeAt: now,
                    forcedReleaseAt: held.provisional != nil
                        ? now &+ 1_000_000_000
                        : nil
                )
            }
        }
        startAdoptionTaskIfNeeded()
        scheduleProvisionalHoldDeadline()
    }

    private func markReleasedHeldWindow(token: WindowToken, axRef: AXWindowRef) {
        releasedHeldWindows[
            ExternalClaimWindowKey(id: UInt32(axRef.windowId), ownerPID: token.pid)
        ] = axRef
    }

    private func cancelProvisionalHoldWork() {
        provisionalHoldTask?.cancel()
        provisionalHoldTask = nil
    }

    private func scheduleProvisionalHoldDeadline() {
        cancelProvisionalHoldWork()
        guard isEnabled,
              let deadline = heldWindows.values.compactMap(\.provisional?.deadline).min()
        else { return }
        let now = adoptionClock()
        let delay = deadline > now ? deadline - now : 0
        provisionalHoldTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(
                    for: .nanoseconds(Int64(min(delay, UInt64(Int64.max))))
                )
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.isEnabled else { return }
            self.provisionalHoldTask = nil
            self.restoreReleasedHeldWindowsIfNeeded()
        }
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
            let forced = adoption.forcedReleaseAt.map { now >= $0 } ?? false
            guard (centerOnEligibleDisplay && frameIsStable) || fallbackElapsed || forced else {
                continue
            }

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
