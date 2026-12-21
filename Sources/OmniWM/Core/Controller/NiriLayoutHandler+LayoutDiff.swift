// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

struct NiriLayoutDiffContext {
    let engine: NiriLayoutEngine
    let workspaceId: WorkspaceDescriptor.ID
    let canRestoreHiddenWorkspaceWindows: Bool
    let reassertHidden: Bool
    var excludedTokens: Set<WindowToken> = []
    var pendingParkWindowIds: Set<Int> = []
    var settledContext: (monitor: LayoutMonitorSnapshot, state: ViewportState)?
    var navigation: SpringAnimation.Navigation = .none
}

extension NiriLayoutHandler {
    func computeLayoutPlan(
        pass: NiriLayoutPass,
        state: ViewportState,
        selection: (viewportNeedsRecalc: Bool, rememberedFocusToken: WindowToken?),
        arrival: ArrivalContext,
        snapshot: NiriWorkspaceSnapshot,
        firstProjection: consuming [NiriProjectedColumn]? = nil
    ) -> WorkspaceLayoutPlan {
        let rememberedFocusToken = arrival.rememberedFocusToken ?? selection.rememberedFocusToken
        let stripStationary = relayoutStripIsStationary(pass: pass, state: state, snapshot: snapshot)
        let windowAxes = stripStationary ? pass.engine.windowAnimationAxes(in: pass.wsId) : []
        var isSettled = stripStationary && windowAxes.isEmpty
        var (frames, hiddenHandles) = calculateRelayoutFrames(
            pass: pass, state: state, snapshot: snapshot,
            isSettled: isSettled, edgeTuck: stripStationary ? .windowAnimations(windowAxes) : .settledOnly,
            projection: consume firstProjection
        )

        var directives = relayoutAnimationDirectives(
            pass: pass, state: state, snapshot: snapshot,
            viewportNeedsRecalc: selection.viewportNeedsRecalc, arrival: arrival
        )

        let updatedAxes = stripStationary && pass.motion.animationsEnabled
            ? pass.engine.windowAnimationAxes(in: pass.wsId) : []
        if pass.motion.animationsEnabled, stripStationary
            ? !updatedAxes.isEmpty : pass.engine.hasAnyWindowAnimationsRunning(in: pass.wsId)
        {
            isSettled = false
            (frames, hiddenHandles) = calculateRelayoutFrames(
                pass: pass,
                state: state,
                snapshot: snapshot,
                isSettled: isSettled,
                edgeTuck: stripStationary ? .windowAnimations(updatedAxes) : .settledOnly,
                animationTime: pass.engine.animationClock?.now() ?? CACurrentMediaTime()
            )
        }
        let diff = relayoutDiff(
            (frames, hiddenHandles), pass: pass, state: state, snapshot: snapshot, isSettled: isSettled
        )
        let hasPendingAnimationWork = completeAnimationDirectives(&directives, pass: pass, state: state)
        return WorkspaceLayoutPlan(
            workspaceId: pass.wsId,
            monitor: snapshot.monitor,
            sessionPatch: WorkspaceSessionPatch(
                workspaceId: pass.wsId,
                viewportState: state,
                rememberedFocusToken: rememberedFocusToken,
                plannedSeq: snapshot.plannedSeq
            ),
            diff: diff,
            animationDirectives: directives,
            isActiveWorkspace: snapshot.isActiveWorkspace,
            isSlideInFlight: hasPendingAnimationWork
        )
    }

    private func relayoutStripIsStationary(
        pass: NiriLayoutPass, state: ViewportState, snapshot: NiriWorkspaceSnapshot
    ) -> Bool {
        let animatesRemoval = pass.motion.animationsEnabled && snapshot.removalSeed?.oldFrames.isEmpty == false
        return !animatesRemoval && !state.hasPendingOffsetAnimation
            && controller?.workspaceManager.animationDriver.hasMotion(in: pass.wsId) == false
            && !pass.engine.hasAnyColumnAnimationsRunning(in: pass.wsId)
    }

