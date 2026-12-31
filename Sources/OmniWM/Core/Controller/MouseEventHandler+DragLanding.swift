// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension MouseEventHandler {
    var dragLanding: DragLanding? {
        if let crossing = state.crossingLanding { return crossing }
        if state.nativeTitleBarDrag?.goesHome == true { return returnedLanding() }
        if isLiveColumnDragActive { return liveColumnLanding() }
        guard state.nativeTitleBarDrag?.dwindleLiveDrag == true
            || liveDragSession?.carriedWindow?.layout == .dwindle
            || state.isMoving && state.moveLayout == .dwindle
        else { return nil }
        return controller?.dwindleEngine?.liveLanding
    }

    var isAwayFromHomeDisplay: Bool {
        liveCrossDisplayMove != nil && liveCrossDisplayMove?.originWorkspaceId != liveCrossDisplayMove?.workspaceId
    }

    var dragSign: DragSign {
        if let existingDragSign { return existingDragSign }
        let sign = DragSign()
        existingDragSign = sign
        return sign
    }

    private var movesWindow: Bool {
        state.isMoving || state.nativeTitleBarDrag?.movesWindow == true || liveDragSession != nil
    }

    func followDragSign(to location: CGPoint) {
        guard movesWindow else { return }
        let sign = dragSign
        sign.follow(location)
        if sign.landing == nil || state.nativeTitleBarDrag?.goesHome == true && !sign.display.contains(location) {
            showDragLanding(dragLanding)
        }
    }

    func setDragRefused(_ isRefused: Bool) {
        guard let drag = state.nativeTitleBarDrag, drag.isRefused != isRefused else { return }
        state.nativeTitleBarDrag?.isRefused = isRefused
        showDragLanding(dragLanding)
    }

    func showDragLanding(_ landing: DragLanding?) {
        guard landing != existingDragSign?.landing, let controller else { return }
        let dragSign = dragSign
        let wasShown = dragSign.landing != nil
        if let landing, let monitor = controller.workspaceManager.monitor(for: landing.workspaceId) {
            if !wasShown || dragSign.display != monitor.frame { dressDragSign(for: landing.token, on: monitor.frame) }
            state.dragLeftHome = wasShown && state.dragLeftHome || landing.place != .home
                || state.crossingLanding != nil || state.nativeTitleBarDrag?.goesHome == true
            dragSign.show(
                landing, words: state.dragLeftHome ? landing.words(name: controller.windowName) : "",
                animated: controller.motionPolicy.animationsEnabled
            )
        } else {
            dragSign.hide()
        }
        let isShown = dragSign.landing != nil
        guard wasShown != isShown else { return }
        controller.surfaceReconciler.showsDragSign = isShown
        controller.hotkeys.setDragEscape(armed: isShown)
    }

    func refreshDragLanding() {
        showDragLanding(dragLanding)
    }

    private func dressDragSign(for token: WindowToken, on display: CGRect) {
        guard let controller else { return }
        let scale = controller.hasStartedServices
            ? dragSign.openPanel(on: display, in: controller.ownedWindowRegistry) : 1
        dragSign.dress(
            .init(
                icon: controller.windowIcon(of: token),
                palette: OverviewAppearance(
                    settings: controller.settings, isDark: controller.borderUsesDarkAppearance
                ).renderPalette,
                cornerRadius: controller.surfaceReconciler.cornerSample(for: token)?.radii.topLeft
            ),
            on: display, contentsScale: scale
        )
    }

    func noteLiveColumnLanding(
        after step: LiveColumnMove.Step, at reference: CGPoint, strip: borrowing [LiveColumnMove.StripColumn],
        context: NiriInteractionContext, engine: NiriLayoutEngine
    ) {
        let isPending = step.hoverDeadline != nil
        guard !step.changesLayout, isPending || liveDragSession?.showsPendingLanding == true else { return }
        liveDragSession?.showsPendingLanding = isPending
        showDragLanding(engine.liveColumnLanding(
            releasedAt: isPending ? reference : nil, isAwayFromHome: isAwayFromHomeDisplay, strip: strip,
            context: context
        ))
    }

    func cancelDragWithEscape() {
        guard existingDragSign?.landing != nil else { return }
        let followsPointer = !state.isMoving && liveDragSession?.carriedWindow == nil
        MouseTrace.record("drag cancelled with Escape")
        cancelActiveMouseInteraction()
        state.nativeCrossDisplayMove = nil
        state.nativeTitleBarDrag?.returnsOnRelease = followsPointer
        showDragLanding(dragLanding)
    }

    private func liveColumnLanding() -> DragLanding? {
        guard let controller, let engine = controller.niriEngine, let move = engine.liveColumnMove,
              let context = liveColumnContext(for: move.workspaceId)
        else { return nil }
        let pending = liveDragSession?.showsPendingLanding == true ? livePointer.location : nil
        return engine.liveColumnLanding(
            releasedAt: pending.map { liveDragReference($0, orientation: context.orientation) },
            isAwayFromHome: isAwayFromHomeDisplay,
            strip: settledStrip(in: context, engine: engine, controller: controller), context: context
        )
    }

    func settledStrip(
        in context: NiriInteractionContext, engine: NiriLayoutEngine, controller: borrowing WMController
    ) -> [LiveColumnMove.StripColumn] {
        engine.liveColumnStrip(
            context: context, state: controller.workspaceManager.niriViewportState(for: context.workspaceId)
        )
    }

    private func returnedLanding() -> DragLanding? {
        guard let drag = state.nativeTitleBarDrag, drag.phase == .dragging, let controller,
              let entry = controller.workspaceManager.entry(for: drag.token), entry.mode == .tiling
        else { return nil }
        let workspaceId = entry.workspaceId
        let manager = controller.workspaceManager
        if let monitor = manager.monitors.first(where: { $0.frame.contains(dragSign.pointer) }),
           monitor.id != manager.monitor(for: workspaceId)?.id,
           let shown = manager.activeWorkspaceOrFirst(on: monitor.id)?.id
        {
            return .putBack(drag.token, seenIn: shown)
        }
        let frame = if controller.workspaceManager.activeLayoutKind(for: workspaceId) == .dwindle {
            controller.dwindleEngine?.contentFrame(for: drag.token, in: workspaceId)
        } else {
            settledNiriFrame(of: drag.token, in: workspaceId, by: controller)
        }
        return DragLanding(token: drag.token, workspaceId: workspaceId, place: .home, frame: frame ?? .null)
    }

    private func settledNiriFrame(
        of token: WindowToken, in workspaceId: WorkspaceDescriptor.ID, by controller: WMController
    ) -> CGRect? {
        guard let engine = controller.niriEngine, let context = liveColumnContext(for: workspaceId),
              let window = engine.findNode(for: token, in: workspaceId),
              let column = engine.findColumn(containing: window, in: workspaceId)
        else { return nil }
        return engine.liveWindowFrame(
            of: window, in: column, context: context,
            state: controller.workspaceManager.niriViewportState(for: workspaceId)
        )
    }
}
