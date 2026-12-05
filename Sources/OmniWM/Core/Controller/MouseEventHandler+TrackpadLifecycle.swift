// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension MouseEventHandler {
    func commitGestureMode(
        metrics: GestureFrameMetrics,
        lockedContext: MouseInputState.LockedGestureContext,
        timestamp: TimeInterval
    ) -> Bool {
        guard let controller, var config = trackpadGestureConfig else {
            abortActiveGestureIfNeeded()
            return false
        }
        if let axis = lockedContext.workspaceAxis {
            config.workspaceSwipeAxis = axis
        }
        config.overviewAction = controller.settings.overview.enabled ? lockedContext.overviewAction : nil
        let translation = metrics.translation(surfaceAspectRatio: state.gestureSurfaceAspectRatio)
        guard let mode = TrackpadGestureIntent.resolveMode(
            config,
            fingerCount: lockedContext.fingerCount,
            cumulativeTranslation: translation,
            columnScrollAxis: lockedContext.columnScrollAxis,
            columnContextAvailable: lockedContext.columnScrollCandidate && controller.niriEngine != nil,
            windowContextAvailable: lockedContext.windowGestureTarget != nil
        ) else {
            dropGestureUnlessDirectionMayResolve(config, lockedContext: lockedContext, metrics: metrics)
            return false
        }
        if case .overview = mode, overviewGestureInteractive,
           !controller.windowActionHandler.beginOverviewGesture()
        {
            state.suppressGestureStartUntilAllTouchesLift = true
            resetGestureState()
            return false
        }
        if mode.isWindowInteraction, !beginGestureWindowInteraction(mode, lockedContext: lockedContext) {
            state.suppressGestureStartUntilAllTouchesLift = true
            resetGestureState()
            return false
        }
        MouseTrace.record("gesture: committed \(mode) with \(lockedContext.fingerCount) fingers")
        metrics.traceRecognition(mode, timestamp: timestamp)
        state.activeGestureMode = mode
        tapInputs.gesturePhase = .committed
        if case let .workspaceSwitch(axis) = mode {
            beginWorkspaceSwipe(axis: axis, metrics: metrics, timestamp: timestamp, controller: controller)
        } else {
            controller.layoutRefreshController.workspaceSwipe.otherGestureRecognized(on: lockedContext.monitorId)
        }
        return true
    }

    private func beginWorkspaceSwipe(
        axis: WorkspaceSwipeAxis,
        metrics: GestureFrameMetrics,
        timestamp: TimeInterval,
        controller: WMController
    ) {
        state.workspaceSwipeSensitivity = CGFloat(controller.settings.gestures.workspaceSwipeSensitivityUntracked)
        if controller.layoutRefreshController.workspaceSwipe.begin(
            axis: axis,
            cumulative: workspaceSwipeTravel(axis, x: metrics.cumulativeX, y: metrics.cumulativeY),
            timestamp: timestamp,
            recognitionMovement: SwipeEvent(
                delta: workspaceSwipeTravel(axis, x: metrics.rawDeltaX, y: metrics.rawDeltaY),
                timestamp: metrics.previousTimestamp
            )
        ) { state.workspaceSwipeFired = true }
    }

    private func dropGestureUnlessDirectionMayResolve(
        _ config: TrackpadGestureIntent.Config,
        lockedContext: MouseInputState.LockedGestureContext,
        metrics: GestureFrameMetrics
    ) {
        if lockedContext.windowGestureTarget == nil,
           TrackpadGestureIntent.directionMayStillResolve(
               config,
               fingerCount: lockedContext.fingerCount,
               cumulativeTranslation: CGVector(dx: metrics.cumulativeX, dy: metrics.cumulativeY),
               surfaceAspectRatio: state.gestureSurfaceAspectRatio
           )
        {
            return
        }
        state.suppressGestureStartUntilAllTouchesLift = true
        if lockedContext.fingerCount != TrackpadGestureIntent.appScrollFingerCount {
            state.droppedGestureContext = lockedContext
        }
        resetGestureState()
    }

    func holdGestureForMoreFingers(
        metrics: GestureFrameMetrics,
        lockedContext: MouseInputState.LockedGestureContext,
        timestamp: TimeInterval
    ) -> Bool {
        guard timestamp - state.gestureArmedTimestamp < TrackpadGestureIntent.fingerLandingSettleInterval,
              let controller, let config = trackpadGestureConfig,
              let workspace = controller.workspaceManager.descriptor(for: lockedContext.workspaceId),
              TrackpadGestureIntent.awaitsMoreFingers(
                  config, fingerCount: lockedContext.fingerCount, overviewAction: lockedContext.overviewAction,
                  columnContextAvailable: supportsColumnScroll(
                      controller.settings.workspaces.layoutType(for: workspace.name), in: controller
                  )
              )
        else { return false }
        state.heldGestureFrames.append((metrics, timestamp))
        return true
    }

    func commitHeldGesture() {
        let held = state.heldGestureFrames
        state.heldGestureFrames = []
        guard let lockedContext = state.lockedGestureContext,
              let monitor = controller?.workspaceManager.monitor(byId: lockedContext.monitorId),
              let start = held.firstIndex(where: { frame in
                  tapInputs.gesturePhase == .armed && frame.metrics.reachesRecognitionThreshold
                      && commitGestureMode(
                          metrics: frame.metrics,
                          lockedContext: lockedContext,
                          timestamp: frame.timestamp
                      )
              })
        else { return }
        for frame in held[start...] where tapInputs.gesturePhase == .committed {
            dispatchCommittedGestureFrame(
                metrics: frame.metrics, lockedContext: lockedContext, monitor: monitor, timestamp: frame.timestamp
            )
        }
    }

    func dispatchCommittedGestureFrame(
        metrics: GestureFrameMetrics,
        lockedContext: MouseInputState.LockedGestureContext,
        monitor: Monitor,
        timestamp: TimeInterval
    ) {
        guard let controller else { return }
        switch state.activeGestureMode {
        case let .overview(action):
            handleOverviewSwipe(action, metrics: metrics, timestamp: timestamp)
        case .columnScroll:
            guard let engine = controller.niriEngine else {
                abortActiveGestureIfNeeded()
                return
            }
            let horizontal = lockedContext.columnScrollAxis == .horizontal
            let orientation: Monitor.Orientation = horizontal ? .horizontal : .vertical
            let primaryDelta = horizontal ? metrics.rawDeltaX : metrics.rawDeltaY
            var deltaUnits = primaryDelta * CGFloat(controller.settings.gestures.scrollSensitivity)
            if controller.settings.gestures.invertDirection {
                deltaUnits = -deltaUnits
            }
            applyTrackpadViewportScrollDelta(
                deltaUnits,
                engine: engine,
                wsId: lockedContext.workspaceId,
                monitor: monitor,
                orientation: orientation,
                timestamp: timestamp
            )
        case let .workspaceSwitch(axis):
            dispatchWorkspaceSwipeFrame(
                axis: axis,
                metrics: metrics,
                monitorId: lockedContext.monitorId,
                timestamp: timestamp
            )
        case .windowMove:
            guard state.gestureOwnsWindowInteraction, state.isMoving else {
                abortActiveGestureIfNeeded()
                return
            }
            let speed = controller.settings.gestures.windowMoveSensitivity
            let point = gestureWindowLocation(for: lockedContext, in: monitor.frame, speed: speed, clamp: true)
            updateActiveMove(at: point, on: monitor)
        case .windowResize:
            guard state.gestureOwnsWindowInteraction, state.isResizing else {
                abortActiveGestureIfNeeded()
                return
            }
            let speed = controller.settings.gestures.windowResizeSensitivity
            let point = gestureWindowLocation(for: lockedContext, in: monitor.frame, speed: speed, clamp: false)
            updateManagedResize(at: point)
        case nil:
            abortActiveGestureIfNeeded()
        }
    }

    private func dispatchWorkspaceSwipeFrame(
        axis: WorkspaceSwipeAxis,
        metrics: GestureFrameMetrics,
        monitorId: Monitor.ID,
        timestamp: TimeInterval
    ) {
        guard let controller else { return }
        let cumulative = workspaceSwipeTravel(axis, x: metrics.cumulativeX, y: metrics.cumulativeY)
        if controller.layoutRefreshController.workspaceSwipe.update(
            cumulative: cumulative,
            timestamp: timestamp
        ) { return }
        handleWorkspaceSwipeFrame(axis: axis, cumulative: cumulative, monitorId: monitorId)
    }

    private func workspaceSwipeTravel(_ axis: WorkspaceSwipeAxis, x: CGFloat, y: CGFloat) -> CGFloat {
        (axis == .horizontal ? x : y) * state.workspaceSwipeSensitivity
    }

    private func handleOverviewSwipe(
        _ action: OverviewGestureAction,
        metrics: GestureFrameMetrics,
        timestamp: TimeInterval
    ) {
        guard let controller, controller.settings.overview.enabled,
              controller.settings.gestures.overviewGestureEnabled
        else {
            abortActiveGestureIfNeeded()
            return
        }
        if overviewGestureInteractive {
            controller.windowActionHandler.updateOverviewGesture(
                cumulativeUnits: Double(metrics.cumulativeY),
                timestamp: timestamp,
                recognitionMovement: action == .resume ? nil : SwipeEvent(
                    delta: Double(metrics.rawDeltaY), timestamp: metrics.previousTimestamp
                )
            )
            return
        }
        let translation = CGPoint(x: metrics.cumulativeX, y: metrics.cumulativeY)
        guard TrackpadGestureIntent.overviewTriggered(
            action: action, translation: translation, surfaceAspectRatio: state.gestureSurfaceAspectRatio
        ) else { return }
        retainConsumedTrackpadSession()
        state.suppressGestureStartUntilAllTouchesLift = true
        tapInputs.consumeTrackpadScrollUntilAllTouchesLift = true
        tapInputs.suppressTrackpadMomentumScroll = true
        resetGestureState(settleViewportGesture: false)
        switch action {
        case .open:
            controller.windowActionHandler.openOverview()
        case .close:
            controller.windowActionHandler.dismissOverview()
        case .resume:
            break
        }
    }

    private func handleWorkspaceSwipeFrame(
        axis: WorkspaceSwipeAxis,
        cumulative: CGFloat,
        monitorId: Monitor.ID
    ) {
        guard !state.workspaceSwipeFired,
              abs(cumulative) >= TrackpadGestureIntent.workspaceSwipeTriggerUnits,
              let isNext = TrackpadGestureIntent.isNextWorkspace(
                  axis: axis,
                  displacement: cumulative,
                  naturalDirection: controller?.settings.gestures.invertDirection ?? true
              )
        else { return }
        state.workspaceSwipeFired = true
        controller?.workspaceNavigationHandler.switchWorkspaceBySwipe(isNext: isNext, monitorId: monitorId)
    }

    func finishCommittedGestureOnRelease(timestamp: TimeInterval, allowFlick: Bool) {
        guard let lockedContext = state.lockedGestureContext else {
            assertionFailure("Committed gesture missing locked context")
            return
        }
        switch state.activeGestureMode {
        case .overview:
            controller?.windowActionHandler.endOverviewGesture(timestamp: allowFlick ? timestamp : nil)
            tapInputs.suppressTrackpadMomentumScroll = true
        case let .workspaceSwitch(axis):
            finalizeWorkspaceSwipe(
                monitorId: lockedContext.monitorId,
                axis: axis,
                allowFlick: allowFlick,
                timestamp: timestamp
            )
        case .windowMove,
             .windowResize:
            if allowFlick {
                commitGestureWindowInteraction(lockedContext: lockedContext)
            } else {
                cancelGestureWindowInteraction()
            }
        default:
            if let engine = controller?.niriEngine {
                finalizeOrCancelCommittedGesture(
                    using: lockedContext,
                    engine: engine,
                    shouldFocusSelection: allowFlick,
                    timestamp: timestamp
                )
            } else {
                cancelCommittedGestureViewportState(for: lockedContext.workspaceId)
            }
        }
    }

    private func finalizeWorkspaceSwipe(
        monitorId: Monitor.ID,
        axis: WorkspaceSwipeAxis,
        allowFlick: Bool,
        timestamp: TimeInterval
    ) {
        defer { tapInputs.suppressTrackpadMomentumScroll = true }
        if controller?.layoutRefreshController.workspaceSwipe
            .release(timestamp: timestamp, allowFlick: allowFlick) == true
        {
            return
        }
        defer {
            TrackpadScrollTrace.record(.workspaceFallback(
                cumulative: Double((axis == .horizontal
                        ? state.gestureLastAverageX - state.gestureStartX
                        : state.gestureLastAverageY - state.gestureStartY)
                    * GestureEventSnapshot.normalizedPositionToGestureUnits),
                velocity: state.workspaceSwipeTracker.velocity(), allowFlick: allowFlick,
                fired: state.workspaceSwipeFired
            ))
        }
        guard let controller, allowFlick, !state.workspaceSwipeFired else { return }
        let cumulative = (axis == .horizontal
            ? state.gestureLastAverageX - state.gestureStartX
            : state.gestureLastAverageY - state.gestureStartY)
            * GestureEventSnapshot.normalizedPositionToGestureUnits
        guard let displacement = TrackpadGestureIntent.releaseFlickDisplacement(
                  cumulativeAxisUnits: cumulative,
                  velocity: state.workspaceSwipeTracker.velocity(atRelease: timestamp)
                      * Double(state.workspaceSwipeSensitivity)
              ),
              let isNext = TrackpadGestureIntent.isNextWorkspace(
                  axis: axis,
                  displacement: displacement,
                  naturalDirection: controller.settings.gestures.invertDirection
              )
        else { return }
        state.workspaceSwipeFired = true
        controller.workspaceNavigationHandler.switchWorkspaceBySwipe(isNext: isNext, monitorId: monitorId)
    }

    func finalizeOrCancelCommittedGesture(
        using lockedContext: MouseInputState.LockedGestureContext,
        engine: NiriLayoutEngine,
        shouldFocusSelection: Bool,
        timestamp: TimeInterval? = nil
    ) {
        guard let controller else { return }
        let wsId = lockedContext.workspaceId
        guard let monitor = controller.workspaceManager.monitor(byId: lockedContext.monitorId) else {
            cancelCommittedGestureViewportState(for: wsId)
            return
        }

        let geometry = controller.niriInteractionGeometry(for: monitor)
        let orientation: Monitor.Orientation = lockedContext.columnScrollAxis == .horizontal
            ? .horizontal
            : .vertical
        let viewportSpan = orientation == .horizontal
            ? geometry.workingFrame.width
            : geometry.workingFrame.height

        guard let sample = controller.workspaceManager.animationDriver.sampleGestureEnd(
            in: wsId,
            isTrackpad: true,
            viewportWidth: Double(viewportSpan),
            timestamp: timestamp
        ) else { return }

        let baseOffset = Double(controller.workspaceManager.niriViewportState(for: wsId).viewOffset)
        let settings = engine.effectiveSettings(in: wsId)

        var selectedWindow: NiriWindow?
        controller.workspaceManager.withNiriViewportState(for: wsId) { endState in
            selectedWindow = engine.endProjectedGesture(
                state: &endState,
                context: NiriInteractionContext(
                    workspaceId: wsId,
                    motion: controller.motionPolicy.snapshot(),
                    workingFrame: geometry.workingFrame,
                    gaps: geometry.innerGap,
                    orientation: orientation
                ),
                currentOffset: baseOffset + sample.relativeOffset,
                projectedOffset: baseOffset + sample.relativeProjectedOffset,
                snapToColumn: controller.settings.gestures.trackpadScrollStyle == .snap,
                centerMode: settings.centerFocusedColumn,
                alwaysCenterSingleColumn: settings.alwaysCenterSingleColumn,
                viewFrame: monitor.frame,
                scale: geometry.scale
            )
        }
        completeTrackpadViewportGesture(selectedWindow, engine: engine, workspaceId: wsId, focus: shouldFocusSelection)
    }

    private func completeTrackpadViewportGesture(
        _ selectedWindow: NiriWindow?, engine: NiriLayoutEngine, workspaceId wsId: WorkspaceDescriptor.ID,
        focus shouldFocusSelection: Bool
    ) {
        guard let controller else { return }
        if let selectedWindow {
            rememberViewportFocusAnchor(selectedWindow, engine: engine, wsId: wsId)
            if shouldFocusSelection {
                focusViewportSelectionAfterGesture(selectedWindow)
            }
        }
        if controller.workspaceManager.animationDriver.hasMotion(in: wsId) {
            controller.layoutRefreshController.startScrollAnimation(for: wsId)
        } else {
            controller.layoutRefreshController.requestImmediateRelayout(reason: .interactiveGesture)
        }
    }

    func finalizeCommittedGestureAfterTouchRelease(timestamp: TimeInterval) {
        retainConsumedTrackpadSession()
        finishCommittedGestureOnRelease(timestamp: timestamp, allowFlick: true)
        state.suppressGestureStartUntilAllTouchesLift = true
        tapInputs.consumeTrackpadScrollUntilAllTouchesLift = true
        resetGestureState()
        tapInputs.suppressTrackpadMomentumScroll = true
    }

    func cancelCommittedGestureViewportState(
        for wsId: WorkspaceDescriptor.ID,
        requestRelayout: Bool = true
    ) {
        guard let controller else { return }
        let driver = controller.workspaceManager.animationDriver
        let semanticOffset = controller.workspaceManager.niriViewportState(for: wsId).viewOffset
        guard let liveOffset = driver.liveViewOffset(in: wsId, semanticOffset: semanticOffset) else { return }
        controller.workspaceManager.withNiriViewportState(for: wsId) { vstate in
            vstate.jumpOffset(to: liveOffset)
            vstate.viewOffsetToRestore = nil
            vstate.activatePrevColumnOnRemoval = nil
        }
        if requestRelayout {
            controller.layoutRefreshController.requestImmediateRelayout(reason: .interactiveGesture)
        }
    }

    func abortActiveGestureIfNeeded() {
        if tapInputs.gesturePhase == .committed {
            retainConsumedTrackpadSession()
            if case .overview = state.activeGestureMode {
                tapInputs.suppressTrackpadMomentumScroll = true
            } else if case .workspaceSwitch = state.activeGestureMode {
                controller?.layoutRefreshController.workspaceSwipe.cancel(reason: "gesture-aborted")
                tapInputs.suppressTrackpadMomentumScroll = true
            } else if state.activeGestureMode?.isWindowInteraction == true {
                cancelGestureWindowInteraction()
            } else if let lockedContext = state.lockedGestureContext {
                if let engine = controller?.niriEngine {
                    finalizeOrCancelCommittedGesture(
                        using: lockedContext,
                        engine: engine,
                        shouldFocusSelection: false
                    )
                } else {
                    cancelCommittedGestureViewportState(for: lockedContext.workspaceId)
                }
            } else {
                assertionFailure("Committed gesture missing locked context")
            }
            state.suppressGestureStartUntilAllTouchesLift = true
            tapInputs.consumeTrackpadScrollUntilAllTouchesLift = true
        }
        resetGestureState()
    }

    func resetGestureState(settleViewportGesture: Bool = true) {
        controller?.layoutRefreshController.workspaceSwipe.stopPreparing(warm: true)
        cancelGestureWindowInteraction()
        if state.lockedGestureContext?.overviewAction != nil {
            controller?.windowActionHandler.endOverviewGesture(timestamp: nil)
        }
        if settleViewportGesture,
           let lockedContext = state.lockedGestureContext,
           controller?.workspaceManager.animationDriver.hasGesture(in: lockedContext.workspaceId) == true
        {
            cancelCommittedGestureViewportState(for: lockedContext.workspaceId)
        }
        tapInputs.gesturePhase = .idle
        state.gestureStartX = 0.0
        state.gestureStartY = 0.0
        state.gestureLastAverageX = 0.0
        state.gestureLastAverageY = 0.0
        state.gestureLastTimestamp = 0
        state.gestureArmedTimestamp = 0
        state.heldGestureFrames = []
        state.lockedGestureContext = nil
        state.activeGestureMode = nil
        state.gestureFingerCountMismatchSince = nil
        state.viewportGestureSessionID = nil
        state.workspaceSwipeFired = false
        state.workspaceSwipeSensitivity = 1
    }
}
