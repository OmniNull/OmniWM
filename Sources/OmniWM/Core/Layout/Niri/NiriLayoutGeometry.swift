// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct NiriLayoutGeometry {
    private enum Area {
        case working(WorkingAreaContext)
        case monitor(workingFrame: CGRect, viewFrame: CGRect?, scale: CGFloat)
    }

    private let area: Area
    let gaps: LayoutGaps
    let orientation: Monitor.Orientation

    init(workingArea: WorkingAreaContext, gaps: LayoutGaps, orientation: Monitor.Orientation) {
        area = .working(workingArea)
        self.gaps = gaps
        self.orientation = orientation
    }

    init(
        monitorFrame: CGRect,
        screenFrame: CGRect?,
        scale: CGFloat,
        gaps: LayoutGaps,
        orientation: Monitor.Orientation
    ) {
        area = .monitor(workingFrame: monitorFrame, viewFrame: screenFrame, scale: scale)
        self.gaps = gaps
        self.orientation = orientation
    }

    func resolveWorkingArea() -> WorkingAreaContext {
        switch area {
        case let .working(workingArea):
            workingArea
        case let .monitor(workingFrame, viewFrame, scale):
            WorkingAreaContext(
                workingFrame: workingFrame,
                viewFrame: viewFrame ?? workingFrame,
                scale: scale
            )
        }
    }

    func axisGaps() -> (primary: CGFloat, secondary: CGFloat) {
        switch orientation {
        case .horizontal: (gaps.horizontal, gaps.vertical)
        case .vertical: (gaps.vertical, gaps.horizontal)
        }
    }
}

struct NiriPreparedLayoutColumn {
    let span: CGFloat
    let renderOffset: CGPoint
    let position: CGFloat
}

struct NiriColumnVisibility {
    let canonicalRect: CGRect
    let visibleRect: CGRect
    let state: ContainerVisibilityState
    let isEdgeHidden: Bool
}

struct NiriLayoutViewport {
    static let minimumNativeBottomVisibility: CGFloat = 32

    private let area: WorkingAreaContext
    private let orientation: Monitor.Orientation
    private let workspaceOffset: CGFloat
    private let settledViewPosition: CGFloat?
    private let revealMargin: CGFloat

    init(
        area: WorkingAreaContext,
        orientation: Monitor.Orientation,
        workspaceOffset: CGFloat,
        settledViewPosition: CGFloat? = nil,
        revealMargin: CGFloat
    ) {
        self.area = area
        self.orientation = orientation
        self.workspaceOffset = workspaceOffset
        self.settledViewPosition = settledViewPosition
        self.revealMargin = revealMargin
    }

