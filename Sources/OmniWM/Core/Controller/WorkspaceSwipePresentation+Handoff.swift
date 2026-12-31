// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceSwipePresentation {
    static let handoffTimeout: Duration = .milliseconds(250)

    struct DeferredFocus {
        let owner: WindowToken
        let source: WorkspaceDescriptor.ID
        let destination: WorkspaceDescriptor.ID
        let interactionMonitor: Monitor.ID?
    }

    func settleOwedFocus(on monitor: Monitor, ifStillShowing source: WorkspaceDescriptor.ID? = nil) {
        guard let controller else { return }
        let manager = controller.workspaceManager
        guard let workspace = manager.activeWorkspaceOrFirst(on: monitor.id),
              source == nil || source == workspace.id
        else { return }
        guard controller.intentLedger.allowsFocusRecovery(since: focusGenerationAtGesture) else {
            if controller.intentLedger.activeManagedRequest != nil, let owner = manager.nativeManagedFocusToken,
               let hidden = manager.entry(for: owner)?.workspaceId, manager.monitorIdShowingWorkspace(hidden) == nil
            {
                deferredFocus = DeferredFocus(
                    owner: owner, source: hidden, destination: workspace.id,
                    interactionMonitor: manager.interactionMonitorId
                )
            }
            return
        }
        trace("focus-owed")
        _ = manager.setInteractionMonitor(monitor.id)
        controller.workspaceNavigationHandler.commitWorkspaceTransitionFocusHandoff(
            targetWorkspaceId: workspace.id, monitor: monitor, startScrollAnimation: false,
            focusOrigin: latestGesture?.focusOrigin ?? .keyboardOrProgrammatic
        )
    }

    func retryDeferredFocusIfNeeded() {
        guard let pending = deferredFocus, let controller else { return }
        let manager = controller.workspaceManager
        guard manager.nativeManagedFocusToken == pending.owner,
              manager.entry(for: pending.owner)?.workspaceId == pending.source,
              manager.monitorIdShowingWorkspace(pending.source) == nil,
              manager.interactionMonitorId == pending.interactionMonitor,
              let id = latestGesture?.monitor, let monitor = manager.monitor(byId: id),
              manager.visibleWorkspaceId(on: id) == pending.destination
        else {
            deferredFocus = nil
            return
        }
        guard controller.intentLedger.activeManagedRequest == nil else { return }
        deferredFocus = nil
        settleOwedFocus(on: monitor)
    }

    @MainActor
    final class Handoff {
        let incoming: [UInt32: CGRect]
        let outgoing: [UInt32: CGRect]
        var readback: Task<Void, Never>?
        var reportedWaiting = false

        var windowIds: Set<UInt32> {
            Set(incoming.keys).union(outgoing.keys)
        }

        init(flight: Flight) {
            let incoming = Self.frames(of: flight.destination.items)
            self.incoming = incoming
            let visibleArea = flight.preparation.frame
            outgoing = Self.frames(of: flight.preparation.source.items).filter {
                incoming[$0.key] == nil && Self.coverage(of: $0.value, by: visibleArea) >= 0.5
            }
        }

        func shortfalls(in windows: [UInt32: WindowServerInfo]) -> [TrackpadScrollTrace.Event] {
            Self.shortfalls(incoming, in: windows, incoming: true) + Self.shortfalls(
                outgoing,
                in: windows,
                incoming: false
            )
        }

        private static func frames(of items: [WorkspaceSwipePreview.Item]) -> [UInt32: CGRect] {
            Dictionary(items.map { (UInt32($0.token.windowId), $0.frame) }, uniquingKeysWith: { first, _ in first })
        }

        private static func shortfalls(
            _ expectations: [UInt32: CGRect],
            in windows: [UInt32: WindowServerInfo],
            incoming: Bool
        ) -> [TrackpadScrollTrace.Event] {
            expectations.compactMap { id, expected in
                guard let window = windows[id] else { return nil }
                let observed = ScreenCoordinateSpace.toAppKit(rect: window.frame)
                let coverage = coverage(of: expected, by: observed)
                guard (coverage >= 0.5) != incoming else { return nil }
                return .workspaceHandoff(
                    windowId: id, incoming: incoming, coverage: coverage, expected: expected, observed: observed
                )
            }
        }

        private static func coverage(of expected: CGRect, by observed: CGRect) -> Double {
            let overlap = observed.intersection(expected)
            guard !overlap.isNull, expected.width > 0, expected.height > 0 else { return 0 }
            return overlap.width * overlap.height / (expected.width * expected.height)
        }
    }

    func beginPlacement(_ flight: Flight, controller: WMController) {
        flight.phase = .committing
        let start = ContinuousClock.now
        flight.handoffDeadline = Task { [weak self, weak flight, handoffSleep] in
            do { try await handoffSleep(start, Self.handoffTimeout) } catch { return }
            guard !Task.isCancelled, let self, let flight else { return }
            finishHandoff(flight, confirmed: false)
        }
        previews[flight.preparation.monitor.id]?.freezeSource()
        let windows = controller.workspaceManager.windowQueries
        var tokens = Set<WindowToken>(minimumCapacity: windows.windowCount(in: flight.destination.id))
        windows.forEachToken(in: flight.destination.id) { tokens.insert($0) }
        let settlement = AXFrameSettlement(tokens: tokens)
        flight.settlement = settlement
        settlement.onChange = { [weak self] in self?.checkSettlement() }
        controller.axManager.workspaceFrameSettlements.append(settlement)
    }

    func confirmHandoff(_ flight: Flight) {
        guard flight.handoff == nil else { return }
        let handoff = Handoff(flight: flight)
        guard !handoff.windowIds.isEmpty else {
            finishHandoff(flight, confirmed: true)
            return
        }
        flight.handoff = handoff
        readHandoffGeometry(flight)
    }

    func windowFrameChanged(_ windowId: UInt32) {
        for flight in flights.values where flight.handoff?.windowIds.contains(windowId) == true {
            readHandoffGeometry(flight)
        }
    }

    private func readHandoffGeometry(_ flight: Flight) {
        guard let handoff = flight.handoff else { return }
        handoff.readback?.cancel()
        handoff.readback = Task { [weak self, weak flight] in
            let windows = try? await self?.handoffWindowInfo(handoff.windowIds)
            guard !Task.isCancelled, let self, let flight else { return }
            guard let windows else {
                finishHandoff(flight, confirmed: false)
                return
            }
            let shortfalls = handoff.shortfalls(in: windows)
            guard !shortfalls.isEmpty else {
                finishHandoff(flight, confirmed: true)
                return
            }
            if !handoff.reportedWaiting {
                handoff.reportedWaiting = true
                trace("handoff-waiting", progress: flight.progress)
            }
            if TrackpadScrollTrace.shared.isActive {
                for shortfall in shortfalls { TrackpadScrollTrace.record(shortfall) }
            }
        }
    }

    func finishHandoff(_ flight: Flight, confirmed: Bool) {
        guard isCurrent(flight) else { return }
        if flight.isKeyboard, !flight.motionFinished {
            if confirmed || flight.deferredHandoffConfirmation == nil {
                flight.deferredHandoffConfirmation = confirmed
            }
            return
        }
        let failed = flight.settlement?.failed == true
        if confirmed, !failed, previews[flight.preparation.monitor.id]?.isVisible == true {
            controller?.surfaceReconciler.fadeFocusBorder(afterSwitchTo: flight.destination.id)
        }
        let reason = failed ? "placement-failed" : confirmed ? "completed" : "handoff-unconfirmed"
        cancel(flight, reason: reason)
    }
}