    private func relayoutDiff(
        _ layout: (frames: [WindowToken: CGRect], hiddenHandles: [WindowToken: HideSide]),
        pass: NiriLayoutPass,
        state: ViewportState,
        snapshot: NiriWorkspaceSnapshot,
        isSettled: Bool
    ) -> WorkspaceLayoutDiff {
        var diff = layoutDiff(
            windows: snapshot.windows,
            frames: layout.frames,
            hiddenHandles: layout.hiddenHandles,
            context: NiriLayoutDiffContext(
                engine: pass.engine,
                workspaceId: pass.wsId,
                canRestoreHiddenWorkspaceWindows: snapshot.isActiveWorkspace,
                reassertHidden: true,
                excludedTokens: snapshot.excludedTokens,
                settledContext: isSettled ? (snapshot.monitor, state) : nil,
                navigation: !isSettled && snapshot.isActiveWorkspace
                    && !pass.engine.hasWidthPresetRechecks && hasScrollAnimation(for: pass.wsId)
                    ? controller?.workspaceManager.animationDriver.navigationSpring(in: pass.wsId) ?? .none : .none
            )
        )
        diff.showsSharedEdgePreviews = snapshot.showsSharedEdgePreviews
        diff.parksFullWidthNeighbors = pass.engine.layoutPool.parksFullWidthNeighbors
        diff.edgeHiddenFrames = edgeHiddenFrames(engine: pass.engine, snapshot: snapshot)
        if snapshot.edgePictures.isAvailable {
            diff.picturePreparation = picturePreparation(
                engine: pass.engine, snapshot: snapshot, state: state, isSettled: isSettled
            )
        }
        return diff
    }

    func edgeHiddenFrames(engine: NiriLayoutEngine, snapshot: NiriWorkspaceSnapshot) -> [WindowToken: CGRect] {
        engine.layoutPool.edgeHiddenFrames.filter { token, _ in
            snapshot.windows.contains { $0.token == token && !$0.isNativeFullscreenSuspended }
                && !snapshot.excludedTokens.contains(token)
        }
    }

    @inline(never)
    func layoutDiff(
        windows: [LayoutWindowSnapshot],
        frames: [WindowToken: CGRect],
        hiddenHandles: [WindowToken: HideSide],
        context: NiriLayoutDiffContext
    ) -> WorkspaceLayoutDiff {
        var diff: WorkspaceLayoutDiff
        if context.navigation != .none, let controller {
            diff = layoutDiff(
                windows: windows, frames: frames, hiddenHandles: hiddenHandles,
                context: context, movingAX: controller.axManager
            )
        } else {
            diff = layoutDiff(
                windows: windows, frames: frames, hiddenHandles: hiddenHandles, context: context, movingAX: nil
            )
        }
        if context.engine.hasWidthPresetRechecks {
            applyWidthPresetRechecks(to: &diff.frameChanges, context: context)
        }
        return diff
    }

    private func layoutDiff(
        windows: [LayoutWindowSnapshot],
        frames: [WindowToken: CGRect],
        hiddenHandles: [WindowToken: HideSide],
        context: NiriLayoutDiffContext,
        movingAX: AXManager?
    ) -> WorkspaceLayoutDiff {
        var diff = WorkspaceLayoutDiff()
        diff.frameChanges.reserveCapacity(windows.count)
        let workspace = context.engine.states[context.workspaceId]
        let liveDrag = projectedFloatingWindow(engine: context.engine, in: context.workspaceId)
        for window in windows {
            let token = window.token
            if window.isNativeFullscreenSuspended {
                appendNativeFullscreenSlot(
                    window, frames: frames, hiddenHandles: hiddenHandles, context: context, diff: &diff
                )
                continue
            }
            if let liveDrag, liveDrag.token == token {
                appendLiveFloatingFrame(
                    liveDrag.floatingFrame, for: window, in: workspace, context: context, diff: &diff
                )
                continue
            }
            if context.excludedTokens.contains(token) { continue }
            let previousOffscreenSide = window.hiddenState?.offscreenSide
            if let side = hiddenHandles[token] {
                if previousOffscreenSide != side || context.reassertHidden
                    || context.pendingParkWindowIds.contains(token.windowId)
                {
                    diff.visibilityChanges.append(.hide(token, side: side))
                }
                continue
            }
            if previousOffscreenSide != nil, frames[token] != nil {
                diff.visibilityChanges.append(.show(token))
            }
            if context.canRestoreHiddenWorkspaceWindows, let hidden = window.hiddenState, hidden.workspaceInactive {
                diff.restoreChanges.append(.init(token: token, hiddenState: hidden))
            }
            guard let frame = frames[token] else { continue }
            let node = workspace?.nodesByToken[token]
            if let movingAX, window.hiddenState == nil, node?.sizingMode == .normal,
               movingAX.animationFrameComponents(for: token.windowId, targetFrame: frame) == .position
            {
                var move = LayoutFrameChange(token: token, frame: frame, components: .position, forceApply: false)
                move.isForwardNavigationSample = context.navigation == .forward
                diff.frameChanges.append(move)
            } else {
                diff.frameChanges.append(layoutFrameChange(token: token, frame: frame, node: node, context: context))
            }
        }
        return diff
    }

