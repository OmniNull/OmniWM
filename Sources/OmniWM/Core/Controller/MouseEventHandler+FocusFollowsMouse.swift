// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension MouseEventHandler {
    var hasLatestFocusFollowsMouseSample: Bool {
        state.latestFocusFollowsMouseSample != nil
    }

    private var externalFocusBlocksFocusFollowsMouse: Bool {
        guard let workspaceManager = controller?.workspaceManager else { return false }
        switch workspaceManager.nativeFocusOwner {
        case .ownedSurface:
            return true
        case .external:
            return workspaceManager.activeNativeFullscreenFocusOwnerToken == nil
        case .managed,
             .none:
            return false
        }
    }

    private enum FocusFollowsMouseTarget {
        case niri(workspaceId: WorkspaceDescriptor.ID, window: NiriWindow)
        case dwindle(workspaceId: WorkspaceDescriptor.ID, token: WindowToken)
        case floating(token: WindowToken)
    }

    func handleMouseMovedFromTap(
        at location: CGPoint,
        modifiersRawValue: UInt64,
        windowIdUnderPointer: Int?
    ) {
        guard let controller else { return }
        guard controller.isEnabled else {
            cancelActiveMouseInteraction()
            return
        }
        if controller.isOverviewOpen() {
            cancelActiveMouseInteraction()
            return
        }

        controller.workspaceBarManager.handleAutoHideMouseMoved(at: location)

        guard controller.focusFollowsMouseEnabled || state.isResizing else {
            resetHoveredEdgesIfNeeded()
            return
        }

        if !state.isResizing, let windowIdUnderPointer, windowIdUnderPointer > 0,
           let focused = controller.workspaceManager.nativeManagedFocusToken,
           focused.windowId == windowIdUnderPointer, controller.workspaceManager.workspace(for: focused) != nil
        {
            resetHoveredEdgesIfNeeded()
            return
        }

        if shouldBlockOwnWindowHover(at: location, windowIdUnderPointer: windowIdUnderPointer) {
            resetHoveredEdgesIfNeeded()
            return
        }

        if controller.focusFollowsMouseEnabled,
           !controller.settings.focus.lockModifier.isHeld(inRawFlags: modifiersRawValue),
           shouldHandleFocusFollowsMouse(at: location)
        {
            handleFocusFollowsMouse(at: location, windowIdUnderPointer: windowIdUnderPointer)
        }

        guard !state.isResizing else { return }
        resetHoveredEdgesIfNeeded()
    }

    private func shouldHandleFocusFollowsMouse(at location: CGPoint) -> Bool {
        guard !state.isMoving, !state.isResizing, !isTrackpadSwipeSessionActive else { return false }
        guard let controller else { return false }
        guard let workspaceId = workspaceIdForPointer(at: location) else {
            return true
        }
        return !controller.niriLayoutHandler.hasScrollAnimation(for: workspaceId)
    }

    func workspaceIdForPointer(at location: CGPoint) -> WorkspaceDescriptor.ID? {
        guard let controller else { return nil }
        guard let monitor = location.monitorApproximation(in: controller.workspaceManager.monitors) else {
            return controller.activeWorkspace()?.id
        }
        return controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id
    }

    func resolvedNiriOrientation(
        engine: NiriLayoutEngine,
        workspaceId: WorkspaceDescriptor.ID,
        monitor: Monitor
    ) -> Monitor.Orientation {
        controller?.settings.monitors.effectiveOrientation(for: monitor)
            ?? engine.monitorForWorkspace(workspaceId)?.orientation
            ?? monitor.autoOrientation
    }

    func shouldBlockOwnWindowInput(
        at location: CGPoint, windowIdUnderPointer: Int? = nil, excludingWindow: NSWindow? = nil
    ) -> Bool {
        guard let controller, controller.isPointInOwnWindow(location, excludingWindow: excludingWindow)
        else { return excludingWindow == nil && isScratchpadBackdrop(at: location, windowId: windowIdUnderPointer) }
        if excludingWindow == nil, let settings = controller.shellAppWindowManager.tiledSettingsWindow,
           holdsNativeTitleBarDrag(windowId: settings.windowNumber)
           || TitleBarHitTest.isTitleBar(of: settings, at: location)
           && (windowIdUnderPointer ?? mouseWindowIdProvider(location)) == settings.windowNumber
        { return false }
        if let windowIdUnderPointer, windowIdUnderPointer > 0,
           excludingWindow != nil || !controller.isOwnedWindow(windowNumber: windowIdUnderPointer)
        {
            return controller.ownedWindowRegistry.contains(
                point: location, excluding: [.niriEdgePicture], excludingWindow: excludingWindow
            )
        }
        return true
    }

    private func shouldBlockOwnWindowHover(at location: CGPoint, windowIdUnderPointer: Int?) -> Bool {
        let hostedWindow = windowIdUnderPointer.flatMap {
            controller?.shellAppWindowManager.window(withWindowNumber: $0)
        }
        return shouldBlockOwnWindowInput(
            at: location, windowIdUnderPointer: windowIdUnderPointer, excludingWindow: hostedWindow
        )
    }

    func shouldBlockOwnWindowGestureInput(at location: CGPoint) -> Bool {
        controller?.ownedWindowRegistry.contains(point: location, excluding: SurfaceKind.gestureTransparent) == true
            || isScratchpadBackdrop(at: location)
    }

    func isParkingEdgePress(at location: CGPoint, windowId: Int?) -> Bool {
        !isScratchpadBackdrop(at: location, windowId: windowId)
            && controller?.ownedWindowRegistry.contains(point: location, excluding: [.parkingEdgeMask]) == false
    }

    private func isScratchpadBackdrop(at location: CGPoint, windowId: Int? = nil) -> Bool {
        guard let areas = controller?.surfaceReconciler.scratchpadBackdropAreas,
              let area = areas.first(where: { $0.frame.contains(location) })
        else { return false }
        let windowId = windowId ?? mouseWindowIdProvider(location)
        return windowId <= 0 || windowId == area.windowNumber
    }

    private func handleFocusFollowsMouse(at location: CGPoint, windowIdUnderPointer: Int?) {
        guard let controller else { return }
        guard !externalFocusBlocksFocusFollowsMouse,
              !hasPendingNativeFullscreenTransition(at: location),
              !isPointerDisplayShowingFullscreenSpace(at: location)
        else {
            return
        }

        let now = Date()
        guard now.timeIntervalSince(state.lastFocusFollowsMouseTime) >= state.focusFollowsMouseDebounce else {
            return
        }
        guard let target = resolveFocusFollowsMouseTarget(
            at: location,
            windowIdUnderPointer: windowIdUnderPointer
        ) else { return }
        let token = focusFollowsMouseToken(for: target)
        let source = controller.workspaceManager.nativeManagedFocusToken
        guard source != token, canLeaveFocusedWindow(source, for: token, controller: controller) else { return }
        controller.focusPolicyEngine.performIfFocusFollowsMouseAllowed {
            state.lastFocusFollowsMouseTime = now
            activateFocusFollowsMouseTarget(target)
        }
    }

    func hasPendingNativeFullscreenTransition(at location: CGPoint) -> Bool {
        guard let workspaceManager = controller?.workspaceManager else { return false }
        guard let monitor = location.monitorApproximation(in: workspaceManager.monitors),
              let workspace = workspaceManager.activeWorkspaceOrFirst(on: monitor.id)
        else {
            return workspaceManager.hasPendingNativeFullscreenTransition
        }
        return workspaceManager.hasPendingNativeFullscreenTransition(in: workspace.id)
    }

    func isPointerDisplayShowingFullscreenSpace(at location: CGPoint) -> Bool {
        guard let controller else { return false }
        let workspaceManager = controller.workspaceManager
        guard workspaceManager.hasNativeFullscreenLifecycleContext else { return false }
        let topology = workspaceManager.spaceTopology
        guard topology.isPopulated,
              let monitor = location.monitorApproximation(in: workspaceManager.monitors)
        else { return true }
        return topology.isDisplayShowingFullscreenSpace(on: monitor) ?? true
    }

    private func resolveFocusFollowsMouseTarget(
        at location: CGPoint,
        windowIdUnderPointer: Int?
    ) -> FocusFollowsMouseTarget? {
        guard let controller else { return nil }

        if let windowIdUnderPointer, windowIdUnderPointer != 0 {
            return routedFocusFollowsMouseTarget(windowIdUnderPointer, at: location, controller: controller)
        }

        guard let workspaceId = workspaceIdForPointer(at: location),
              let workspace = controller.workspaceManager.descriptor(for: workspaceId)
        else {
            return nil
        }

        switch controller.settings.workspaces.layoutType(for: workspace.name) {
        case .niri,
             .defaultLayout:
            guard let engine = controller.niriEngine else { return nil }
            if controller.settings.focus.followsMouseOnlyFullyVisible {
                return fullyVisibleNiriHoverTarget(at: location, in: workspaceId, engine: engine)
            }
            guard let window = engine.hitTestFocusableWindow(point: location, in: workspaceId)
            else {
                return nil
            }
            return niriFocusFollowsMouseTarget(window, in: workspaceId, at: location)

        case .dwindle:
            guard let engine = controller.dwindleEngine else { return nil }
            let presentationTime = controller.animationClock.now()
            guard let token = engine.hitTestFocusableWindow(
                point: location,
                in: workspaceId,
                at: presentationTime
            ) else {
                return nil
            }
            return .dwindle(workspaceId: workspaceId, token: token)
        }
    }

    private struct HoverCandidate {
        let token: WindowToken
        let workspaceId: WorkspaceDescriptor.ID
        let mode: TrackedWindowMode
    }

    private func hoverCandidate(
        forWindowId windowId: Int, controller: WMController
    ) -> HoverCandidate? {
        let manager = controller.workspaceManager
        return manager.withEntry(forWindowId: windowId) { entry in
            if entry.mode == .floating,
               entry.managedReplacementMetadata?.isModal == true
               || entry.managedReplacementMetadata?.subrole == kAXFloatingWindowSubrole,
               !controller.settings.focus.raiseOnMouseFocusUntracked, manager.nativeManagedFocusToken?.pid == entry.pid
            {
                return nil
            }
            guard controller.isManagedWindowDisplayable(entry) else { return nil }
            return HoverCandidate(token: entry.token, workspaceId: entry.workspaceId, mode: entry.mode)
        } ?? nil
    }

    private func routedFocusFollowsMouseTarget(
        _ windowIdUnderPointer: Int, at location: CGPoint, controller: WMController
    ) -> FocusFollowsMouseTarget? {
        guard windowIdUnderPointer > 0,
              let entry = hoverCandidate(forWindowId: windowIdUnderPointer, controller: controller),
              controller.workspaceManager.monitorIdShowingWorkspace(entry.workspaceId) != nil,
              let workspace = controller.workspaceManager.descriptor(for: entry.workspaceId)
        else {
            return nil
        }

        switch entry.mode {
        case .floating:
            return .floating(token: entry.token)

        case .tiling:
            switch controller.settings.workspaces.layoutType(for: workspace.name) {
            case .niri,
                 .defaultLayout:
                guard let window = controller.niriEngine?.findNode(
                    for: entry.token,
                    in: entry.workspaceId
                ), controller.niriEngine?.isProjectedFocusableWindow(
                    window,
                    in: entry.workspaceId
                ) == true else {
                    return nil
                }
                return niriFocusFollowsMouseTarget(window, in: entry.workspaceId, at: location)

            case .dwindle:
                guard controller.dwindleEngine?.findNode(
                    for: entry.token,
                    in: entry.workspaceId
                ) != nil else {
                    return nil
                }
                return .dwindle(workspaceId: entry.workspaceId, token: entry.token)
            }
        }
    }

    private func niriFocusFollowsMouseTarget(
        _ window: NiriWindow,
        in workspaceId: WorkspaceDescriptor.ID,
        at location: CGPoint
    ) -> FocusFollowsMouseTarget? {
        guard let controller else { return nil }
        if controller.settings.focus.followsMouseOnlyFullyVisible {
            guard let monitor = controller.workspaceManager.monitor(for: workspaceId),
                  let entry = controller.workspaceManager.entry(for: window.token),
                  let frame = entry.axRef.flatMap(nativeWindowFrameProvider)
                  ?? controller.shellAppWindowManager.frame(for: entry.token),
                  !frame.isEmpty,
                  monitor.frame.contains(frame),
                  frame.contains(location)
            else { return nil }
        }
        return .niri(workspaceId: workspaceId, window: window)
    }

    private func fullyVisibleNiriHoverTarget(
        at location: CGPoint,
        in workspaceId: WorkspaceDescriptor.ID,
        engine: NiriLayoutEngine
    ) -> FocusFollowsMouseTarget? {
        var firstMatch: FocusFollowsMouseTarget?
        for column in engine.projectedColumns(in: workspaceId) {
            for window in column.windows where firstMatch == nil || window.isFullscreen {
                guard engine.isProjectedFocusableWindow(window, in: workspaceId),
                      let target = niriFocusFollowsMouseTarget(window, in: workspaceId, at: location)
                else { continue }
                if window.isFullscreen { return target }
                firstMatch = target
            }
        }
        return firstMatch
    }

    private func focusFollowsMouseToken(for target: FocusFollowsMouseTarget) -> WindowToken {
        switch target {
        case let .niri(_, window):
            window.token
        case let .dwindle(_, token):
            token
        case let .floating(token):
            token
        }
    }

    private func canLeaveFocusedWindow(
        _ source: WindowToken?, for token: WindowToken, controller: WMController
    ) -> Bool {
        guard let source, source.pid == token.pid, source != token,
              controller.workspaceManager.withEntry(source, {
                  $0.mode == .floating && $0.managedReplacementMetadata?.isModal == true
              }) == true else { return true }
        return controller.settings.focus.raiseOnMouseFocusUntracked
    }

    func latestFocusFollowsMouseToken() -> WindowToken? {
        guard let controller,
              let sample = state.latestFocusFollowsMouseSample,
              !isInputSuppressed,
              controller.isEnabled,
              controller.focusFollowsMouseEnabled,
              !controller.isOverviewOpen(),
              !shouldBlockOwnWindowHover(at: sample.location, windowIdUnderPointer: sample.windowIdUnderPointer),
              !controller.settings.focus.lockModifier.isHeld(inRawFlags: sample.modifiersRawValue),
              !state.isMoving,
              !state.isResizing,
              !isTrackpadSwipeSessionActive,
              controller.focusPolicyEngine.evaluate(.focusFollowsMouse).allowsFocusChange,
              !externalFocusBlocksFocusFollowsMouse,
              !hasPendingNativeFullscreenTransition(at: sample.location),
              !isPointerDisplayShowingFullscreenSpace(at: sample.location),
              let target = resolveFocusFollowsMouseTarget(
                  at: sample.location,
                  windowIdUnderPointer: sample.windowIdUnderPointer
              )
        else {
            return nil
        }
        let token = focusFollowsMouseToken(for: target)
        let source = controller.workspaceManager.nativeManagedFocusToken
        return canLeaveFocusedWindow(source, for: token, controller: controller) ? token : nil
    }

    private func activateFocusFollowsMouseTarget(_ target: FocusFollowsMouseTarget) {
        guard let controller else { return }

        switch target {
        case let .niri(workspaceId, window):
            controller.niriLayoutHandler.activatePointerHoveredWindow(
                window,
                in: workspaceId
            )
        case let .dwindle(workspaceId, token):
            controller.dwindleLayoutHandler.activateWindow(
                token,
                in: workspaceId,
                origin: .focusFollowsMouse,
                layoutRefresh: false
            )
        case let .floating(token):
            controller.focusWindow(token, origin: .focusFollowsMouse)
        }
    }
}
