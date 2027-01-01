// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension MouseEventHandler {
    func captureNativeResizeStart(
        for token: WindowToken?, at location: CGPoint,
        windowServerFramesAtMouseDown: [WindowToken: CGRect]?
    ) {
        state.nativeResizeStart = nil
        clearNativeResizeStartRejections()
        guard let controller else { return }
        let axManager = controller.axManager
        if state.awaitsNativeTitleBarDragTarget, let windowServerFramesAtMouseDown {
            for (candidate, bounds) in windowServerFramesAtMouseDown where candidate != token {
                if let write = axManager.inFlightFrameWrite(for: candidate),
                   Self.changesSize(write, from: axManager.lastAppliedFrame(for: candidate.windowId)),
                   Self.isNativeResizePress(at: location, in: ScreenCoordinateSpace.toAppKit(rect: bounds))
                {
                    state.nativeResizeStartRejections[candidate] = .sizeWrite
                }
            }
        }
        guard let token,
              let entry = controller.workspaceManager.entry(for: token),
              let axRef = entry.axRef,
              entry.layoutReason == .standard
        else { return }
        let appliedFrame = axManager.lastAppliedFrame(for: token.windowId)
        if let write = axManager.inFlightFrameWrite(for: token) {
            if Self.changesSize(write, from: appliedFrame) {
                state.nativeResizeStartRejections[token] = .sizeWrite
            }
            return
        }
        guard let frame = appliedFrame else { return }
        let observedFrame = if let windowServerFramesAtMouseDown {
            windowServerFramesAtMouseDown[token].map(ScreenCoordinateSpace.toAppKit(rect:))
        } else {
            nativeWindowFrameProvider(axRef)
        }
        guard observedFrame?.approximatelyEqual(to: frame, tolerance: FrameTolerance.frameWrite) == true else {
            state.nativeResizeStartRejections[token] = .frameMismatch
            return
        }
        state.nativeResizeStart = .init(token: token, frame: frame, location: location)
    }

    func clearNativeResizeStartRejections() {
        guard !state.nativeResizeStartRejections.isEmpty else { return }
        state.nativeResizeStartRejections.removeAll(keepingCapacity: true)
    }

    private static func changesSize(_ write: AppAXFrameWriteRequest, from frame: CGRect?) -> Bool {
        guard write.components.contains(.size) else { return false }
        guard let frame else { return true }
        return !axFrameMatches(frame, target: write.frame, components: .size)
    }

    func adoptNativeResizeIfEligible(
        _ drag: inout MouseInputState.NativeTitleBarDrag,
        entry: WindowState,
        observedFrame: CGRect?
    ) -> Bool {
        guard let controller, entry.axRef != nil else { return false }
        if drag.dwindleResizeWorkspaceId != nil
            || controller.workspaceManager.activeLayoutKind(for: entry.workspaceId) == .dwindle
        {
            let wasResizing = drag.dwindleResizeWorkspaceId != nil
            controller.axManager.forceApplyNextFrame(for: entry.windowId)
            updateNativeDwindleResize(&drag, entry: entry, observedFrame: observedFrame, renderOnChange: false)
            guard wasResizing || drag.dwindleResizeWorkspaceId != nil else { return false }
            if let workspaceId = drag.dwindleResizeWorkspaceId {
                controller.layoutRefreshController.renderDwindleInteractiveResize(for: workspaceId)
            }
            finishNativeDwindleResize(&drag)
            requestNativeTitleBarDragCorrection(for: entry)
        } else {
            guard drag.pointerWasDragged,
                  let start = nativeResizeStartFrame(drag, entry: entry),
                  let observedFrame
            else { return false }
            let edges = Self.nativeResizeEdges(from: start, to: observedFrame, allowsCentred: true)
            guard !edges.isEmpty else { return false }
            if edges.contains([.left, .right]) || edges.contains([.top, .bottom]),
               !controller.isOnLandscapeDisplay(entry.workspaceId),
               drag.pressLocation.map({ Self.isNativeResizePress(at: $0, in: start) }) != true
            {
                return false
            }
            let completed = completedNativeResize(
                of: drag, edges: edges, from: start, observed: observedFrame, entry: entry
            )
            guard adoptNiriNativeResize(entry, edges: edges, from: start, to: completed, shownAt: observedFrame)
            else { return false }
        }
        drag.adoptionStartFrame = nil
        drag.pendingWriteStartFrame = nil
        drag.liveStartFrame = nil
        drag.phase = .awaitingCorrection
        drag.receivedFrameChange = false
        return true
    }

    @discardableResult
    func adoptHostedNativeResize(_ entry: WindowState, from start: CGRect, to observed: CGRect) -> Bool {
        guard let controller,
              entry.target.hostedMetadata != nil, entry.mode == .tiling, entry.layoutReason == .standard,
              entry.hiddenState == nil else { return false }
        let edges = Self.nativeResizeEdges(from: start, to: observed, allowsCentred: true)
        guard !edges.isEmpty else { return false }
        if controller.workspaceManager.activeLayoutKind(for: entry.workspaceId) == .niri {
            return adoptNiriNativeResize(entry, edges: edges, from: start, to: observed, shownAt: observed)
        }
        var drag = MouseInputState.NativeTitleBarDrag(token: entry.token)
        drag.adoptionStartFrame = start
        updateNativeDwindleResize(&drag, entry: entry, observedFrame: observed, renderOnChange: false)
        guard drag.dwindleResizeWorkspaceId != nil else { return false }
        let changed = controller.dwindleEngine?.interactiveResize?.didChange == true
        finishNativeDwindleResize(&drag)
        return changed
    }

    private func nativeResizeStartFrame(
        _ drag: MouseInputState.NativeTitleBarDrag,
        entry: WindowState
    ) -> CGRect? {
        guard let controller, entry.layoutReason == .standard else { return nil }
        guard let start = drag.adoptionStartFrame else { return drag.pendingWriteStartFrame }
        if entry.target.hostedMetadata != nil || drag.lateResize { return start }
        guard !controller.axManager.isAwaitingFrameWrite(entry.windowId),
              controller.axManager.lastAppliedFrame(for: entry.windowId)?.approximatelyEqual(
                  to: start,
                  tolerance: FrameTolerance.frameWrite
              ) == true
        else {
            return nil
        }
        return start
    }

    static func nativeResizeEdges(from start: CGRect, to observed: CGRect, allowsCentred: Bool = false) -> ResizeEdge {
        func moved(_ before: CGFloat, _ after: CGFloat) -> Bool {
            abs(after - before) > FrameTolerance.screenMatch
        }
        let left = moved(start.minX, observed.minX)
        let right = moved(start.maxX, observed.maxX)
        let bottom = moved(start.minY, observed.minY)
        let top = moved(start.maxY, observed.maxY)
        guard !(left && right)
            || allowsCentred && isCentredResize(start.minX ... start.maxX, observed.minX ... observed.maxX),
            !(bottom && top)
            || allowsCentred && isCentredResize(start.minY ... start.maxY, observed.minY ... observed.maxY)
        else { return [] }
        var edges: ResizeEdge = []
        if left { edges.insert(.left) }
        if right { edges.insert(.right) }
        if bottom { edges.insert(.bottom) }
        if top { edges.insert(.top) }
        return edges
    }

    private static func nativeResizeLocation(
        _ edges: ResizeEdge,
        from start: CGRect,
        to observed: CGRect
    ) -> CGPoint {
        let dx: CGFloat = if edges.contains(.left) {
            observed.minX - start.minX
        } else if edges.contains(.right) {
            observed.maxX - start.maxX
        } else {
            0
        }
        let dy: CGFloat = if edges.contains(.bottom) {
            observed.minY - start.minY
        } else if edges.contains(.top) {
            observed.maxY - start.maxY
        } else {
            0
        }
        return CGPoint(x: start.minX + dx, y: start.minY + dy)
    }

    private func adoptNiriNativeResize(
        _ entry: WindowState,
        edges: ResizeEdge,
        from start: CGRect,
        to observed: CGRect,
        shownAt shown: CGRect
    ) -> Bool {
        let workspaceId = entry.workspaceId
        guard let controller,
              let engine = controller.niriEngine,
              let monitor = controller.workspaceManager.monitor(for: workspaceId),
              !controller.niriLayoutHandler.hasScrollAnimation(for: workspaceId),
              let window = engine.findNode(for: entry.token, in: workspaceId),
              engine.interactiveResizeTarget(windowId: window.id, in: workspaceId) != nil,
              let context = liveColumnContext(for: workspaceId)
        else {
            return false
        }
        let horizontal = context.orientation == .horizontal
        let primaryEdges = edges.intersection(horizontal ? [.left, .right] : [.top, .bottom])
        let secondary = edges.subtracting(primaryEdges)
        let secondarySpan = adoptedSecondarySpan(
            secondary, of: window, in: workspaceId, frames: (start, observed), orientation: context.orientation
        )
        guard !primaryEdges.isEmpty || secondarySpan != nil else { return false }

        let slide = fusionEdgeResizeSlide(
            around: window, in: workspaceId, resizedFrom: start, to: observed,
            includeStackMates: horizontal || !secondary.isEmpty
        )
        let changeStart = controller.niriLayoutHandler.layoutChangeStart(in: workspaceId)
        var changed = false
        controller.workspaceManager.withNiriViewportState(for: workspaceId) { viewportState in
            if let secondarySpan {
                changed = adoptNiriSecondarySpan(
                    window,
                    span: secondarySpan,
                    frames: (start, observed),
                    context: context
                )
            }
            if !primaryEdges.isEmpty,
               resizeNiriPrimarySpan(
                   window,
                   edges: edges,
                   frames: (start, observed),
                   context: context,
                   state: &viewportState
               )
            {
                changed = true
            }
        }
        guard changed else { return false }
        confirmAdoptedNiriFrame(shown, for: entry, horizontal: horizontal, controller: controller)
        settleAdoptedNiriResize(window, sliding: slide, monitor: monitor, context: context)
        controller.niriLayoutHandler.recordLayoutChange(since: changeStart)
        return true
    }

    private func settleAdoptedNiriResize(
        _ window: NiriWindow,
        sliding slide: FusionEdgeResizeSlide?,
        monitor: Monitor,
        context: NiriInteractionContext
    ) {
        guard let slide else {
            settleNiriResize(window.token, in: context.workspaceId)
            return
        }
        settleFusionEdgeResize(window, sliding: slide, monitor: monitor, context: context)
    }

    private func confirmAdoptedNiriFrame(
        _ observed: CGRect,
        for entry: WindowState,
        horizontal: Bool,
        controller: WMController
    ) {
        guard entry.axRef != nil else { return }
        if horizontal {
            controller.axManager.confirmFrameWrite(for: entry.windowId, frame: observed)
        } else {
            controller.axManager.forceApplyNextFrame(for: entry.windowId)
        }
    }

    private func adoptNiriSecondarySpan(
        _ window: NiriWindow,
        span: CGFloat,
        frames: (start: CGRect, observed: CGRect),
        context: NiriInteractionContext
    ) -> Bool {
        guard let engine = controller?.niriEngine,
              let column = engine.findColumn(containing: window, in: context.workspaceId)
        else {
            return false
        }
        let siblings = engine.projectedWindows(in: column, workspaceId: context.workspaceId)
            .map { (window: $0, height: $0.height, width: $0.windowWidth) }
        let savedHeight = window.savedHeight
        let sizingMode = window.sizingMode
        engine.setWindowSecondarySpan(
            window,
            change: .setFixed(span),
            in: context.workspaceId,
            geometry: context.sizingGeometry
        )
        let horizontal = context.orientation == .horizontal
        let renderedSpan = horizontal ? frames.start.height : frames.start.width
        let applied = horizontal ? window.height : window.windowWidth
        guard case let .fixed(value) = applied else { return true }
        if abs(value - renderedSpan) > FrameTolerance.frameWrite,
           neighboursGiveWay(to: window, from: frames.start, to: frames.observed, context: context)
        {
            return true
        }
        for sibling in siblings {
            sibling.window.height = sibling.height
            sibling.window.windowWidth = sibling.width
        }
        window.savedHeight = savedHeight
        window.sizingMode = sizingMode
        return false
    }

    private func resizeNiriPrimarySpan(
        _ window: NiriWindow,
        edges: ResizeEdge,
        frames: (start: CGRect, observed: CGRect),
        context: NiriInteractionContext,
        state: inout ViewportState
    ) -> Bool {
        let horizontal = context.orientation == .horizontal
        let primaryEdges = edges.intersection(horizontal ? [.left, .right] : [.bottom, .top])
        let primary = centredPrimaryResize(
            primaryEdges, from: frames.start, to: frames.observed, orientation: context.orientation
        )
        guard let engine = controller?.niriEngine,
              let target = engine.interactiveResizeTarget(windowId: window.id, in: context.workspaceId)
        else { return false }
        engine.beginInteractiveResize(
            target: target, edges: primary.edges, startLocation: frames.start.origin,
            orientation: context.orientation, viewOffset: state.viewOffset
        )
        let onScreen = engine.visibleColumnsForShrinkToFit(around: target.column, context: context, state: state)
        guard engine.interactiveResizeUpdate(
            currentLocation: Self.nativeResizeLocation(primary.edges, from: frames.start, to: primary.observed),
            monitorFrame: context.workingFrame,
            gaps: LayoutGaps(horizontal: context.gaps, vertical: context.gaps),
            viewportState: { $0(&state) }
        ) else {
            engine.clearInteractiveResize()
            return false
        }
        engine.clearInteractiveResize()
        keepCentredResizeInPlace(window, primary, context: context, state: &state)
        if !onScreen.isEmpty {
            engine.shrinkVisibleColumnsToFit(around: target.column, onScreen: onScreen, context: context, state: &state)
        }
        return true
    }

    func updateNativeDwindleResize(
        _ drag: inout MouseInputState.NativeTitleBarDrag,
        entry: WindowState,
        observedFrame: CGRect?,
        renderOnChange: Bool = true
    ) {
        let workspaceId = entry.workspaceId
        guard let controller,
              let engine = controller.dwindleEngine,
              controller.workspaceManager.activeLayoutKind(for: workspaceId) == .dwindle,
              drag.dwindleResizeWorkspaceId == nil || drag.dwindleResizeWorkspaceId == workspaceId,
              let monitor = controller.workspaceManager.monitor(for: workspaceId),
              let start = nativeResizeStartFrame(drag, entry: entry)
        else {
            finishNativeDwindleResize(&drag)
            return
        }
        guard let observedFrame else { return }
        let allowsCentered = allowsCenteredNativeDwindleResize(entry, from: start)
        let edges = Self.nativeResizeEdges(from: start, to: observedFrame, allowsCentred: allowsCentered)
        guard !edges.isEmpty || observedFrame.approximatelyEqual(to: start, tolerance: FrameTolerance.screenMatch)
        else { return }
        if drag.dwindleResizeWorkspaceId == nil {
            guard !edges.isEmpty else { return }
            guard engine.interactiveResizeBegin(
                token: entry.token,
                edges: edges,
                startLocation: start.origin,
                in: workspaceId,
                innerGap: controller.resolvedDwindleSettings(for: monitor).innerGap,
                edgePolicy: .exact,
                allowsCentered: allowsCentered
            ) else { return }
            controller.dwindleLayoutHandler.refreshEngineConstraints(workspaceId: workspaceId, monitor: monitor)
            drag.dwindleResizeWorkspaceId = workspaceId
            controller.layoutRefreshController.stopDwindleAnimation(for: monitor.displayId)
            engine.cancelAnimations(in: workspaceId)
        }
        guard let resize = engine.interactiveResize,
              resize.token == entry.token, resize.workspaceId == workspaceId
        else {
            finishNativeDwindleResize(&drag)
            return
        }
        let combinedEdges = resize.edges.union(edges)
        if entry.axRef != nil { state.nativeTitleBarDrag = drag }
        if engine.interactiveResizeUpdate(
            currentLocation: Self.nativeResizeLocation(combinedEdges, from: start, to: observedFrame),
            edges: edges
        ), renderOnChange {
            controller.layoutRefreshController.renderDwindleInteractiveResize(for: workspaceId)
        }
    }

    private func allowsCenteredNativeDwindleResize(_ entry: borrowing WindowState, from start: CGRect) -> Bool {
        if entry.target.hostedMetadata != nil { return true }
        guard Self.modifierFlagsMatch(state.leftPressModifiers, required: .maskAlternate),
              let press = state.leftPressLocation else { return false }
        return Self.isNativeResizePress(at: press, in: start)
    }

    func finishNativeDwindleResize(_ drag: inout MouseInputState.NativeTitleBarDrag) {
        guard let workspaceId = drag.dwindleResizeWorkspaceId else { return }
        drag.dwindleResizeWorkspaceId = nil
        drag.adoptionStartFrame = nil
        guard let resize = controller?.dwindleEngine?.interactiveResize,
              resize.token == drag.token, resize.workspaceId == workspaceId
        else { return }
        finishDwindleResize()
    }

    func nativeResizeTarget(
        of drag: MouseInputState.NativeTitleBarDrag,
        from start: CGRect,
        observed: CGRect,
        entry: WindowState
    ) -> CGSize? {
        guard let controller,
              let press = drag.pressLocation,
              let release = drag.releaseLocation,
              entry.axRef != nil
        else { return nil }
        let edges = Self.nativeResizeEdges(from: start, to: observed, allowsCentred: true)
        guard !edges.isEmpty else { return nil }
        let dx = release.x - press.x
        let dy = release.y - press.y
        func span(_ length: CGFloat, low: Bool, high: Bool, delta: CGFloat, pressedHigh: Bool) -> CGFloat {
            switch (low, high) {
            case (true, true): length + 2 * (pressedHigh ? delta : -delta)
            case (false, true): length + delta
            case (true, false): length - delta
            case (false, false): length
            }
        }
        let reported = controller.workspaceManager.cachedConstraints(for: entry.token, maxAge: .greatestFiniteMagnitude)
            ?? .unconstrained
        let constraints = reported.isFixed ? WindowSizeConstraints.unconstrained : reported
        let learned = controller.workspaceManager.observedSizeEvidence(for: entry.token)?.minSize ?? .zero
        func clamped(_ value: CGFloat, min minimum: CGFloat, max maximum: CGFloat) -> CGFloat {
            let floor = max(value, minimum)
            return maximum > 0 ? min(floor, maximum) : floor
        }
        return CGSize(
            width: clamped(
                span(
                    start.width,
                    low: edges.contains(.left),
                    high: edges.contains(.right),
                    delta: dx,
                    pressedHigh: press.x >= start.midX
                ),
                min: max(constraints.minSize.width, learned.width),
                max: constraints.maxSize.width
            ),
            height: clamped(
                span(
                    start.height,
                    low: edges.contains(.bottom),
                    high: edges.contains(.top),
                    delta: dy,
                    pressedHigh: press.y >= start.midY
                ),
                min: max(constraints.minSize.height, learned.height),
                max: constraints.maxSize.height
            )
        )
    }
}
