// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension MouseEventHandler {
    func beginModifierMouseResize(at location: CGPoint, modifiers: CGEventFlags, windowIdUnderPointer: Int?) -> Bool {
        beginModifierMouseInteraction(
            .right,
            at: location,
            modifiers: modifiers,
            windowIdUnderPointer: windowIdUnderPointer
        )
    }

    func beginModifierMouseInteraction(
        _ button: MouseButton, at location: CGPoint, modifiers: CGEventFlags, windowIdUnderPointer: Int?
    ) -> Bool {
        eventIntake.drainNow()
        let other: MouseButton = button == .left ? .right : .left
        guard let controller, controller.isEnabled, !isInputSuppressed, !controller.isOverviewOpen(),
              tapInputs.capturedInteractionButton == nil, tapInputs.capturedOtherMouseButton == nil,
              !isInteractiveGestureActive, !isTrackpadSwipeSessionActive,
              pressedMouseButtonsProvider() & other.pressedMask == 0
        else { return false }
        let gestures = controller.settings.gestures
        let required = (button == .left ? gestures.mouseMoveModifier : gestures.mouseResizeModifier).cgEventFlags
        guard !required.isEmpty, Self.modifierFlagsMatch(modifiers, required: required),
              !shouldBlockOwnWindowInput(at: location, windowIdUnderPointer: windowIdUnderPointer),
              !hasPendingNativeFullscreenTransition(at: location), !isPointerDisplayShowingFullscreenSpace(at: location)
        else { return false }

        let manager = controller.workspaceManager
        guard let monitor = location.monitorApproximation(in: manager.monitors), monitor.frame.contains(location),
              let workspace = manager.activeWorkspaceOrFirst(on: monitor.id)
        else { return false }
        let layout = manager.activeLayoutKind(for: workspace.id)
        let pictured = inputTapThread.picturedWindows
            .windowId(at: ScreenCoordinateSpace.toWindowServer(point: location))
        guard let token = pictured.flatMap({ manager.entry(forWindowId: $0)?.token })
            ?? windowGestureTarget(
                at: location, wsId: workspace.id, layoutType: layout == .dwindle ? .dwindle : .niri
            ),
            let entry = manager.entry(for: token), entry.mode == .tiling, entry.workspaceId == workspace.id,
            controller.isManagedWindowDisplayable(entry),
            button == .left || manager.cachedConstraints(for: token)?.isFixed != true,
            (windowIdUnderPointer ?? topmostWindowIdProvider(location)) == token.windowId
        else { return false }

        if button == .left {
            state.liveDropScroll = nil
            retireNativeTitleBarDragAtInputBoundary()
            cancelScriptGeometryPress()
        }
        guard beginModifierDrag(
            button, target: entry, layout: layout, at: location, controller: controller
        ) else { return false }
        controller.noteUserAction()
        guard button == .right else { return true }
        state.modifierMouseResize = .init(
            token: token, workspaceId: workspace.id, monitorId: monitor.id, monitorRevision: manager.monitorRevision,
            layout: layout, appliedLocation: location
        )
        return true
    }

    private func beginModifierDrag(
        _ button: MouseButton, target: borrowing WindowState, layout: ActiveLayoutKind, at location: CGPoint,
        controller: WMController
    ) -> Bool {
        let token = target.token
        let workspaceId = target.workspaceId
        let source = MouseInputState.InteractionSource.mouse(button)
        switch layout {
        case .dwindle:
            guard let engine = controller.dwindleEngine else { return false }
            if button == .left {
                return beginDwindleGestureMove(
                    token: token, engine: engine, wsId: workspaceId, at: location, source: source
                )
            }
            return beginDwindleResize(
                token: token, engine: engine, wsId: workspaceId, at: location, edgePolicy: .nearestMovable,
                source: source
            )
        case .niri:
            guard let engine = controller.niriEngine, let window = engine.findNode(for: token, in: workspaceId)
            else { return false }
            if button == .left {
                return beginNiriGestureMove(
                    window: window, engine: engine, wsId: workspaceId, at: location, source: source
                )
            }
            return beginNiriResize(window: window, engine: engine, wsId: workspaceId, at: location, source: source)
        }
    }

    func handleModifierMouseMove(at location: CGPoint, released: Bool) {
        guard state.isMoving, state.activeInteractionSource == .mouse(.left), let controller else { return }
        let showingDrop = state.modifierDropFrame != nil
        let workspace = state.moveLayout == .dwindle
            ? controller.dwindleEngine?.liveMoveWorkspaceId
            : controller.niriEngine?.liveColumnMove?.workspaceId
        let manager = controller.workspaceManager
        guard !isInputSuppressed, controller.isEnabled, !controller.isOverviewOpen(),
              let workspace, let monitorId = manager.monitorIdShowingWorkspace(workspace),
              let monitor = manager.monitor(byId: monitorId),
              state.moveLayout == .dwindle || manager.activeLayoutKind(for: workspace) == .niri,
              !manager.hasPendingNativeFullscreenTransition(in: workspace)
        else {
            cancelActiveMouseInteraction()
            return
        }
        let frame = monitor.frame
        var point = location
        if !frame.contains(location) {
            let monitors = manager.monitors
            for index in monitors.indices where monitors[index].frame.contains(location) {
                handleModifierCrossing(
                    at: location, released: released, from: workspace, to: monitors[index], controller: controller
                )
                return
            }
            point.x = location.x.clamped(to: frame.minX ... (frame.maxX - 1))
            point.y = location.y.clamped(to: frame.minY ... (frame.maxY - 1))
        }
        if showingDrop { hideModifierDrop() }
        if released {
            completeActiveMove(at: point)
        } else {
            updateActiveMove(at: point, on: monitor)
        }
    }

    func queueModifierMouseResize(at location: CGPoint) {
        guard let resize = state.modifierMouseResize,
              location != (resize.pendingLocation ?? resize.appliedLocation)
        else { return }
        if !resize.hasDisplayLink {
            guard controller?.layoutRefreshController
                .startModifierResizeDisplayLink(on: resize.monitorId.displayId) == true
            else {
                cancelModifierMouseResize()
                return
            }
            state.modifierMouseResize?.hasDisplayLink = true
        }
        state.modifierMouseResize?.pendingLocation = location
    }

    func tickModifierMouseResize(on displayId: CGDirectDisplayID) {
        guard let resize = state.modifierMouseResize, resize.monitorId.displayId == displayId,
              let location = resize.pendingLocation
        else { return }
        guard modifierMouseResizeTargetIsCurrent(resize) else {
            cancelModifierMouseResize()
            return
        }
        applyModifierResize(at: location)
    }

    func endModifierMouseResize(at location: CGPoint) {
        guard let resize = state.modifierMouseResize else { return }
        if modifierMouseResizeTargetIsCurrent(resize) { applyModifierResize(at: location) }
        cancelModifierMouseResize()
    }

    func cancelModifierMouseResize(settles: Bool = true) {
        guard let resize = state.modifierMouseResize else { return }
        if settles, resize.didChange, modifierMouseResizeTargetIsCurrent(resize) {
            completeActiveResize()
            return
        }
        switch resize.layout {
        case .niri: controller?.niriEngine?.clearInteractiveResize()
        case .dwindle: controller?.dwindleEngine?.clearInteractiveResize()
        }
        clearResizeInteractionState()
        NSCursor.arrow.set()
    }

    private func applyModifierResize(at location: CGPoint) {
        state.modifierMouseResize?.pendingLocation = nil
        guard state.modifierMouseResize?.appliedLocation != location else { return }
        state.modifierMouseResize?.appliedLocation = location
        if updateManagedResize(at: location) { state.modifierMouseResize?.didChange = true }
    }

    private func modifierMouseResizeTargetIsCurrent(_ resize: MouseInputState.ModifierMouseResize) -> Bool {
        guard let controller, controller.isEnabled, !isInputSuppressed,
              !controller.isOverviewOpen() else { return false }
        let manager = controller.workspaceManager
        return manager.monitorRevision == resize.monitorRevision
            && manager.monitorIdShowingWorkspace(resize.workspaceId) == resize.monitorId
            && manager.activeLayoutKind(for: resize.workspaceId) == resize.layout
            && !manager.hasPendingNativeFullscreenTransition(in: resize.workspaceId)
            && manager.entry(for: resize.token).map {
                $0.workspaceId == resize.workspaceId && $0.mode == .tiling && $0.layoutReason == .standard
                    && !manager.isWindowSuppressedByMacOS($0)
            } == true
    }
}
