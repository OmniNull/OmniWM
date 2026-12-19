// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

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

    private weak var controller: WMController?
    private let store: ExternalClaimStore
    private let watcher: ExternalClaimWatcher
    private var displayResolver = ExternalClaimDisplayResolver()
    private let logger = Logger(subsystem: "com.barut.OmniWM", category: "ExternalClaims")

    private(set) var isEnabled = false
    private var heldWindows: [WindowToken: HeldWindow] = [:]
    private var pendingRestores: [WindowToken: WindowState] = [:]
    private(set) var resolvedDisplayClaims: [ExternalClaimDisplay] = []
    private(set) var unresolvedReservationReasons: [UUID: String] = [:]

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

    func heldWindow(for token: WindowToken) -> HeldWindow? {
        heldWindows[token]
    }

    func restoreHint(for token: WindowToken) -> WindowState? {
        guard let state = pendingRestores[token],
              controller?.workspaceManager.descriptor(for: state.workspaceId) != nil
        else { return nil }
        return state
    }

    func consumeRestoreHint(for token: WindowToken) {
        pendingRestores.removeValue(forKey: token)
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
            installResolvedGate(snapshot)
        } catch {
            isEnabled = false
            displayResolver.reset(session: nil)
            resolvedDisplayClaims = []
            unresolvedReservationReasons = [:]
            ExternalClaimGate.shared.install(.empty)
            logger.error("Could not start external claims")
        }
    }

    func stop() {
        guard isEnabled else { return }
        watcher.stop()
        let snapshot = store.stop()
        displayResolver.reset(session: nil)
        resolvedDisplayClaims = []
        unresolvedReservationReasons = [:]
        ExternalClaimGate.shared.install(snapshot)
        isEnabled = false
        EventIntake.post(.externalClaimsChanged(revision: snapshot.revision))
    }

    func applyAcceptedSnapshot(_ snapshot: ExternalClaimSnapshot) {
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
    }

    func refreshDisplayResolution() {
        guard isEnabled else { return }
        installResolvedGate(store.snapshot)
    }

    @discardableResult
    func holdIfClaimed(token: WindowToken, axRef: AXWindowRef) -> Bool {
        guard ExternalClaimGate.shared.claims(windowID: UInt32(axRef.windowId), ownerPID: token.pid)
        else { return false }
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

    func withholdManagedWindowsIfNeeded() {
        guard let controller, isEnabled else { return }
        let claimed = controller.workspaceManager.allEntries().filter { entry in
            ExternalClaimGate.shared.claims(
                windowID: UInt32(entry.windowId), ownerPID: entry.pid
            ) && entry.axRef != nil
        }
        guard !claimed.isEmpty else { return }

        for entry in claimed {
            guard let axRef = entry.axRef else { continue }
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
        guard let controller else { return }
        let released = heldWindows.filter { token, held in
            !ExternalClaimGate.shared.claims(
                windowID: UInt32(held.axRef.windowId), ownerPID: token.pid
            )
        }
        guard !released.isEmpty else { return }
        for token in released.keys {
            heldWindows.removeValue(forKey: token)
        }
        for (token, held) in released {
            if let originalState = held.originalState {
                pendingRestores[token] = originalState
            }
        }
        controller.layoutRefreshController.requestFullRescan(reason: .staleFullRescan)
    }

    private func installResolvedGate(_ snapshot: ExternalClaimSnapshot) {
        let rawMonitors = Monitor.rawCurrent()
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
            }
        )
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
