// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension MouseEventHandler {
    struct ScrollContext {
        let engine: NiriLayoutEngine
        let wsId: WorkspaceDescriptor.ID
        let monitor: Monitor
    }

    func applyTrackpadViewportScrollDelta(
        _ delta: CGFloat,
        engine: NiriLayoutEngine,
        wsId: WorkspaceDescriptor.ID,
        monitor: Monitor,
        orientation: Monitor.Orientation,
        timestamp: TimeInterval = CACurrentMediaTime()
    ) {
        guard let controller else { return }
        let insetFrame = controller.niriWorkingFrame(for: monitor)
        let driver = controller.workspaceManager.animationDriver
        let viewportSpan = orientation == .horizontal ? insetFrame.width : insetFrame.height

        if !driver.hasGesture(in: wsId) {
            guard !engine.columns(in: wsId).isEmpty else { return }
            let semanticOffset = controller.workspaceManager.niriViewportState(for: wsId).viewOffset
            if let liveOffset = driver.liveViewOffset(in: wsId, semanticOffset: semanticOffset) {
                controller.workspaceManager.withNiriViewportState(for: wsId) { vstate in
                    vstate.jumpOffset(to: liveOffset)
                }
            }
            if engine.effectiveSettings(in: wsId).edgeOverscroll != .disabled {
                controller.workspaceManager.withNiriViewportState(for: wsId) { vstate in
                    vstate.preservesGestureOffset = true
                }
            }
            if driver.beginGesture(in: wsId, isTrackpad: true, timestamp: timestamp) != nil,
               engine.fullSpanViewportRestoreCount > 0,
               engine.states[wsId]?.fullSpanViewportRestore != nil
            {
                controller.workspaceManager.withEngineMutationScope(in: wsId) {
                    engine.discardFullSpanViewportRestore(in: wsId)
                }
            }
        }

        guard let gestureSessionID = driver.gestureSessionID(in: wsId) else {
            resetGestureState()
            return
        }
        state.viewportGestureSessionID = gestureSessionID

        let moved = driver.updateGesture(
            in: wsId,
            delta: Double(delta),
            timestamp: timestamp,
            isTrackpad: true,
            viewportWidth: Double(viewportSpan),
            clockOffset: state.gestureClockOffset
        )
        let refreshController = controller.layoutRefreshController
        refreshController.startScrollAnimation(for: wsId, forGesture: true)
        refreshController.slidePictures?.fingersReported(moved: moved, at: timestamp)
        if moved, state.viewportGestureSessionID == gestureSessionID,
           !controller.niriLayoutHandler.applyTrackpadMovement(in: wsId, engine: engine, monitor: monitor)
        {
            driver.deferTrackpadLayout(in: wsId, sessionID: gestureSessionID)
        }
    }

    func resolveScrollContext(at location: CGPoint) -> ScrollContext? {
        guard let controller,
              let engine = controller.niriEngine
        else {
            return nil
        }

        let monitors = controller.workspaceManager.monitors
        guard let monitor = location.monitorApproximation(in: monitors),
              let workspace = controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)
        else {
            return nil
        }

        switch controller.settings.workspaces.layoutType(for: workspace.name) {
        case .niri,
             .defaultLayout:
            return ScrollContext(engine: engine, wsId: workspace.id, monitor: monitor)
        case .dwindle:
            return nil
        }
    }

    func currentSelectionNode(
        engine: NiriLayoutEngine,
        wsId: WorkspaceDescriptor.ID,
        state: ViewportState,
        columns: [NiriProjectedColumn]? = nil
    ) -> NiriNode? {
        if let selectedNodeId = state.selectedNodeId,
           let selectedNode = engine.findNode(by: selectedNodeId, in: wsId)
        {
            let isExcluded = (selectedNode as? NiriWindow).map {
                engine.isExcludedFromProjection($0.token, in: wsId)
            } == true
            if !isExcluded {
                return selectedNode
            }
        }

        let columns = columns ?? engine.projectedColumns(in: wsId)
        guard !columns.isEmpty else { return nil }
        let activeColumnIndex = engine.projectedActiveColumnIndex(
            state: state,
            columns: columns,
            in: wsId
        )
        guard columns.indices.contains(activeColumnIndex) else { return nil }
        return engine.projectedActiveWindow(in: columns[activeColumnIndex])
    }

    func focusViewportSelectionAfterGesture(
        _ window: NiriWindow, in workspaceId: WorkspaceDescriptor.ID, orientation: Monitor.Orientation
    ) {
        guard let controller else { return }
        guard !controller.hasFrontmostOwnedWindow else { return }
        let pending = controller.workspaceManager.pendingFocusedToken
        if controller.workspaceManager.selectedManagedToken == window.token {
            guard let pending, pending != window.token else { return }
        } else if pending == window.token, controller.intentLedger.activeManagedRequest?.origin == .viewportGesture {
            return
        }
        let animatesViewport = controller.workspaceManager.animationDriver.hasMotion(in: workspaceId)
        controller.focusWindow(
            window.token,
            origin: .viewportGesture,
            raisesWindow: !animatesViewport,
            defersRetryRaise: animatesViewport,
            gestureLandingOrientation: animatesViewport ? orientation : nil
        )
    }

    func rememberViewportFocusAnchor(
        _ window: NiriWindow,
        engine: NiriLayoutEngine,
        wsId: WorkspaceDescriptor.ID
    ) {
        guard let controller else { return }
        _ = controller.workspaceManager.applySessionPatch(
            .init(
                workspaceId: wsId,
                viewportState: nil,
                rememberedFocusToken: window.token,
                plannedSeq: controller.workspaceManager.worldSeq
            )
        )
        controller.workspaceManager.withEngineMutationScope {
            engine.updateFocusTimestamp(for: window.id, in: wsId)
        }
    }
}
