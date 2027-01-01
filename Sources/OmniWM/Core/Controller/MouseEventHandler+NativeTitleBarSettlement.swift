// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension MouseInputState.NativeTitleBarDrag {
    fileprivate var resizeReferenceFrame: CGRect? {
        adoptionStartFrame ?? pendingWriteStartFrame ?? liveStartFrame
    }
}

extension MouseEventHandler {
    func handleNativeTitleBarDragFrameChanged(for entry: WindowState) -> Bool {
        guard entry.hiddenState == nil else {
            discardNativeTitleBarDrag(for: entry.token)
            return false
        }
        if state.nativeTitleBarDrag == nil,
           state.awaitsNativeTitleBarDragTarget,
           state.nativeTitleBarDragFallbackReleased
           || pressedMouseButtonsProvider() & MouseButton.left.pressedMask != 0,
           state.nativeTitleBarDragFallbackToken == entry.token,
           entry.mode == .tiling,
           let controller
        {
            return adoptNativeTitleBarFallback(entry, controller: controller)
        }
        if state.nativeTitleBarDrag?.token != entry.token,
           handleRetainedNativeResizeCorrection(for: entry)
        {
            return true
        }
        guard var drag = state.nativeTitleBarDrag,
              drag.token == entry.token
        else {
            traceLiveDragDecline(
                "no-title-bar-drag token=\(TraceFormat.token(entry.token)) drag=\(TraceFormat.token(state.nativeTitleBarDrag?.token)) "
                    + "awaitsTarget=\(state.awaitsNativeTitleBarDragTarget) moveTap=\(state.moveTap != nil) "
                    + "released=\(state.nativeTitleBarDragFallbackReleased) pressed=\(pressedMouseButtonsProvider()) "
                    + "fallback=\(TraceFormat.token(state.nativeTitleBarDragFallbackToken)) mode=\(entry.mode)"
            )
            return false
        }
        return advanceNativeTitleBarDrag(&drag, on: entry)
    }

    private func advanceNativeTitleBarDrag(
        _ drag: inout MouseInputState.NativeTitleBarDrag,
        on entry: WindowState
    ) -> Bool {
        switch drag.phase {
        case .armed:
            traceLiveDragDecline("armed token=\(TraceFormat.token(entry.token))")
            return false
        case .dragging:
            drag.receivedFrameChange = true
            if drag.canStartLiveDwindleDrag,
               handleLiveDwindleDragFrameChange(&drag, entry: entry)
            {
                return true
            }
            if handleLiveColumnDragFrameChange(&drag, entry: entry) {
                return true
            }
            return updateNativeTitleBarDraggingFrame(entry, drag: &drag)
        case .awaitingFrameChange:
            return settleAwaitedNativeTitleBarFrame(entry, drag: drag)
        case .awaitingFrameWrite:
            drag.receivedFrameChange = true
            if controller?.axManager.pendingFrameWrite(for: entry.windowId) == nil {
                drag.phase = .awaitingCorrection
                state.nativeTitleBarDrag = drag
                requestNativeTitleBarDragCorrection(for: entry)
            } else {
                state.nativeTitleBarDrag = drag
            }
            return true
        case .awaitingCorrection:
            drag.receivedFrameChange = true
            state.nativeTitleBarDrag = drag
            return true
        }
    }

    private func updateNativeTitleBarDraggingFrame(
        _ entry: WindowState, drag: inout MouseInputState.NativeTitleBarDrag
    ) -> Bool {
        drag.receivedFrameChange = true
        if drag.dwindleResizeWorkspaceId != nil
            || controller?.isNiriStrip(entry.workspaceId) == false
        {
            updateNativeDwindleResize(
                &drag,
                entry: entry,
                observedFrame: entry.axRef.flatMap(nativeWindowFrameProvider)
            )
        }
        state.nativeTitleBarDrag = drag
        return true
    }

