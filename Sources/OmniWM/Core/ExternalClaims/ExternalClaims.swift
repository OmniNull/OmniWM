// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims

@MainActor
struct ClaimPlatform {
    var screens: @MainActor () -> [ClaimDisplay] = ClaimDisplay.current
    var inventory: @MainActor (Set<UInt32>)
        -> [UInt32: WindowServerInfo]? = { SkyLight.shared.queryWindowInfo(windowIds: $0) }
    var settledInventory: @MainActor (Set<UInt32>) async throws -> [UInt32: WindowServerInfo]? = {
        try await SkyLight.shared.queryAfterSubmittedMoves(windowIds: $0)
    }

    var resolve: @MainActor (UInt32, pid_t) -> AXWindowRef? = { AXWindowService.axWindowRef(for: $0, pid: $1) }
    var waitForExpiry: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    var process: @MainActor (pid_t) -> ClaimProcess? = { ClaimProcess(livePID: $0) }
}

@MainActor
final class ExternalClaims {
    weak var controller: WMController?
    let platform: ClaimPlatform
    var session: ClaimSession?
    var snapshot: ClaimSnapshot?
    var screens = ClaimedScreens()
    var windows = ClaimedWindows()
    var scheduled: Task<Void, Never>?
    var dirty = false
    var installed = false
    var stopping = false
    var displayOutcomes = ClaimOutcomes()
    var effectiveMonitors: [Monitor] = []
    var originalMonitorProvider: (@MainActor () -> [Monitor])?

    init(controller: WMController, platform: ClaimPlatform = ClaimPlatform()) {
        self.controller = controller
        self.platform = platform
    }

    func start(root: URL) async throws {
        let worker = try await ClaimSession.open(root: root) { [weak self] snapshot in
            self?.receive(snapshot)
        }
        session = worker
        let initial = await worker.reconcile()
        receive(initial)
        await scheduled?.value
        guard let controller, controller.hasStartedServices, controller.settings.externalClaimsEnabled,
              !stopping else { throw CancellationError() }
        try await worker.advertise(windowOwnerReservations: true)
    }

    func stop() async {
        stopping = true
        scheduled?.cancel()
        await session?.close()
        await scheduled?.value
        session = nil
        snapshot = nil
        guard let controller else { return }
        restoreRoutes(controller)
        releaseAll(controller)
    }

    func receive(_ next: ClaimSnapshot) {
        guard !stopping, next.session == session?.id,
              snapshot.map({ $0.revision < next.revision }) ?? true else { return }
        snapshot = next
        if !next.producers.isEmpty || installed {
            requestApplication()
        }
    }