    func columnVisibility(
        for column: NiriPreparedLayoutColumn,
        at selection: (index: Int, isActive: Bool),
        viewPosition viewPos: CGFloat,
        hiddenPlacementMonitor: HiddenPlacementMonitorContext?,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext],
        edgePictures: NiriColumnPictureState = .none
    ) -> NiriColumnVisibility {
        let canonicalContainerRect = area.canonicalContainerRect(
            position: column.position, span: column.span, orientation: orientation
        )
        let visibilityRect = area.visibleRenderedContainerRect(
            canonicalRect: canonicalContainerRect,
            viewPosition: viewPos,
            workspaceOffset: workspaceOffset,
            renderOffset: column.renderOffset,
            orientation: orientation
        )
        let bottom = bottomMotionVisibility(
            column: column, isActive: selection.isActive, rect: visibilityRect,
            monitor: hiddenPlacementMonitor, pictures: edgePictures
        )
        let sampled = bottom?.state ?? sampledContainerVisibilityState(
            rects: (visibilityRect, canonicalContainerRect), renderOffset: column.renderOffset,
            fallback: selection.index == 0 ? .minimum : .maximum,
            hiddenPlacementMonitor: hiddenPlacementMonitor, hiddenPlacementMonitors: hiddenPlacementMonitors
        )
        var (visibilityState, isEdgeHidden) = bottom?.isPicture == true ? (sampled, true) : resolveLiveEdgeVisibility(
            (sampled, visibilityRect), column: (column, selection.isActive),
            monitor: hiddenPlacementMonitor, monitors: hiddenPlacementMonitors, pictures: edgePictures
        )
        if orientation == .horizontal, edgePictures.isAvailable,
           let source = hiddenPlacementMonitor,
           let edge = NiriMonitorPlaneGeometry.sharedHorizontalOverflowEdge(
               visibilityRect, source: source, monitors: hiddenPlacementMonitors
           )
        {
            visibilityState = .hidden(edge)
            isEdgeHidden = true
        }
        return NiriColumnVisibility(
            canonicalRect: canonicalContainerRect, visibleRect: visibilityRect,
            state: visibilityState, isEdgeHidden: isEdgeHidden
        )
    }

    private func resolveLiveEdgeVisibility(
        _ sample: (state: ContainerVisibilityState, rect: CGRect),
        column: (value: NiriPreparedLayoutColumn, isActive: Bool),
        monitor: HiddenPlacementMonitorContext?,
        monitors: [HiddenPlacementMonitorContext],
        pictures: NiriColumnPictureState
    ) -> (ContainerVisibilityState, Bool) {
        let rect = sample.rect
        switch sample.state {
        case .visible:
            if let edge = verticalHiddenEdge(
                column: column.value, isActive: column.isActive, rect: rect,
                monitor: monitor, monitors: monitors, pictures: pictures
            ) {
                return (.hidden(edge), edge == .maximum)
            }
            if let edge = nativeOverflowEdge(rect, monitor: monitor, monitors: monitors) {
                return (
                    .hidden(edge),
                    canPicturePortraitSafetyPark(edge, rect: rect, monitor: monitor, pictures: pictures)
                )
            }
            return (.visible, false)
        case let .hidden(edge):
            let canPicture = canPicturePortraitSafetyPark(edge, rect: rect, monitor: monitor, pictures: pictures)
            return (sample.state, canPicture && nativeOverflowEdge(rect, monitor: monitor, monitors: monitors) == edge)
        }
    }

    private func nativeOverflowEdge(
        _ rect: CGRect, monitor: HiddenPlacementMonitorContext?, monitors: [HiddenPlacementMonitorContext]
    ) -> AxisHideEdge? {
        let clamped = NiriMonitorPlaneGeometry.clampedFrame(
            rect, screenClampRect: area.viewFrame, orientation: orientation
        )
        return NiriMonitorPlaneGeometry.overflowEdgeIntersectingNeighboringMonitor(
            clamped, viewportFrame: area.workingFrame, orientation: orientation,
            hiddenPlacementMonitor: monitor, hiddenPlacementMonitors: monitors
        )
    }

    private func canPicturePortraitSafetyPark(
        _ edge: AxisHideEdge, rect: CGRect, monitor: HiddenPlacementMonitorContext?, pictures: NiriColumnPictureState
    ) -> Bool {
        guard orientation == .vertical, pictures.isAvailable, edge == .maximum || !pictures.isSettled,
              let monitor else { return false }
        let visible = rect.intersection(monitor.visibleFrame)
        return !visible.isEmpty
    }

    private func verticalHiddenEdge(
        column: NiriPreparedLayoutColumn,
        isActive: Bool,
        rect: CGRect,
        monitor: HiddenPlacementMonitorContext?,
        monitors: [HiddenPlacementMonitorContext],
        pictures: NiriColumnPictureState = .none
    ) -> AxisHideEdge? {
        guard orientation == .vertical,
              !(isActive && column.span > area.workingFrame.height),
              let monitor else { return nil }
        if isActive, pictures.holdsActive, pictures.isReady || rect.minY >= monitor.frame.maxY {
            return .maximum
        }
        let hasAnotherMonitor = monitors.contains { $0.id != monitor.id }
        if !isActive, pictures.isAvailable || hasAnotherMonitor, rect.maxY > monitor.frame.maxY {
            return .maximum
        }
        guard !pictures.isAvailable || pictures.isSettled else { return nil }
        return (pictures.isAvailable || hasAnotherMonitor) && rect.maxY <= area.workingFrame.minY ? .minimum : nil
    }

    private func bottomMotionVisibility(
        column: NiriPreparedLayoutColumn,
        isActive: Bool,
        rect: CGRect,
        monitor: HiddenPlacementMonitorContext?,
        pictures: NiriColumnPictureState
    ) -> (state: ContainerVisibilityState, isPicture: Bool)? {
        guard orientation == .vertical, pictures.isAvailable, !pictures.isSettled,
              !(isActive && column.span > area.workingFrame.height), let monitor else { return nil }
        let floor = monitor.visibleFrame.minY + Self.minimumNativeBottomVisibility
        if pictures.isReady, !isActive || pictures.holdsActiveBelow, rect.maxY < floor {
            return (.hidden(.minimum), true)
        }
        if rect.maxY >= floor, rect.maxY <= area.workingFrame.minY {
            return (.visible, false)
        }
        return nil
    }

    private func sampledContainerVisibilityState(
        rects: (visible: CGRect, canonical: CGRect), renderOffset: CGPoint,
        fallback: AxisHideEdge,
        hiddenPlacementMonitor: HiddenPlacementMonitorContext?,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext]
    ) -> ContainerVisibilityState {
        func visibility(_ rect: CGRect) -> ContainerVisibilityState {
            containerVisibilityState(
                for: rect, fallback: fallback, hiddenPlacementMonitor: hiddenPlacementMonitor,
                hiddenPlacementMonitors: hiddenPlacementMonitors
            )
        }
        let current = visibility(rects.visible)
        guard case .hidden = current, let settledViewPosition else { return current }
        return visibility(area.visibleRenderedContainerRect(
            canonicalRect: rects.canonical, viewPosition: settledViewPosition,
            workspaceOffset: workspaceOffset, renderOffset: renderOffset, orientation: orientation
        ))
    }

    private func containerVisibilityState(
        for renderedRect: CGRect,
        fallback: AxisHideEdge,
        hiddenPlacementMonitor: HiddenPlacementMonitorContext?,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext]
    ) -> ContainerVisibilityState {
        let defaultHideEdge = area.hiddenEdge(
            for: renderedRect,
            fallback: fallback,
            orientation: orientation
        )
        let revealViewport = switch orientation {
        case .horizontal: area.workingFrame.insetBy(dx: -revealMargin, dy: 0)
        case .vertical: area.workingFrame.insetBy(dx: 0, dy: -revealMargin)
        }
        guard containerIntersectsViewport(
            renderedRect,
            viewportFrame: revealViewport
        ) else {
            return .hidden(defaultHideEdge)
        }
        if let overflowEdge = NiriMonitorPlaneGeometry.overflowEdgeIntersectingNeighboringMonitor(
            renderedRect,
            viewportFrame: area.workingFrame,
            orientation: orientation,
            hiddenPlacementMonitor: hiddenPlacementMonitor,
            hiddenPlacementMonitors: hiddenPlacementMonitors
        ) {
            return .hidden(overflowEdge)
        }
        return .visible
    }

    private func containerIntersectsViewport(
        _ containerRect: CGRect,
        viewportFrame: CGRect
    ) -> Bool {
        switch orientation {
        case .horizontal:
            containerRect.maxX > viewportFrame.minX && containerRect.minX < viewportFrame.maxX
        case .vertical:
            containerRect.maxY > viewportFrame.minY && containerRect.minY < viewportFrame.maxY
        }
    }
}