    private func projectedFloatingWindow(
        engine: NiriLayoutEngine,
        in workspaceId: WorkspaceDescriptor.ID
    ) -> (token: WindowToken, floatingFrame: CGRect?)? {
        if let liveDrag = engine.liveDraggedWindow(in: workspaceId) { return liveDrag }
        guard let move = engine.interactiveMove, move.workspaceId == workspaceId,
              let frame = move.floatingFrame
        else { return nil }
        return (move.windowToken, frame)
    }

    private func appendLiveFloatingFrame(
        _ floating: CGRect?,
        for window: LayoutWindowSnapshot,
        in workspace: NiriWorkspaceState?,
        context: NiriLayoutDiffContext,
        diff: inout WorkspaceLayoutDiff
    ) {
        let token = window.token
        guard let floating, !context.excludedTokens.contains(token) else { return }
        if window.hiddenState != nil {
            diff.visibilityChanges.append(.show(token))
        }
        diff.frameChanges.append(layoutFrameChange(
            token: token, frame: floating, node: workspace?.nodesByToken[token], context: context, isFloating: true
        ))
    }

    private func appendNativeFullscreenSlot(
        _ window: LayoutWindowSnapshot,
        frames: [WindowToken: CGRect],
        hiddenHandles: [WindowToken: HideSide],
        context: NiriLayoutDiffContext,
        diff: inout WorkspaceLayoutDiff
    ) {
        guard let originalToken = window.nativeFullscreenOriginalToken else { return }
        let token = window.token
        let frame = frames[token]
        let validFrame = frame.map { !$0.isNull && !$0.isInfinite && $0.width > 1 && $0.height > 1 } == true
        diff.nativeFullscreenSlots[originalToken] = NativeFullscreenSlotProjection(
            currentToken: token,
            frame: validFrame ? frame ?? .zero : .zero,
            visible: context.canRestoreHiddenWorkspaceWindows
                && !context.excludedTokens.contains(token)
                && hiddenHandles[token] == nil
                && validFrame
        )
    }

    private func layoutFrameChange(
        token: WindowToken,
        frame: CGRect,
        node: NiriWindow?,
        context: NiriLayoutDiffContext,
        isFloating: Bool = false
    ) -> LayoutFrameChange {
        var change = settledFrameChange(
            token: token, frame: frame, node: node, workspace: (context.workspaceId, context.engine),
            horizontalEdge: context.settledContext.flatMap {
                $0.monitor.orientation == .horizontal ? ($0.monitor.frame, $0.state) : nil
            }
        )
        if !isFloating, let monitor = context.settledContext?.monitor, monitor.scale > 1,
           node?.sizingMode == .normal, monitor.frame.contains(frame)
        {
            change.settledColumnAxis = monitor.orientation
        }
        return change
    }

