// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

@MainActor func hasPendingNiriAnimationWork(
    state: ViewportState,
    driver: AnimationDriver,
    engine: NiriLayoutEngine,
    workspaceId: WorkspaceDescriptor.ID
) -> Bool {
    state.hasPendingOffsetAnimation
        || driver.hasMotion(in: workspaceId)
        || engine.hasAnyWindowAnimationsRunning(in: workspaceId)
        || engine.hasAnyColumnAnimationsRunning(in: workspaceId)
}

struct StructuralMutation: Equatable {
    let sourceWorkspaceId: WorkspaceDescriptor.ID
    let destinationWorkspaceId: WorkspaceDescriptor.ID
    let selectedHandle: WindowHandle
    let scrollWorkspaceId: WorkspaceDescriptor.ID?
    var preservesViewport = false

    var affectedWorkspaceIds: Set<WorkspaceDescriptor.ID> {
        if sourceWorkspaceId == destinationWorkspaceId {
            return [sourceWorkspaceId]
        }
        return [sourceWorkspaceId, destinationWorkspaceId]
    }
}

enum StructuralMutationOutcome: Equatable {
    case changed(StructuralMutation)
    case atWorkspaceEdge
    case unchanged

    var mutation: StructuralMutation? {
        guard case let .changed(mutation) = self else { return nil }
        return mutation
    }

    var didMutate: Bool {
        mutation != nil
    }
}

@MainActor final class NiriLayoutHandler {
    weak var controller: WMController?
    var layoutStepClock: @MainActor () -> TimeInterval = { CACurrentMediaTime() }
    var overflowReports: [WindowToken: TimeInterval] = [:]
    var isOverflowCheckScheduled = false
    var pendingColumnMessage: PendingColumnMessage?
    var preservedOverviewViewports: Set<WorkspaceDescriptor.ID> = []

    struct NiriLayoutPass {
        let motion: MotionSnapshot
        let wsId: WorkspaceDescriptor.ID
        let engine: NiriLayoutEngine
        let monitor: Monitor
        let orientation: Monitor.Orientation
        let insetFrame: CGRect
        let gap: CGFloat
        let windows: [LayoutWindowSnapshot]
        let windowTokens: [WindowToken]

        var interactionContext: NiriInteractionContext {
            NiriInteractionContext(
                workspaceId: wsId, motion: motion, workingFrame: insetFrame,
                gaps: gap, orientation: orientation
            )
        }

        var primarySpanKeyPath: KeyPath<NiriContainer, CGFloat> {
            switch orientation {
            case .horizontal: \.cachedWidth
            case .vertical: \.cachedHeight
            }
        }
    }

    struct RemovalContext {
        var existingHandleIds: Set<WindowToken>
        var wasEmptyBeforeSync: Bool
        var removalResult: NiriLayoutEngine.NiriRemovalResult
        var externallyRemovedColumn: Bool

        var removedColumn: Bool {
            externallyRemovedColumn || !removalResult.removedColumnIndicesBefore.isEmpty
        }
    }

    struct InsertionContext {
        var newTokens: [WindowToken]
        var tabLocalTokens: Set<WindowToken>
        var viewOriginBeforeInsertion: CGFloat?
    }

    struct ArrivalContext {
        var activateWindowToken: WindowToken?
        var rememberedFocusToken: WindowToken?
        var hasNewWindowArrival: Bool
        var shouldStartScrollForNewWindow: Bool
    }

    struct NiriStructuralMutation {
        let operation: LayoutOperation
        var stackSwap: (oldFrames: [WindowToken: CGRect], yContainmentFrame: CGRect?)?
    }

    enum WindowTarget {
        case focused
        case window(WindowHandle)
    }

    var scrollAnimationByDisplay: [CGDirectDisplayID: WorkspaceDescriptor.ID] = [:]
    var laidOutExclusions: [WorkspaceDescriptor.ID: Set<WindowToken>] = [:]
    var stackFramesBeforeExclusion: [WorkspaceDescriptor.ID: [WindowToken: CGRect]] = [:]
    var viewsBeforeExclusion: [WorkspaceDescriptor.ID: [NodeId: ExcludedColumnView]] = [:]

    struct ExcludedColumnView {
        let before: CGFloat
        let columnIds: [NodeId]
        let widths: [ProportionalSize]
    }

    init(controller: WMController?) {
        self.controller = controller
    }

    func requestLayoutCommandRelayout(
        in workspaceId: WorkspaceDescriptor.ID,
        postLayout: LayoutRefreshController.PostLayoutAction? = nil
    ) {
        controller?.layoutRefreshController.requestLayoutCommandRelayout(
            affectedWorkspaceIds: [workspaceId],
            postLayout: postLayout
        )
    }

    func recordLayoutOperation(
        _ operation: LayoutOperation,
        in workspaceId: WorkspaceDescriptor.ID,
        source: WMEventSource = .command
    ) {
        controller?.workspaceManager.recordLayoutOperation(operation, in: workspaceId, source: source)
    }