struct NiriLayoutFrames {
    let scale: CGFloat
    let viewFrame: CGRect
    let orientation: Monitor.Orientation
    let canonicalMaximizedRect: CGRect
    let renderedMaximizedRect: CGRect
    let canonicalFullscreenRect: CGRect
    let renderedFullscreenRect: CGRect

    init(area: WorkingAreaContext, workspaceOffset: CGFloat, orientation: Monitor.Orientation) {
        scale = area.scale
        canonicalMaximizedRect = area.borderSafeFillFrame.roundedToPhysicalPixels(scale: area.scale)
        renderedMaximizedRect = canonicalMaximizedRect
            .offsetBy(dx: workspaceOffset, dy: 0)
            .roundedToPhysicalPixels(scale: area.scale)
        canonicalFullscreenRect = area.fullscreenLayoutFrame.roundedToPhysicalPixels(scale: area.scale)
        renderedFullscreenRect = canonicalFullscreenRect
            .offsetBy(dx: workspaceOffset, dy: 0)
            .roundedToPhysicalPixels(scale: area.scale)
        viewFrame = area.viewFrame
        self.orientation = orientation
    }
}

struct NiriContainerLayoutFrames {
    let canonicalRect: CGRect
    let renderedRect: CGRect
    let contentRect: CGRect
    let viewFrame: CGRect
    let scale: CGFloat
    let orientation: Monitor.Orientation
    let topBarReserve: CGFloat

