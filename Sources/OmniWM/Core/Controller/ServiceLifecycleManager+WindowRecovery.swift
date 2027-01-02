// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
struct StopRecoveryOperations {
    var hasContext: @MainActor @Sendable (pid_t) -> Bool = { AppAXContextRegistry.contexts[$0] != nil }
    var reveal: @MainActor @Sendable (pid_t, TimeInterval) async -> Bool = { pid, deadline in
        await StopApplicationReveal(pid: pid).reveal(deadline: deadline)
    }

    var restore: @MainActor @Sendable (StopWindowTarget, TimeInterval) async
        -> StopWindowOutcome = { target, deadline in
            guard let context = AppAXContextRegistry.contexts[target.token.pid] else {
                return StopWindowOutcome(target: target, failure: "AX context unavailable")
            }
            return await context.restoreForStop(target, deadline: deadline)
        }
}

extension ServiceLifecycleManager {
    func stopWindowTargets() -> [StopWindowTarget] {
        guard let controller else { return [] }
        let manager = controller.workspaceManager
        let parked = manager.allEntries().compactMap { parkedWindow($0, includingStrays: true) }
        return parked.map { target(for: $0, manager: manager) }
            + controller.axEventHandler.releasedWindows.stopReturning().compactMap(target(for:))
    }

    func parkedWindow(_ entry: WindowState, includingStrays: Bool = false) -> ParkedWindow? {
        guard let controller else { return nil }
        let manager = controller.workspaceManager
        guard let axRef = entry.axRef,
              entry.layoutReason != .nativeFullscreen,
              manager.nativeFullscreenRecord(for: entry.token) == nil,
              !manager.spaceTopology.isWindowOnFullscreenSpace(entry.windowId),
              !manager.spaceTopology.isWindowOnKnownInactiveSpace(entry.windowId)
        else { return nil }
        let reveal = controller.layoutRefreshController.pendingRevealTransaction(for: entry.windowId)
        let hidden = entry.hiddenState ?? reveal?.hiddenState
        let parkedByOmniWM = hidden != nil || reveal != nil
            || controller.axManager.pendingParkWindowIds.contains(entry.windowId)
            || controller.axManager.verifiedParkFrame(for: entry.windowId) != nil
        guard parkedByOmniWM || includingStrays && isStray(entry, axRef: axRef, controller: controller)
        else { return nil }
        return ParkedWindow(
            entry: entry, window: axRef, hidden: hidden, revealFrame: reveal?.targetFrame,
            parkedFrame: controller.axManager.parkTargetFrame(for: entry.windowId)
        )
    }

    private func target(for parked: ParkedWindow, manager: WorkspaceManager) -> StopWindowTarget {
        let entry = parked.entry
        let monitor = manager.monitor(for: entry.workspaceId)
            ?? (parked.hidden?.referenceMonitorId ?? entry.floatingState?.referenceMonitorId)
            .flatMap { manager.monitor(byId: $0) }
            ?? manager.monitors.first(where: \.isMain) ?? manager.monitors.first
        let placement = StopWindowGeometry.placement(
            floating: entry.mode == .floating ? entry.floatingState : nil,
            hidden: parked.hidden, monitor: monitor, fallbackFrame: parked.revealFrame
        )
        return StopWindowTarget(
            token: entry.token,
            window: parked.window,
            visibleFrame: monitor?.visibleFrame,
            placement: placement
        )
    }

    private func target(for release: ReleasedWindows.Release) -> StopWindowTarget? {
        guard let manager = controller?.workspaceManager, manager.entry(for: release.token) == nil else { return nil }
        var target = target(for: release.window, manager: manager)
        target.release = .init(parkedFrame: release.window.parkedFrame, displays: manager.monitors)
        return target
    }

    private func isStray(_ entry: WindowState, axRef: AXWindowRef, controller: WMController) -> Bool {
        guard !entry.observedState.isNativeWithdrawn,
              let frame = controller.layoutRefreshController.fastFrame(for: entry.token, axRef: axRef)
        else { return false }
        return !StopWindowGeometry.isOnscreen(frame, monitors: controller.workspaceManager.monitors)
    }