    private func adoptNativeTitleBarFallback(_ entry: WindowState, controller: WMController) -> Bool {
        guard !controller.niriLayoutHandler.hasScrollAnimation(for: entry.workspaceId) else {
            return false
        }
        guard let observedFrame = terminalNativeWindowFrame(for: entry),
              !nativeWindowFrameMatchesManagedTarget(observedFrame, entry: entry)
        else { return false }
        let released = state.nativeTitleBarDragFallbackReleased
        let hasResizeStart = state.nativeResizeStart?.token == entry.token
            && state.nativeResizeStart?.wasDragged == true
        let onNiriStrip = controller.isNiriStrip(entry.workspaceId)
        let keepsBaseline = hasResizeStart || onNiriStrip
        if !released || state.moveTap != nil,
           state.nativeResizeStart?.token == entry.token,
           state.nativeResizeStart?.wasDragged == false || state.moveTap != nil
        {
            state.nativeResizeStart?.hasDeferredFrameChange = true
            return true
        }
        guard state.moveTap == nil else { return false }
        state.awaitsNativeTitleBarDragTarget = false
        state.nativeTitleBarDragFallbackToken = nil
        state.nativeTitleBarDragFallbackReleased = false
        let drag = MouseInputState.NativeTitleBarDrag(token: entry.token)
        if released {
            if settleNativeCrossDisplayMoveIfNeeded(entry, observedFrame: observedFrame) { return true }
            if let pendingFrame = controller.axManager.pendingFrameWrite(for: entry.windowId),
               !keepsBaseline || controller.axManager.hasInFlightFrameWrite(for: entry.token)
            {
                awaitNativeTitleBarDragFrameWrite(
                    pendingFrame,
                    entry: entry,
                    drag: drag
                )
                return true
            }
        }
        state.nativeTitleBarDrag = drag
        beginNativeTitleBarDragIfNeeded(button: .left)
        if !keepsBaseline {
            state.nativeTitleBarDrag?.adoptionStartFrame = nil
        }
        if released {
            finishNativeTitleBarDragIfNeeded(button: .left)
        } else {
            _ = handleNativeTitleBarDragFrameChanged(for: entry)
        }
        return true
    }

    func settleNativeFullscreenIfNeeded(
        _ drag: borrowing MouseInputState.NativeTitleBarDrag,
        entry: WindowState,
        observedFrame: CGRect?,
        controller: WMController
    ) -> Bool {
        guard drag.pointerWasDragged,
              let observedFrame, let press = drag.pressLocation,
              let start = drag.resizeReferenceFrame,
              start.contains(press), !Self.isNativeResizePress(at: press, in: start),
              controller.workspaceManager.matchesDisplayFrame(observedFrame),
              controller.isNiriStrip(entry.workspaceId)
        else { return false }
        state.nativeTitleBarDrag = nil
        return true
    }

    private func settleAwaitedNativeTitleBarFrame(
        _ entry: WindowState, drag: MouseInputState.NativeTitleBarDrag
    ) -> Bool {
        var drag = drag
        guard let controller,
              !controller.niriLayoutHandler.hasScrollAnimation(for: entry.workspaceId) else { return false }
        let observedFrame = terminalNativeWindowFrame(for: entry)
        let settledDisplay = settleNativeCrossDisplayMoveIfNeeded(entry, observedFrame: observedFrame)
        if !settledDisplay, let observedFrame,
           nativeWindowFrameMatchesManagedTarget(observedFrame, entry: entry)
        {
            drag.receivedFrameChange = false
            drag.issuedUnreadableCorrection = false
            state.nativeTitleBarDrag = drag
            return true
        }
        if drag.pointerWasDragged, state.scriptGeometryPress != nil {
            observeReleasedTiledScriptGeometry(entry.token, frame: observedFrame, controller: controller)
        }
        if settledDisplay { return true }
        if settleNativeFullscreenIfNeeded(drag, entry: entry, observedFrame: observedFrame, controller: controller) {
            return true
        }
        if adoptLateNativeResizeIfNeeded(drag, entry: entry, observedFrame: observedFrame) {
            return true
        }
        if let pendingFrame = controller.axManager.pendingFrameWrite(for: entry.windowId) {
            awaitNativeTitleBarDragFrameWrite(
                pendingFrame,
                entry: entry,
                drag: drag
            )
            return true
        }
        if observedFrame == nil, drag.issuedUnreadableCorrection {
            drag.receivedFrameChange = true
            state.nativeTitleBarDrag = drag
            controller.axManager.invalidateAppliedFrame(for: entry.windowId)
            return true
        }
        if adoptNativeResizeIfEligible(&drag, entry: entry, observedFrame: observedFrame) {
            state.nativeTitleBarDrag = drag
            return true
        }
        drag.issuedUnreadableCorrection = observedFrame == nil
        drag.phase = .awaitingCorrection
        drag.receivedFrameChange = false
        state.nativeTitleBarDrag = drag
        requestNativeTitleBarDragCorrection(for: entry)
        return true
    }