    func settledFrameChange(
        token: WindowToken,
        frame: CGRect,
        node: NiriWindow?,
        workspace: (id: WorkspaceDescriptor.ID, engine: NiriLayoutEngine),
        horizontalEdge: (screen: CGRect, state: ViewportState)?
    ) -> LayoutFrameChange {
        let change = LayoutFrameChange(
            token: token,
            frame: frame,
            forceApply: node?.sizingMode == .fullscreen
        )
        if let horizontalEdge,
           frame.minX < horizontalEdge.screen.minX,
           let node, node.sizingMode == .normal,
           node.id != horizontalEdge.state.selectedNodeId,
           let column = workspace.engine.column(of: node),
           workspace.engine.columnIndex(of: column, in: workspace.id) != horizontalEdge.state.activeColumnIndex,
           let axManager = controller?.axManager,
           let nativeFrame = axManager.lastAppliedFrame(for: token.windowId)
        {
            let screenFrame = horizontalEdge.screen
            let anchor = NiriMonitorPlaneGeometry.clampedFrame(
                frame.offsetBy(dx: screenFrame.minX - frame.maxX, dy: 0),
                screenClampRect: screenFrame,
                orientation: .horizontal
            )
            guard frame.minX == anchor.minX else { return change }
            let tucked = NiriMonitorPlaneGeometry.clampedFrame(
                CGRect(
                    x: screenFrame.minX - nativeFrame.width,
                    y: frame.maxY - nativeFrame.height,
                    width: nativeFrame.width,
                    height: nativeFrame.height
                ),
                screenClampRect: screenFrame,
                orientation: .horizontal
            )
            let deferShrink = nativeFrame.minX == tucked.minX && nativeFrame.width > frame.width
            if axManager.animationFrameComponents(
                for: token.windowId, targetFrame: deferShrink ? nativeFrame : frame
            ) == .position {
                return change.writing(tucked, components: .position)
            }
        }
        return change
    }

    @inline(never)
    private func calculateRelayoutFrames(
        pass: NiriLayoutPass,
        state: ViewportState,
        snapshot: NiriWorkspaceSnapshot,
        isSettled: Bool,
        edgeTuck: NiriEdgeTuck,
        animationTime: TimeInterval? = nil,
        projection: consuming [NiriProjectedColumn]? = nil
    ) -> (frames: [WindowToken: CGRect], hiddenHandles: [WindowToken: HideSide]) {
        let gaps = LayoutGaps(
            horizontal: pass.gap,
            vertical: pass.gap
        )

        let area = WorkingAreaContext(
            workingFrame: pass.insetFrame,
            singleWindowFrame: snapshot.monitor.workingFrame,
            borderSafeFillFrame: snapshot.monitor.borderSafeFillFrame,
            fullscreenLayoutFrame: snapshot.fullscreenLayoutFrame,
            viewFrame: snapshot.monitor.frame,
            scale: snapshot.monitor.scale
        )

        let sample = controller.map {
            $0.workspaceManager.animationDriver.plannedRenderSample(
                in: pass.wsId,
                localState: state,
                storeOffset: $0.workspaceManager.niriViewportState(for: pass.wsId).viewOffset,
                at: animationTime ?? CACurrentMediaTime()
            )
        }
        return pass.engine.calculateCombinedLayoutUsingPools(
            in: pass.wsId,
            monitor: pass.monitor,
            gaps: gaps,
            state: state,
            workingArea: area,
            animationTime: sample?.time ?? animationTime,
            fitSpans: animationTime == nil,
            viewOffsetOverride: sample?.offset,
            isSettled: isSettled,
            edgeTuck: isSettled && !pass.motion.animationsEnabled && snapshot.isActiveWorkspace
                ? .parkFullWidthNeighbors : edgeTuck,
            excludedTokens: snapshot.excludedTokens, edgePictures: snapshot.edgePictures,
            recordsPresentationGeometry: true,
            projection: consume projection
        )
    }

    private func relayoutAnimationDirectives(
        pass: NiriLayoutPass,
        state: ViewportState,
        snapshot: NiriWorkspaceSnapshot,
        viewportNeedsRecalc: Bool,
        arrival: ArrivalContext
    ) -> [AnimationDirective] {
        let activateWindowToken = arrival.activateWindowToken
        let hasNewWindowArrival = arrival.hasNewWindowArrival
        let shouldStartScrollForNewWindow = arrival.shouldStartScrollForNewWindow
        let hasColumnAnimations = pass.engine.hasAnyColumnAnimationsRunning(in: pass.wsId)
        var directives: [AnimationDirective] = []

        if viewportNeedsRecalc,
           !hasNewWindowArrival,
           !snapshot.useScrollAnimationPath || state.hasPendingOffsetAnimation
        {
            directives.append(.startNiriScroll(workspaceId: pass.wsId))
        } else if !snapshot.useScrollAnimationPath, hasColumnAnimations {
            directives.append(.startNiriScroll(workspaceId: pass.wsId))
        } else if state.hasPendingOffsetAnimation {
            directives.append(.startNiriScroll(workspaceId: pass.wsId))
        }

        if let activateWindowToken {
            if shouldStartScrollForNewWindow {
                directives.append(.startNiriScroll(workspaceId: pass.wsId))
            }
            directives.append(.activateWindow(token: activateWindowToken))
        }

        if let removalSeed = snapshot.removalSeed, !removalSeed.oldFrames.isEmpty,
           animateAfterRemoval(from: removalSeed.oldFrames, excluding: snapshot.excludedTokens, pass: pass)
        {
            directives.append(.startNiriScroll(workspaceId: pass.wsId))
        }

        if let oldFrames = stackFramesBeforeExclusion.removeValue(forKey: pass.wsId), !oldFrames.isEmpty,
           animateStacksAfterExclusion(from: oldFrames, excluding: snapshot.excludedTokens, pass: pass)
        {
            directives.append(.startNiriScroll(workspaceId: pass.wsId))
        }

        return directives
    }

