// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension MouseEventHandler {
    func beginModifierMouseResize(at location: CGPoint, modifiers: CGEventFlags, windowIdUnderPointer: Int?) -> Bool {
        eventIntake.drainNow()
        guard let controller, controller.isEnabled, !isInputSuppressed, !controller.isOverviewOpen(),
              tapInputs.capturedInteractionButton == nil, tapInputs.capturedOtherMouseButton == nil,
              !isInteractiveGestureActive, !isTrackpadSwipeSessionActive,
              pressedMouseButtonsProvider() & MouseButton.left.pressedMask == 0
        else { return false }
        let required = controller.settings.gestures.mouseResizeModifier.cgEventFlags
        guard !required.isEmpty, Self.modifierFlagsMatch(modifiers, required: required),
              !shouldBlockOwnWindowInput(at: location, windowIdUnderPointer: windowIdUnderPointer),
              !hasPendingNativeFullscreenTransition(at: location), !isPointerDisplayShowingFullscreenSpace(at: location)
        else { return false }

        let manager = controller.workspaceManager
        guard let monitor = location.monitorApproximation(in: manager.monitors), monitor.frame.contains(location),
              let workspace = manager.activeWorkspaceOrFirst(on: monitor.id)
        else { return false }
        let layout = manager.activeLayoutKind(for: workspace.id)
        guard let token = windowGestureTarget(
                  at: location, wsId: workspace.id, layoutType: layout == .dwindle ? .dwindle : .niri
              ),
              let entry = manager.entry(for: token), entry.mode == .tiling,
              controller.isManagedWindowDisplayable(entry),
              manager.cachedConstraints(for: token)?.isFixed != true,
              (windowIdUnderPointer ?? topmostWindowIdProvider(location)) == token.windowId
        else { return false }

        switch layout {
        case .dwindle:
            guard let engine = controller.dwindleEngine,
                  beginDwindleResize(
                      token: token, engine: engine, wsId: workspace.id, at: location,
                      edgePolicy: .nearestMovable, source: .mouse(.right)
                  )
            else { return false }
        case .niri:
            guard let engine = controller.niriEngine, let window = engine.findNode(for: token, in: workspace.id),
                  beginNiriResize(
                      window: window,
                      engine: engine,
                      wsId: workspace.id,
                      at: location,
                      source: .mouse(.right)
                  )
            else { return false }
        }

        controller.noteUserAction()
        state.modifierMouseResize = .init(
            token: token, workspaceId: workspace.id, monitorId: monitor.id, monitorRevision: manager.monitorRevision,
            layout: layout, appliedLocation: location
        )
        return true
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