    init(
        canonicalRect: CGRect,
        renderedRect: CGRect,
        tabInset: (edge: TabRailPosition, thickness: CGFloat),
        layoutFrames: NiriLayoutFrames
    ) {
        self.canonicalRect = canonicalRect
        self.renderedRect = renderedRect
        contentRect = switch tabInset.edge {
        case .left:
            CGRect(
                x: canonicalRect.origin.x + tabInset.thickness,
                y: canonicalRect.origin.y,
                width: max(0, canonicalRect.width - tabInset.thickness),
                height: canonicalRect.height
            )
        case .top:
            CGRect(
                x: canonicalRect.origin.x,
                y: canonicalRect.origin.y,
                width: canonicalRect.width,
                height: max(0, canonicalRect.height - tabInset.thickness)
            )
        }
        topBarReserve = tabInset.edge == .top ? tabInset.thickness : 0
        viewFrame = layoutFrames.viewFrame
        scale = layoutFrames.scale
        orientation = layoutFrames.orientation
    }

    var renderedClampRect: CGRect {
        Self.belowTopBar(renderedRect, reserve: topBarReserve)
    }

    static func belowTopBar(_ rect: CGRect, reserve: CGFloat) -> CGRect {
        guard reserve > 0 else { return rect }
        return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, rect.height - reserve))
    }

    func tabbedSecondaryStart(_ start: CGFloat, span: CGFloat, gap: CGFloat) -> CGFloat {
        guard topBarReserve > 0, orientation == .horizontal else { return start }
        return min(start, contentRect.maxY - gap - span)
    }

    func secondaryAxis(gap: CGFloat, isTabbed: Bool) -> NiriAxisLayout {
        NiriAxisLayout(availableSpace: secondarySpan(), gap: gap, isTabbed: isTabbed, orientation: orientation)
    }

    func secondarySpan() -> CGFloat {
        switch orientation {
        case .horizontal: contentRect.height
        case .vertical: contentRect.width
        }
    }

    func secondaryStart(gap: CGFloat) -> CGFloat {
        var pos: CGFloat = switch orientation {
        case .horizontal: contentRect.origin.y
        case .vertical: contentRect.origin.x
        }
        pos += gap
        return pos
    }

    func windowLayout(
        for sizingMode: SizingMode,
        position pos: CGFloat,
        span: CGFloat,
        layoutFrames: NiriLayoutFrames
    ) -> NiriWindowLayout {
        let frame: CGRect
        let renderedBaseFrame: CGRect
        let resolvedSpan: CGFloat
        switch sizingMode {
        case .fullscreen:
            frame = layoutFrames.canonicalFullscreenRect.roundedToPhysicalPixels(scale: layoutFrames.scale)
            renderedBaseFrame = layoutFrames.renderedFullscreenRect
            resolvedSpan = switch orientation {
            case .horizontal: frame.height
            case .vertical: frame.width
            }
        case .maximized:
            frame = layoutFrames.canonicalMaximizedRect.roundedToPhysicalPixels(scale: layoutFrames.scale)
            renderedBaseFrame = layoutFrames.renderedMaximizedRect
            resolvedSpan = switch orientation {
            case .horizontal: frame.height
            case .vertical: frame.width
            }
        case .normal:
            switch orientation {
            case .horizontal:
                frame = CGRect(
                    x: contentRect.origin.x,
                    y: pos,
                    width: contentRect.width,
                    height: span
                ).roundedToPhysicalPixels(scale: layoutFrames.scale)
            case .vertical:
                frame = CGRect(
                    x: pos,
                    y: contentRect.origin.y,
                    width: span,
                    height: contentRect.height
                ).roundedToPhysicalPixels(scale: layoutFrames.scale)
            }
            renderedBaseFrame = frame.offsetBy(
                dx: renderedRect.origin.x - canonicalRect.origin.x,
                dy: renderedRect.origin.y - canonicalRect.origin.y
            )
            .roundedToPhysicalPixels(scale: layoutFrames.scale)
            resolvedSpan = span
        }
        return NiriWindowLayout(frame: frame, renderedBaseFrame: renderedBaseFrame, resolvedSpan: resolvedSpan)
    }
}

struct NiriAxisLayout {
    let availableSpace: CGFloat
    let gap: CGFloat
    let isTabbed: Bool
    let orientation: Monitor.Orientation
}

struct NiriWindowLayout {
    let frame: CGRect
    let renderedBaseFrame: CGRect
    let resolvedSpan: CGFloat
}