    func focusSelectedWindowAndRequestRelayout(
        in workspaceId: WorkspaceDescriptor.ID,
        raisesWindow: Bool = true,
        defersRetryRaise: Bool = false,
        queuesCoveredFocus: Bool = false
    ) {
        guard let controller else { return }
        let viewportState = controller.workspaceManager.niriViewportState(for: workspaceId)
        if let selectedNodeId = viewportState.selectedNodeId,
           let selectedWindow = controller.niriEngine?.findNode(
               by: selectedNodeId,
               in: workspaceId
           ) as? NiriWindow,
           controller.workspaceManager.entry(for: selectedWindow.token)?.workspaceId == workspaceId,
           !controller.isManagedWindowSuppressedByMacOS(selectedWindow.token)
        {
            let primaryNavigation = !raisesWindow && defersRetryRaise
            let crossesFullscreen = primaryNavigation && hasFullscreenOverlap(with: selectedWindow, in: workspaceId)
            controller.focusWindow(
                selectedWindow.token,
                origin: primaryNavigation && !crossesFullscreen ? .primaryNavigation : .keyboardOrProgrammatic,
                raisesWindow: raisesWindow,
                defersRetryRaise: defersRetryRaise,
                requiresWorkerRaise: crossesFullscreen,
                queuesCoveredFocus: queuesCoveredFocus
            )
        }
        requestLayoutCommandRelayout(in: workspaceId)
    }

    private func hasFullscreenOverlap(
        with selectedWindow: NiriWindow,
        in workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        guard let controller,
              let windows = controller.niriEngine?.root(for: workspaceId)?.allWindows,
              selectedWindow.isFullscreen || windows.contains(where: \.isFullscreen),
              let monitor = controller.workspaceManager.monitor(for: workspaceId),
              let selectedFrame = selectedWindow.renderedFrame,
              let selectedEntry = controller.workspaceManager.entry(for: selectedWindow.token),
              selectedEntry.layoutReason == .standard,
              selectedEntry.hiddenState == nil || selectedEntry.hiddenState?.offscreenSide != nil
        else { return false }
        let viewport = controller.niriWorkingFrame(for: monitor)
        let visibleSelectedFrame = selectedFrame.intersection(viewport)
        let enteringViewport = selectedEntry.hiddenState != nil || visibleSelectedFrame.isEmpty
        let overlapArea = enteringViewport ? viewport : visibleSelectedFrame

        return windows.contains { window in
            guard window !== selectedWindow,
                  window.isFullscreen || (selectedWindow.isFullscreen && !enteringViewport),
                  let entry = controller.workspaceManager.entry(for: window.token),
                  entry.workspaceId == workspaceId,
                  entry.mode == .tiling,
                  entry.layoutReason == .standard,
                  entry.hiddenState == nil,
                  !controller.workspaceManager.isWindowSuppressedByMacOS(entry),
                  let frame = window.renderedFrame
            else { return false }
            let overlap = frame.intersection(overlapArea)
            return !overlap.isEmpty
        }
    }

    func activatePointerHoveredWindow(
        _ window: NiriWindow,
        in workspaceId: WorkspaceDescriptor.ID
    ) {
        guard let controller, let engine = controller.niriEngine else { return }
        var shouldStartScrollAnimation = false
        var shouldRequestRelayout = false

        controller.workspaceManager.withNiriViewportState(for: workspaceId) { state in
            activateNode(
                window,
                in: workspaceId,
                state: &state,
                options: .init(
                    layoutRefresh: false,
                    axFocus: false,
                    startAnimation: false
                )
            )
            shouldStartScrollAnimation = state.hasPendingOffsetAnimation
            shouldRequestRelayout = state.offsetTransition.kind == .jump
        }

        controller.focusWindow(window.token, origin: .focusFollowsMouse)

        if shouldStartScrollAnimation {
            startScrollAnimationIfNeeded(
                for: workspaceId,
                state: controller.workspaceManager.niriViewportState(for: workspaceId),
                engine: engine
            )
        } else if shouldRequestRelayout {
            requestLayoutCommandRelayout(in: workspaceId)
        }
    }
}

struct NodeActivationOptions {
    var activateWindow: Bool = true
    var ensureVisible: Bool = true
    var preserveViewportAnchor: Bool = false
    var updateTimestamp: Bool = true
    var layoutRefresh: Bool = true
    var axFocus: Bool = true
    var focusOrigin: ManagedFocusOrigin = .keyboardOrProgrammatic
    var startAnimation: Bool = true
    var clickFocusWithoutScrolling: Bool = false
}

@MainActor struct NiriOperationContext {
    let controller: WMController
    let engine: NiriLayoutEngine
    let motion: MotionSnapshot
    let wsId: WorkspaceDescriptor.ID
    let windowNode: NiriWindow
    let monitor: Monitor
    let orientation: Monitor.Orientation
    let workingFrame: CGRect
    let gaps: CGFloat
    var layoutScale: CGFloat?