    private func adoptLateNativeResizeIfNeeded(
        _ drag: MouseInputState.NativeTitleBarDrag,
        entry: WindowState,
        observedFrame: CGRect?
    ) -> Bool {
        guard let controller,
              controller.isNiriStrip(entry.workspaceId),
              let observedFrame,
              let start = drag.resizeReferenceFrame,
              abs(observedFrame.width - start.width) > FrameTolerance.screenMatch
              || abs(observedFrame.height - start.height) > FrameTolerance.screenMatch,
              drag.pressLocation != nil, drag.releaseLocation != nil, entry.axRef != nil,
              !hasOrderedSize(of: observedFrame, for: entry.token, controller: controller)
        else { return false }
        let edges = Self.nativeResizeEdges(from: start, to: observedFrame, allowsCentred: true)
        guard !edges.isEmpty else { return false }
        var late = drag
        late.lateResize = true
        late.adoptionStartFrame = start
        guard adoptNativeResizeIfEligible(&late, entry: entry, observedFrame: observedFrame) else { return false }
        state.nativeTitleBarDrag = late
        MouseTrace.record(
            "title-bar drag adopted late token=\(TraceFormat.token(drag.token)) observed=\(TraceFormat.rect(observedFrame))"
        )
        return true
    }

    private func hasOrderedSize(of observed: CGRect, for token: WindowToken, controller: WMController) -> Bool {
        let writes = controller.axManager
        let ordered = [
            writes.awaitedFrameWrite(for: token.windowId), writes.inFlightFrameWrite(for: token)?.frame,
            writes.lastAppliedFrame(for: token.windowId)
        ]
        return ordered.contains { $0.map { axFrameMatches(observed, target: $0, components: .size) } == true }
    }

    private func awaitNativeTitleBarDragFrameWrite(
        _ pendingFrame: CGRect,
        entry: WindowState,
        drag: MouseInputState.NativeTitleBarDrag
    ) {
        guard let controller, let axRef = entry.axRef else { return }
        var drag = drag
        drag.phase = .awaitingFrameWrite
        drag.receivedFrameChange = true
        state.nativeTitleBarDrag = drag
        controller.axManager.applyFramesParallel(
            [AXFrameApplicationTarget(pid: entry.pid, window: axRef, frame: pendingFrame)],
            terminalObserver: { [weak self] result in
                self?.handleNativeTitleBarDragPendingFrameSettled(result)
            }
        )
    }

    func nativeWindowFrameMatchesManagedTarget(
        _ observedFrame: CGRect,
        entry: WindowState
    ) -> Bool {
        if let pendingFrame = controller?.axManager.pendingFrameWrite(for: entry.windowId),
           pendingFrame.approximatelyEqual(
               to: observedFrame,
               tolerance: FrameTolerance.frameWrite
           )
        {
            return true
        }
        return controller?.axManager.lastAppliedFrame(for: entry.windowId)?.approximatelyEqual(
            to: observedFrame,
            tolerance: FrameTolerance.frameWrite
        ) == true
    }

    func fastNativeWindowFrame(for entry: WindowState) -> CGRect? {
        guard let axRef = entry.axRef else { return hostedWindowFrameProvider(entry.token) }
        return nativeWindowFrameProvider(axRef)
    }

    func terminalNativeWindowFrame(for entry: WindowState) -> CGRect? {
        fastNativeWindowFrame(for: entry) ?? entry.axRef.flatMap(nativeWindowFrameFallbackProvider)
    }

    func handleNativeTitleBarDragFrameApplySucceeded(_ result: AXFrameApplyResult) {
        settleRetainedNativeResizeCorrectionAfterWrite(result)
        guard let controller, var drag = state.nativeTitleBarDrag,
              drag.phase == .awaitingCorrection || drag.phase == .awaitingFrameWrite,
              drag.token == WindowToken(pid: result.pid, windowId: result.windowId)
        else { return }
        guard let entry = controller.workspaceManager.entry(for: drag.token),
              entry.mode == .tiling
        else {
            discardNativeTitleBarDragState()
            return
        }
        guard let axRef = entry.axRef, sameAXWindowIdentity(result.expectedWindow, axRef) else { return }
        guard let confirmedFrame = result.confirmedFrame else {
            discardNativeTitleBarDragState()
            return
        }
        drag.phase = .awaitingCorrection
        drag.pendingExcludedCorrection = false
        var retainUnreadableFrameChange = false
        if drag.receivedFrameChange {
            let observedFrame = terminalNativeWindowFrame(for: entry)
            if let observedFrame,
               !observedFrame.approximatelyEqual(to: confirmedFrame, tolerance: FrameTolerance.frameWrite)
            {
                drag.issuedUnreadableCorrection = false
                drag.receivedFrameChange = false
                state.nativeTitleBarDrag = drag
                requestNativeTitleBarDragCorrection(for: entry)
                return
            }
            if observedFrame == nil {
                controller.axManager.invalidateAppliedFrame(for: entry.windowId)
                if !drag.issuedUnreadableCorrection {
                    drag.issuedUnreadableCorrection = true
                    drag.receivedFrameChange = false
                    state.nativeTitleBarDrag = drag
                    requestNativeTitleBarDragCorrection(for: entry)
                    return
                }
                retainUnreadableFrameChange = true
            } else {
                drag.issuedUnreadableCorrection = false
            }
        }
        drag.phase = .awaitingFrameChange
        drag.receivedFrameChange = retainUnreadableFrameChange
        drag.adoptionStartFrame = nil
        drag.pendingWriteStartFrame = nil
        drag.liveStartFrame = nil
        state.nativeTitleBarDrag = drag
    }