    func releaseWindow(_ token: WindowToken, parked: ParkedWindow?) {
        controller?.axEventHandler.releasedWindows.forget(token)
        guard let parked else { return }
        controller?.axEventHandler.releasedWindows.add(parked)
        putBackReleasedWindow(token)
    }

    func putBackReleasedWindow(_ token: WindowToken) {
        guard let windows = controller?.axEventHandler, let release = windows.releasedWindows.releases[token],
              release.attempt == nil
        else { return }
        let number = release.number
        windows.releasedWindows.releases[token]?.attempt = Task { [weak self] in
            guard !Task.isCancelled else { return }
            guard let release = windows.releasedWindows.releases[token], release.number == number,
                  let target = self?.target(for: release)
            else {
                windows.releasedWindows.finish(token, number: number, isBack: true)
                return
            }
            let outcome = await windows.releasedWindows.putBack(target)
            if let failure = outcome.failure {
                Log.ax.error("Ignored window is still parked: pid=\(token.pid) window=\(token.windowId) \(failure)")
            }
            windows.releasedWindows.finish(token, number: number, isBack: outcome.failure == nil)
        }
    }

    func recoverStopWindows(
        _ targets: [StopWindowTarget],
        deadline: TimeInterval,
        operations: StopRecoveryOperations = StopRecoveryOperations()
    ) async {
        let applications = Dictionary(grouping: targets, by: { $0.token.pid })
        let failures = await withTaskGroup(of: Int.self, returning: Int.self) { group in
            for (pid, windows) in applications {
                group.addTask {
                    await self.recoverStopApplication(pid, windows: windows, deadline: deadline, operations: operations)
                }
            }
            var failures = 0
            for await count in group { failures += count }
            return failures
        }
        Log.ax
            .notice(
                "Stop restoration: candidates=\(targets.count) restored=\(targets.count - failures) failed=\(failures)"
            )
    }

    private func recoverStopApplication(
        _ pid: pid_t, windows: [StopWindowTarget], deadline: TimeInterval, operations: StopRecoveryOperations
    ) async -> Int {
        if windows.contains(where: { $0.release == nil }) {
            guard await operations.reveal(pid, deadline) else {
                return recordStopFailures(
                    windows, reason: "native app unhide refused, unavailable, or deadline exceeded"
                )
            }
            controller?.workspaceManager.setAppHidden(false, pid: pid, source: .service)
        }
        guard operations.hasContext(pid) else {
            return recordStopFailures(windows, reason: "AX context unavailable")
        }
        var failures = 0
        for target in windows {
            let outcome = await operations.restore(target, deadline)
            reconcileStopOutcome(outcome)
            if let failure = outcome.failure { failures += recordStopFailures([target], reason: failure) }
        }
        return failures
    }

    func reconcileStopOutcome(_ outcome: StopWindowOutcome) {
        if outcome.failure == nil { controller?.axEventHandler.releasedWindows.forget(outcome.target.token) }
        guard let controller, let entry = controller.workspaceManager.entry(for: outcome.target.token),
              let axRef = entry.axRef,
              sameAXWindowIdentity(axRef, outcome.target.window)
        else { return }
        if let minimized = outcome.confirmedMinimized {
            controller.workspaceManager.setWindowMinimized(minimized, token: entry.token, source: .service)
        }
        if outcome.failure == nil, outcome.frame != nil {
            controller.workspaceManager.setHiddenState(nil, for: entry.token)
            controller.axManager.markWindowActive(entry.windowId)
        }
    }

    private func recordStopFailures(_ targets: [StopWindowTarget], reason: String) -> Int {
        for target in targets {
            Log.ax
                .error(
                    "Stop restoration failed: pid=\(target.token.pid) window=\(target.token.windowId) reason=\(reason)"
                )
        }
        return targets.count
    }
}
