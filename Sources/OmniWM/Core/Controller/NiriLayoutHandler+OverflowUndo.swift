// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension NiriLayoutHandler {
    private enum OverflowVerdict {
        case undo(columnId: NodeId, joined: WindowToken?, asked: CGFloat, shown: CGFloat, age: TimeInterval)
        case keep(String)
    }

    func reportSizeTaken(
        pid: pid_t,
        windowId: Int,
        asked: CGRect,
        taken: CGRect,
        expectedWindow: AXWindowRef? = nil
    ) {
        guard let controller,
              let entry = controller.workspaceManager.entry(forPid: pid, windowId: windowId),
              controller.isNiriStrip(entry.workspaceId),
              let axRef = entry.axRef,
              expectedWindow.map({ sameAXWindowIdentity(axRef, $0) }) ?? true,
              entry.mode == .tiling,
              entry.layoutReason == .standard,
              entry.hiddenState == nil,
              !controller.workspaceManager.isWindowSuppressedByMacOS(entry.token),
              !controller.isSizeAnimating(entry.token, in: entry.workspaceId),
              let column = controller.niriEngine?.findNode(for: entry.token, in: entry.workspaceId)?
                  .parent as? NiriContainer,
              !column.isTabbed,
              column.windowNodes.count > 1,
              let stacking = stackingExtent(in: entry.workspaceId),
              stacking(taken) > stacking(asked) + AXRecentFrameWriteFailure.maxAcceptedSizeSnap
        else { return }
        overflowReports[entry.token] = layoutStepClock()
        scheduleOverflowCheck()
    }

    func scheduleOverflowCheck() {
        guard !overflowReports.isEmpty, !isOverflowCheckScheduled else { return }
        isOverflowCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.isOverflowCheckScheduled = false
                self?.checkOverflowReports()
            }
        }
    }

    func checkOverflowReports() {
        guard let controller, let engine = controller.niriEngine, !isLayoutStepUnderway(engine: engine) else { return }
        let reports = overflowReports.sorted { $0.value < $1.value }
        overflowReports.removeAll()
        var undone: Set<WorkspaceDescriptor.ID> = []
        for (token, reportedAt) in reports {
            guard let workspaceId = controller.workspaceManager.entry(for: token)?.workspaceId,
                  !undone.contains(workspaceId)
            else { continue }
            switch overflowVerdict(for: token, reportedAt: reportedAt, in: workspaceId, engine: engine) {
            case let .keep(reason):
                MouseTrace.record("overflow-kept win=\(token.windowId) \(reason)")
            case let .undo(columnId, joined, asked, shown, age):
                guard stepLayoutHistory(.undo, in: workspaceId, keepingFocus: true) else {
                    MouseTrace.record("overflow-kept win=\(token.windowId) undo-refused")
                    continue
                }
                MouseTrace.record(
                    "overflow-undo win=\(token.windowId) asked=\(Int(asked.rounded())) "
                        + "shown=\(Int(shown.rounded())) age=\(String(format: "%.2f", age))"
                )
                engine.forgetLastRedo(in: workspaceId)
                undone.insert(workspaceId)
                showOverflowMessage(.overflowUndone(columnId: columnId, window: joined), from: workspaceId)
            }
        }
    }

    private func isLayoutStepUnderway(engine: NiriLayoutEngine) -> Bool {
        guard let controller else { return false }
        return engine.liveColumnMove != nil
            || engine.liveStackDrop != nil
            || isMouseResizeUnderway(engine: engine)
            || controller.layoutRefreshController.isRefreshQueued
    }

    func isMouseResizeUnderway(engine: NiriLayoutEngine) -> Bool {
        guard let controller else { return false }
        let mouse = controller.mouseEventHandler.state
        return engine.interactiveResize != nil
            || mouse.isResizing
            || mouse.nativeResizeStart?.wasDragged == true
    }

    private func overflowVerdict(
        for token: WindowToken,
        reportedAt: TimeInterval,
        in workspaceId: WorkspaceDescriptor.ID,
        engine: NiriLayoutEngine
    ) -> OverflowVerdict {
        guard isShownOnADisplay(workspaceId) else { return .keep("rule=not-shown") }
        guard let step = engine.newestLayoutStep(in: workspaceId) else { return .keep("rule=no-newest-step") }
        let age = layoutStepClock() - step.timing.recordedAt
        guard let controller, !controller.hasUserActed(since: step.timing.userActionCountAtStart, in: workspaceId),
              reportedAt >= step.timing.startedAt
        else {
            return .keep("rule=user-acted-since")
        }
        guard let window = engine.findNode(for: token, in: workspaceId),
              let column = window.parent as? NiriContainer,
              let after = step.after.columns.first(where: { $0.id == column.id })
        else { return .keep("rule=column-changed") }
        let now = engine.layoutSnapshotColumn(column)
        guard now.windows == after.windows, now.displayMode == after.displayMode, now.hasSameHeights(as: after) else {
            return .keep("rule=column-changed")
        }
        guard let before = step.before.columns.first(where: { $0.id == column.id }) else {
            return .keep("rule=column-new")
        }
        let joined = after.windows.filter { !before.windows.contains($0) }
        let stacked = before.displayMode == .tabbed && after.displayMode == .normal
        let resized = before.windows == after.windows && !before.hasSameHeights(as: after)
        guard !joined.isEmpty || stacked || resized else { return .keep("rule=not-put-together") }
        guard let stacking = stackingExtent(in: workspaceId),
              let askedFrame = window.frame,
              let startSize = step.timing.sizesAtStart[token]
        else { return .keep("rule=not-squeezed") }
        let asked = stacking(askedFrame)
        guard asked < stacking(CGRect(origin: .zero, size: startSize)) - 1 else {
            return .keep("rule=not-squeezed")
        }
        guard let axRef = controller.workspaceManager.entry(for: token)?.axRef,
              let shownFrame = controller.mouseEventHandler.nativeWindowFrameProvider(axRef),
              stacking(shownFrame) > asked + AXRecentFrameWriteFailure.maxAcceptedSizeSnap
        else { return .keep("rule=fits-now") }
        return .undo(columnId: column.id, joined: joined.first, asked: asked, shown: stacking(shownFrame), age: age)
    }

    private func stackingExtent(in workspaceId: WorkspaceDescriptor.ID) -> ((CGRect) -> CGFloat)? {
        guard let controller, let monitor = controller.workspaceManager.monitor(for: workspaceId) else { return nil }
        return controller.settings.monitors.effectiveOrientation(for: monitor) == .horizontal ? \.height : \.width
    }

    private func showOverflowMessage(
        _ message: ColumnModeToastController.Message,
        from workspaceId: WorkspaceDescriptor.ID
    ) {
        guard let controller, let engine = controller.niriEngine else { return }
        let shownIn = message.followed.window.flatMap(engine.workspaceHolding) ?? workspaceId
        pendingColumnMessage = PendingColumnMessage(
            message: message,
            workspaceId: shownIn,
            userActionCount: controller.userActionCount,
            trigger: .overflowUndo(layoutStepClock())
        )
        followColumnMessage(in: shownIn)
    }
}

struct UserActionCounter: ~Copyable {
    private(set) var total: UInt64 = 0
    private var lastGlobal: UInt64 = 0
    private var lastScroll: [WorkspaceDescriptor.ID: UInt64] = [:]

    mutating func noteGlobal() {
        total &+= 1
        lastGlobal = total
        if !lastScroll.isEmpty {
            lastScroll.removeAll(keepingCapacity: true)
        }
    }

    mutating func noteScroll(from source: WorkspaceDescriptor.ID, to destination: WorkspaceDescriptor.ID) {
        total &+= 1
        lastScroll[source] = total
        lastScroll[destination] = total
    }

    func hasUserActed(since count: UInt64, in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        lastGlobal > count || lastScroll[workspaceId, default: 0] > count
    }
}

extension WMController {
    var userActionCount: UInt64 {
        userActions.total
    }

    func noteUserAction() {
        userActions.noteGlobal()
    }

    func noteStatusItemScroll(from source: WorkspaceDescriptor.ID, to destination: WorkspaceDescriptor.ID) {
        userActions.noteScroll(from: source, to: destination)
    }

    func hasUserActed(since count: UInt64, in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        userActions.hasUserActed(since: count, in: workspaceId)
    }
}