    private func settleRetainedNativeResizeCorrectionAfterWrite(_ result: AXFrameApplyResult) {
        guard var correction = state.nativeResizeCorrectionsByWindowId[result.windowId],
              correction.token == WindowToken(pid: result.pid, windowId: result.windowId),
              let controller, controller.hasStartedServices,
              let entry = controller.workspaceManager.entry(for: correction.token),
              entry.mode == .tiling, entry.hiddenState == nil,
              let reference = entry.axRef, sameAXWindowIdentity(result.expectedWindow, reference)
        else { return }
        if result.confirmedFrame != nil {
            correction.issuedTerminalFailureCorrection = false
        } else {
            guard !correction.issuedTerminalFailureCorrection else { return }
            correction.issuedTerminalFailureCorrection = true
            correction.issuedUnreadableCorrection = false
            correction.needsFrameWriteRecheck = true
            controller.axManager.invalidateAppliedFrame(for: entry.windowId)
        }
        state.nativeResizeCorrectionsByWindowId[entry.windowId] = correction
        recheckRetainedNativeResizeCorrection(for: correction.token)
    }

    func recheckRetainedNativeResizeCorrection(for token: WindowToken) {
        guard let correction = state.nativeResizeCorrectionsByWindowId[token.windowId],
              correction.token == token, correction.needsFrameWriteRecheck,
              state.nativeTitleBarDrag?.token != correction.token,
              state.nativeTitleBarDragFallbackToken != correction.token,
              let entry = controller?.workspaceManager.entry(for: correction.token)
        else { return }
        _ = handleRetainedNativeResizeCorrection(for: entry)
    }

    func handleNativeTitleBarDragPendingFrameSettled(_ result: AXFrameApplyResult) {
        guard let drag = state.nativeTitleBarDrag,
              drag.phase == .awaitingFrameWrite,
              drag.token == WindowToken(pid: result.pid, windowId: result.windowId)
        else { return }
        guard let controller,
              let entry = controller.workspaceManager.entry(for: drag.token),
              entry.mode == .tiling
        else {
            discardNativeTitleBarDragState()
            return
        }
        guard let axRef = entry.axRef, sameAXWindowIdentity(result.expectedWindow, axRef) else { return }
        if result.confirmedFrame != nil {
            handleNativeTitleBarDragFrameApplySucceeded(result)
            return
        }
        handleNativeTitleBarDragFrameApplyTerminated(result, allowsAwaitingFrameWrite: true)
    }

    func handleNativeTitleBarDragFrameApplyTerminated(_ result: AXFrameApplyResult) {
        settleRetainedNativeResizeCorrectionAfterWrite(result)
        handleNativeTitleBarDragFrameApplyTerminated(result, allowsAwaitingFrameWrite: false)
    }

    private func handleNativeTitleBarDragFrameApplyTerminated(
        _ result: AXFrameApplyResult,
        allowsAwaitingFrameWrite: Bool
    ) {
        guard var drag = state.nativeTitleBarDrag,
              drag.token == WindowToken(pid: result.pid, windowId: result.windowId),
              drag.phase == .awaitingCorrection
              || (allowsAwaitingFrameWrite && drag.phase == .awaitingFrameWrite),
              let controller
        else { return }
        guard let entry = controller.workspaceManager.entry(for: drag.token),
              entry.mode == .tiling
        else {
            discardNativeTitleBarDragState()
            return
        }
        guard let axRef = entry.axRef, sameAXWindowIdentity(result.expectedWindow, axRef) else { return }
        guard drag.terminalFailureRetryRequestId != result.requestId else { return }
        controller.axManager.invalidateAppliedFrame(for: entry.windowId)
        guard drag.terminalFailureRetryRequestId == nil else {
            discardNativeTitleBarDragState()
            return
        }
        drag.terminalFailureRetryRequestId = result.requestId
        drag.phase = .awaitingCorrection
        state.nativeTitleBarDrag = drag
        requestNativeTitleBarDragCorrection(for: entry)
    }
}