    func requestApplication() {
        guard !stopping, snapshot != nil else { return }
        dirty = true
        guard scheduled == nil else { return }
        scheduled = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.scheduled = nil }
            while self.dirty, !self.stopping, let snapshot = self.snapshot {
                self.dirty = false
                await self.apply(snapshot)
            }
        }
    }

    func apply(_ next: ClaimSnapshot) async {
        guard let controller, !stopping else { return }
        if controller.axEventHandler.hasPendingManagedReplacementBursts {
            let pids = Set(next.producers.lazy.flatMap { $0.windows.lazy.map(\.ownerPID) })
            if !pids.isEmpty {
                await controller.axEventHandler.awaitPendingManagedReplacementBursts(for: pids)
            }
        }
        guard !stopping, next.revision == snapshot?.revision else { return }
        var outcomes = await reconcile(next, controller: controller)
        guard !stopping, !dirty, snapshot?.revision == next.revision else { return }
        finishDecisions(next, outcomes: &outcomes)
        let decisions = outcomes.decisions(for: next)
        guard !decisions.isEmpty, let session else { return }
        let written = await session.acknowledge(decisions, revision: next.revision)
        if !stopping, next.revision == snapshot?.revision, !dirty {
            controller.externalClaimsStatus = written.count == decisions.count
                ? nil : "Could not confirm all external claims."
        }
    }

    private func reconcile(_ next: ClaimSnapshot, controller: WMController) async -> ClaimOutcomes {
        let claimsDisplays = next.producers.contains { !$0.displayReservations.isEmpty || !$0.displays.isEmpty }
        var outcomes = ClaimOutcomes()
        if claimsDisplays || next.producers.contains(where: { !$0.windows.isEmpty || !$0.ownerReservations.isEmpty }) {
            installRoutes(controller)
            if claimsDisplays {
                sampleDisplays(next, raw: platform.screens())
                outcomes = displayOutcomes
                installDisplayRoute(controller)
            } else {
                restoreDisplayRoute(controller)
            }
            updateOwners(next, outcomes: &outcomes)
            let transfers = prepareWindows(next, controller: controller, outcomes: &outcomes)
            if claimsDisplays, controller.hasStartedServices {
                controller.serviceLifecycleManager.monitorConfiguration.applyExternalTopology(effectiveMonitors)
            }
            releaseWithdrawn(controller)
            if !transfers.isEmpty { await settle(transfers, controller: controller) }
        } else if installed {
            restoreRoutes(controller)
            releaseAll(controller)
        }
        return outcomes
    }

    func sampleDisplays(_ next: ClaimSnapshot, raw: [ClaimDisplay]) {
        displayOutcomes = ClaimOutcomes()
        effectiveMonitors = screens.resolve(next, on: raw, outcomes: &displayOutcomes)
        if let controller {
            controller.mouseWarpHandler.publishExternalDisplays(screens.bounds)
        }
    }

    private func sampleMonitors() -> [Monitor] {
        guard let snapshot, !stopping else { return Monitor.current() }
        let raw = platform.screens()
        if raw != screens.raw {
            sampleDisplays(snapshot, raw: raw)
            requestApplication()
        }
        return effectiveMonitors
    }

    private func installRoutes(_ controller: WMController) {
        guard !installed else { return }
        installed = true
        controller.axEventHandler.externalAdmission = self
        guard controller.hasStartedServices else { return }
        let interpreter = controller.eventInterpreter
        controller.eventIntake.routeOpenIntake { [self] stamped in
            if !intercept(stamped.event) { interpreter.handleIntakeEvent(stamped) }
        }
    }

    private func installDisplayRoute(_ controller: WMController) {
        guard controller.hasStartedServices, originalMonitorProvider == nil else { return }
        let lifecycle = controller.serviceLifecycleManager
        originalMonitorProvider = lifecycle.monitorConfiguration.currentMonitorsProvider
        lifecycle.monitorConfiguration.stopObserving()
        lifecycle.monitorConfiguration.currentMonitorsProvider = { [weak self] in
            self?.sampleMonitors() ?? Monitor.current()
        }
        lifecycle.monitorConfiguration.startObserving()
    }

    private func restoreRoutes(_ controller: WMController) {
        guard installed else { return }
        installed = false
        controller.axEventHandler.externalAdmission = nil
        if controller.hasStartedServices { controller.eventIntake.open(sink: controller.eventInterpreter) }
        restoreDisplayRoute(controller)
    }

    private func restoreDisplayRoute(_ controller: WMController) {
        if !screens.bounds.isEmpty { controller.mouseWarpHandler.publishExternalDisplays([]) }
        screens = ClaimedScreens()
        displayOutcomes = ClaimOutcomes()
        effectiveMonitors = []
        guard let originalMonitorProvider else { return }
        let lifecycle = controller.serviceLifecycleManager
        self.originalMonitorProvider = nil
        lifecycle.monitorConfiguration.stopObserving()
        lifecycle.monitorConfiguration.currentMonitorsProvider = originalMonitorProvider
        if controller.hasStartedServices {
            lifecycle.monitorConfiguration.applyExternalTopology(originalMonitorProvider())
            lifecycle.monitorConfiguration.startObserving()
        }
    }
}