    private func animateAfterRemoval(
        from oldFrames: [WindowToken: CGRect],
        excluding excludedTokens: Set<WindowToken>,
        pass: NiriLayoutPass
    ) -> Bool {
        let newFrames = pass.engine.captureWindowFrames(in: pass.wsId, excluding: excludedTokens)
        let movesTriggered = pass.engine.triggerMoveAnimations(
            in: pass.wsId,
            oldFrames: oldFrames,
            newFrames: newFrames,
            motion: pass.motion
        )
        let sizesTriggered = pass.engine.animateFilledSizeChanges(
            in: pass.wsId,
            oldFrames: oldFrames,
            newFrames: newFrames,
            motion: pass.motion,
            orientation: pass.orientation
        )
        let animationsTriggered = movesTriggered || sizesTriggered
        let hasWindowAnimations = pass.engine.hasAnyWindowAnimationsRunning(in: pass.wsId)
        let hasColumnAnimations = pass.engine.hasAnyColumnAnimationsRunning(in: pass.wsId)
        return animationsTriggered || hasWindowAnimations || hasColumnAnimations
    }

    private func animateStacksAfterExclusion(
        from oldFrames: [WindowToken: CGRect],
        excluding excludedTokens: Set<WindowToken>,
        pass: NiriLayoutPass
    ) -> Bool {
        let newFrames = pass.engine.captureWindowFrames(in: pass.wsId, excluding: excludedTokens)
        var moved = false
        for (token, oldFrame) in oldFrames {
            guard let newFrame = newFrames[token] else { continue }
            let shift = pass.orientation == .horizontal
                ? oldFrame.minY - newFrame.minY : oldFrame.minX - newFrame.minX
            guard abs(shift) > 1, let window = pass.engine.findNode(for: token, in: pass.wsId) else { continue }
            window.animateMoveFrom(
                displacement: pass.orientation == .horizontal ? CGPoint(x: 0, y: shift) : CGPoint(x: shift, y: 0),
                clock: pass.engine.animationClock,
                config: pass.motion.scaled(pass.engine.windowMovementAnimationConfig),
                displayRefreshRate: pass.engine.displayRefreshRate(in: pass.wsId),
                animated: pass.motion.animationsEnabled
            )
            moved = true
        }
        let resized = pass.engine.animateFilledSizeChanges(
            in: pass.wsId,
            oldFrames: oldFrames,
            newFrames: newFrames,
            motion: pass.motion,
            orientation: pass.orientation
        )
        return moved || resized
    }

    private func completeAnimationDirectives(
        _ directives: inout [AnimationDirective],
        pass: NiriLayoutPass,
        state: ViewportState
    ) -> Bool {
        let startsAnimation = directives.contains {
            if case .startNiriScroll = $0 { return true }
            return false
        }
        let hasPendingAnimationWork = controller.map {
            hasPendingNiriAnimationWork(
                state: state,
                driver: $0.workspaceManager.animationDriver,
                engine: pass.engine,
                workspaceId: pass.wsId
            )
        } == true
        let hasRegisteredAnimation = hasScrollAnimation(for: pass.wsId)
        if hasPendingAnimationWork, !startsAnimation, !hasRegisteredAnimation {
            directives.append(.startNiriScroll(workspaceId: pass.wsId))
        }
        return hasPendingAnimationWork
    }
}