    func interactionContext(motion: MotionSnapshot) -> NiriInteractionContext {
        NiriInteractionContext(
            workspaceId: wsId, motion: motion, workingFrame: workingFrame,
            gaps: gaps, orientation: orientation
        )
    }

    func preparePredictedAnimation(
        state: ViewportState,
        oldFrames: [WindowToken: CGRect],
        yContainmentFrame: CGRect? = nil,
        edgeTuck: NiriEdgeTuck = .settledOnly
    ) {
        let animationTime = (engine.animationClock?.now() ?? CACurrentMediaTime()) + 2.0
        _ = engine.triggerMoveAnimations(
            in: wsId,
            oldFrames: oldFrames,
            newFrames: predictedFrames(state: state, at: animationTime, edgeTuck: edgeTuck),
            motion: motion,
            yContainmentFrame: yContainmentFrame
        )
    }

    func tuckForStackSwap(before: ViewportState, after: ViewportState) -> NiriEdgeTuck {
        guard before.activeColumnIndex == after.activeColumnIndex,
              before.viewOffset == after.viewOffset,
              !after.hasPendingOffsetAnimation,
              !controller.workspaceManager.animationDriver.hasMotion(in: wsId),
              !engine.hasAnyColumnAnimationsRunning(in: wsId)
        else { return .settledOnly }
        return .windowAnimations(engine.windowAnimationAxes(in: wsId))
    }

    func predictedFrames(
        state: ViewportState, at animationTime: TimeInterval, edgeTuck: NiriEdgeTuck = .settledOnly
    ) -> [WindowToken: CGRect] {
        let scale = layoutScale ?? NSScreen.screens.first(where: { $0.displayId == monitor.displayId })?
            .backingScaleFactor ?? 2.0
        let layoutFrames = controller.layoutFrames(for: monitor, scale: scale)
        let workingArea = WorkingAreaContext(
            workingFrame: workingFrame,
            singleWindowFrame: layoutFrames.workingFrame,
            borderSafeFillFrame: layoutFrames.borderSafeFillFrame,
            fullscreenLayoutFrame: controller.niriFullscreenLayoutFrame(
                layoutFrames.fullscreenLayoutFrame,
                workingFrame: layoutFrames.workingFrame,
                roomGapLimits: layoutFrames.roomGapLimits,
                monitor: monitor,
                gap: gaps
            ),
            viewFrame: monitor.frame,
            scale: scale
        )
        let layoutGaps = LayoutGaps(
            horizontal: gaps,
            vertical: gaps
        )
        return engine.calculateCombinedLayoutUsingPools(
            in: wsId,
            monitor: monitor,
            gaps: layoutGaps,
            state: state,
            workingArea: workingArea,
            animationTime: animationTime,
            edgeTuck: edgeTuck
        ).frames
    }

    func settledFrames(state: ViewportState) -> [WindowToken: CGRect] {
        predictedFrames(state: state, at: .infinity)
    }

    func captureTransferFrames() -> [WindowToken: CGRect] {
        guard motion.animationsEnabled, orientation == .vertical || windowNode.transferResize != nil else { return [:] }
        return engine.captureWindowFrames(in: wsId)
    }

    func prepareTransferAnimation(state: ViewportState, oldFrames: [WindowToken: CGRect]) {
        guard !oldFrames.isEmpty else { return }
        let manager = controller.workspaceManager
        let now = engine.animationClock?.now() ?? CACurrentMediaTime()
        let sample = manager.animationDriver.plannedRenderSample(
            in: wsId, localState: state, storeOffset: manager.niriViewportState(for: wsId).viewOffset, at: now
        )
        var presented = state
        presented.viewOffset = sample.offset
        let frames = predictedFrames(state: presented, at: sample.time)
        let horizontal = orientation == .horizontal
        let config = motion.scaled(engine.windowMovementAnimationConfig)
        let refreshRate = engine.displayRefreshRate(in: wsId)
        for (token, frame) in frames {
            guard let prior = oldFrames[token] else { continue }
            let delta = horizontal ? prior.minX - frame.minX : prior.minY - frame.minY
            guard delta != 0, let window = engine.findNode(for: token, in: wsId) else { continue }
            window.animateMoveFrom(
                displacement: horizontal ? CGPoint(x: delta, y: 0) : CGPoint(x: 0, y: delta),
                yContainmentFrame: horizontal ? nil : monitor.frame,
                startTime: sample.time, config: config, displayRefreshRate: refreshRate,
                animated: true
            )
        }
        if let crossing = windowNode.transferResize?.crossing {
            engine.synchronizeCrossing(
                crossing, in: wsId, config: config, at: sample.time
            )
        }
    }

    func prepareCapturedAnimation(oldFrames: [WindowToken: CGRect]) {
        let newFrames = engine.captureWindowFrames(in: wsId)
        _ = engine.triggerMoveAnimations(
            in: wsId,
            oldFrames: oldFrames,
            newFrames: newFrames,
            motion: motion
        )
    }
}

extension NiriLayoutHandler: LayoutSizable {}
