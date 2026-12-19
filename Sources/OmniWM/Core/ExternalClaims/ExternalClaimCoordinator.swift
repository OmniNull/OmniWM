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
        let wasManaged: Bool
    }

    private weak var controller: WMController?
    private let store: ExternalClaimStore
    private let watcher: ExternalClaimWatcher
    private var displayResolver = ExternalClaimDisplayResolver()
    private let logger = Logger(subsystem: "com.barut.OmniWM", category: "ExternalClaims")

    private(set) var isEnabled = false
    private var heldWindows: [WindowToken: HeldWindow] = [:]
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
                    self?.snapshotDidChange(snapshot)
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

    private func snapshotDidChange(_ snapshot: ExternalClaimSnapshot) {
        installResolvedGate(snapshot)
        pruneHeldWindows()
        EventIntake.post(.externalClaimsChanged(revision: snapshot.revision))
    }

    func handleClaimsChanged(revision: UInt64) {
        guard isEnabled, revision == store.snapshot.revision else { return }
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
            wasManaged: controller?.workspaceManager.entry(for: token) != nil
        )
        return true
    }

    private func pruneHeldWindows() {
        heldWindows = heldWindows.filter { token, held in
            ExternalClaimGate.shared.claims(
                windowID: UInt32(held.axRef.windowId), ownerPID: token.pid
            )
        }
    }

    private func installResolvedGate(_ snapshot: ExternalClaimSnapshot) {
        let rawDisplays = Monitor.rawCurrent().map(ExternalClaimRawDisplay.init(monitor:))
        let resolution = displayResolver.update(
            snapshot: snapshot,
            rawDisplays: rawDisplays,
            session: store.currentSession
        )
        resolvedDisplayClaims = resolution.boundDisplays
        unresolvedReservationReasons = resolution.unresolvedReservations
        ExternalClaimGate.shared.install(snapshot, reservedDisplays: resolution.boundDisplays)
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
