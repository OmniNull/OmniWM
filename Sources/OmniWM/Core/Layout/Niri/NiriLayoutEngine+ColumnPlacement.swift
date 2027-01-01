// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension NiriLayoutEngine {
    func settledKeyboardFocusFrame(
        for token: WindowToken,
        selection: NiriViewportSelection,
        area: WorkingAreaContext,
        gap: CGFloat,
        orientation: Monitor.Orientation
    ) -> CGRect? {
        let workspaceId = selection.workspaceId
        let state = selection.state
        guard excludedTokensByWorkspace[workspaceId]?.isEmpty != false,
              interactiveMove?.workspaceId != workspaceId,
              interactiveResize?.workspaceId != workspaceId,
              liveColumnMove?.workspaceId != workspaceId,
              liveStackDrop?.workspaceId != workspaceId,
              let selectedNodeId = state.selectedNodeId
        else { return nil }

        let secondary = Self.keyboardFocusSecondaryAxis(area: area, gap: gap, orientation: orientation)
        let configurationRevision = axisSolveConfigurationRevision
        @inline(__always)
        func read(in workspaces: borrowing [WorkspaceDescriptor.ID: NiriWorkspaceState])
            -> (column: NiriPreparedLayoutColumn, tile: NiriContainer.KeyboardTileSlot)?
        {
            guard let workspace = workspaces[workspaceId], !workspace.autoFitRequested else { return nil }

            return workspace.root.withCachedColumns { columns in
                let columns = columns.span
                guard let column = Self.settledKeyboardColumn(
                          columns: columns, activeIndex: state.activeColumnIndex, gap: gap, orientation: orientation
                      ),
                      let tile = columns[state.activeColumnIndex].cachedSecondarySlot(
                          for: token, at: secondary.start,
                          configurationRevision: configurationRevision, axis: secondary.axis
                      )
                else { return nil }
                return (column, tile)
            }
        }
        guard let placement = read(in: states), placement.tile.nodeId == selectedNodeId else { return nil }
        return Self.keyboardFocusFrame(
            column: placement.column, tile: placement.tile, viewOffset: state.viewOffset,
            area: area, orientation: orientation
        )
    }

    private static func keyboardFocusSecondaryAxis(
        area: WorkingAreaContext, gap: CGFloat, orientation: Monitor.Orientation
    ) -> (axis: NiriAxisLayout, start: CGFloat) {
        let (origin, span) = switch orientation {
        case .horizontal: (area.workingFrame.origin.y, area.workingFrame.height)
        case .vertical: (area.workingFrame.origin.x, area.workingFrame.width)
        }
        return (
            NiriAxisLayout(
                availableSpace: span.roundedToPhysicalPixel(scale: area.scale),
                gap: gap, isTabbed: false, orientation: orientation
            ),
            origin.roundedToPhysicalPixel(scale: area.scale) + gap
        )
    }

    @inline(__always)
    private static func settledKeyboardColumn(
        columns: borrowing Span<NiriContainer>,
        activeIndex: Int,
        gap: CGFloat,
        orientation: Monitor.Orientation
    ) -> NiriPreparedLayoutColumn? {
        guard columns.count > 1, columns.indices.contains(activeIndex),
              let span = stableKeyboardColumnSpan(columns[activeIndex], orientation: orientation),
              !columns[activeIndex].hasMoveAnimationRunning,
              !columns[activeIndex].growsTowardLeadingEdge
        else { return nil }

        var position: CGFloat = 0
        for index in 0 ..< activeIndex {
            guard let preceding = stableKeyboardColumnSpan(columns[index], orientation: orientation) else {
                return nil
            }
            position += preceding + gap
        }
        return NiriPreparedLayoutColumn(span: span, renderOffset: .zero, position: position)
    }

    private static func keyboardFocusFrame(
        column: NiriPreparedLayoutColumn,
        tile: NiriContainer.KeyboardTileSlot,
        viewOffset: CGFloat,
        area: WorkingAreaContext,
        orientation: Monitor.Orientation
    ) -> CGRect? {
        let canonicalRect = area.canonicalContainerRect(
            position: column.position, span: column.span, orientation: orientation
        )
        let renderedRect = area.visibleRenderedContainerRect(
            canonicalRect: canonicalRect, viewPosition: column.position + viewOffset,
            workspaceOffset: 0, renderOffset: column.renderOffset, orientation: orientation
        )
        let fitsViewport = switch orientation {
        case .horizontal:
            renderedRect.minX >= area.workingFrame.minX && renderedRect.maxX <= area.workingFrame.maxX
        case .vertical:
            renderedRect.minY >= area.workingFrame.minY && renderedRect.maxY <= area.workingFrame.maxY
        }
        guard fitsViewport else { return nil }

        let layoutFrames = NiriLayoutFrames(area: area, workspaceOffset: 0, orientation: orientation)
        let containerFrames = NiriContainerLayoutFrames(
            canonicalRect: canonicalRect, renderedRect: renderedRect, tabInset: (.left, 0), layoutFrames: layoutFrames
        )
        let frame = containerFrames.windowLayout(
            for: .normal, position: tile.position, span: tile.span, layoutFrames: layoutFrames
        ).renderedBaseFrame
        guard renderedRect.contains(frame) else { return nil }
        return NiriMonitorPlaneGeometry.clampedFrame(
            frame, screenClampRect: area.viewFrame, orientation: orientation
        ).roundedToPhysicalPixels(scale: area.scale)
    }

    @inline(__always)
    private static func stableKeyboardColumnSpan(
        _ column: borrowing NiriContainer, orientation: Monitor.Orientation
    ) -> CGFloat? {
        let span = column.cachedPrimarySpan(orientation: orientation)
        guard span > 0, !column.isTabbed, !column.hasPrimarySpanAnimation(orientation: orientation),
              column.liveSlotSpan == nil
        else { return nil }
        return span
    }

    func layoutSingleWindow(
        _ single: SingleWindowLayoutContext,
        context: NiriCalculationContext,
        result: inout LayoutResult,
        viewportOffset: CGFloat = 0
    ) {
        if context.recordsPresentationGeometry { single.container.edgeHiddenFrame = nil }
        let layoutArea = context.area
        let orientation = context.orientation
        let time = context.time
        let canonicalRect = resolvedSingleWindowRect(
            for: single,
            in: layoutArea.singleWindowFrame,
            borderSafeFillFrame: layoutArea.borderSafeFillFrame,
            fullscreenLayoutFrame: layoutArea.fullscreenLayoutFrame,
            scale: layoutArea.scale,
            gaps: context.geometry.gaps,
            orientation: orientation
        )
        let placement = single.layoutPlacement(
            for: canonicalRect,
            workspaceOffset: 0,
            scale: layoutArea.scale,
            time: time,
            orientation: orientation,
            viewportOffset: viewportOffset
        )
        layoutContainer(
            container: single.container,
            windows: [single.window],
            placement: placement,
            context: NiriContainerLayoutContext(frames: context.frames, secondaryGap: 0, time: time),
            result: &result.frames
        )
    }

    func layoutProjectedColumns(
        _ columns: [NiriProjectedColumn],
        selection: NiriViewportSelection,
        context: NiriCalculationContext,
        sampling: NiriViewportSampling,
        result: inout LayoutResult
    ) {
        var prepared: [NiriPreparedLayoutColumn] = []
        swap(&prepared, &preparedColumnPool)
        prepareLayoutColumns(columns, context: context, into: &prepared)
        let (pass, parksFullWidthNeighbors) = columnLayoutPass(
            selection: selection, columns: columns, prepared: prepared, context: context, sampling: sampling
        )
        result.parksFullWidthNeighbors = parksFullWidthNeighbors
        for index in columns.indices {
            layoutProjectedColumn(columns[index], prepared: prepared[index], at: index, pass: pass, result: &result)
        }
        preparedColumnPool = consume prepared
    }

    func columnLayoutPass(
        selection: NiriViewportSelection,
        columns: [NiriProjectedColumn],
        prepared: borrowing [NiriPreparedLayoutColumn],
        context: NiriCalculationContext,
        sampling: NiriViewportSampling
    ) -> (pass: NiriColumnLayoutPass, parksFullWidthNeighbors: Bool) {
        let activeIndex = projectedActiveColumnIndex(
            state: selection.state,
            columns: columns,
            in: selection.workspaceId
        )
        let activeColumn = prepared[activeIndex]
        let activePosition = activeColumn.position
        let viewPosition = activePosition + sampling.viewOffset
        let parksFullWidthNeighbors = switch (context.orientation, sampling.edgeTuck) {
        case (.horizontal, .parkFullWidthNeighbors):
            activeColumn.span >= context.area.workingFrame.width - 2 * context.primaryGap
        default: false
        }
        let revealMargin: CGFloat = switch context.orientation {
        case .horizontal: parksFullWidthNeighbors ? 0 : context.area.workingFrame.width * 0.25
        case .vertical: context.area.workingFrame.height * 0.25
        }
        let pass = NiriColumnLayoutPass(
            context: context,
            viewport: NiriLayoutViewport(
                area: context.area, orientation: context.orientation, workspaceOffset: 0,
                settledViewPosition: sampling.settledVisibilityOffset.map { activePosition + $0 },
                revealMargin: revealMargin
            ),
            activeIndex: activeIndex,
            viewPosition: viewPosition,
            selectedNodeId: selection.state.selectedNodeId,
            isSettled: sampling.isSettled,
            tuckContentFrame: sampling.isSettled || sampling.edgeTuck.permitsTuck(orientation: context.orientation)
                ? settledContentFrame(context: context, activeSpan: activeColumn.span) : nil
        )
        return (pass, parksFullWidthNeighbors)
    }

    private func settledContentFrame(context: NiriCalculationContext, activeSpan: CGFloat) -> CGRect {
        let area = context.area.workingFrame
        switch context.orientation {
        case .horizontal:
            return area.insetBy(
                dx: settledContentInset(viewportSpan: area.width, activeSpan: activeSpan, gap: context.primaryGap),
                dy: 0
            )
        case .vertical:
            return area.insetBy(
                dx: 0,
                dy: settledContentInset(viewportSpan: area.height, activeSpan: activeSpan, gap: context.primaryGap)
            )
        }
    }

    func settledContentInset(viewportSpan: CGFloat, activeSpan: CGFloat, gap: CGFloat) -> CGFloat {
        ((viewportSpan - activeSpan) / 2).clamped(to: 0 ... gap)
    }

    func layoutProjectedColumn(
        _ column: NiriProjectedColumn,
        prepared: NiriPreparedLayoutColumn,
        at index: Int,
        pass: NiriColumnLayoutPass,
        result: inout LayoutResult
    ) {
        let visibility = pass.viewport.columnVisibility(
            for: prepared, at: (index: index, isActive: index == pass.activeIndex), viewPosition: pass.viewPosition,
            hiddenPlacementMonitor: pass.context.hiddenPlacementMonitor,
            hiddenPlacementMonitors: pass.context.hiddenPlacementMonitors,
            edgePictures: pass.context.orientation == .horizontal
                ? NiriColumnPictureState(isAvailable: pass.context.edgePictures.isAvailable)
                : pass.context.edgePictures.columnState(
                    column, activeTab: column.column.isTabbed ? projectedActiveWindow(in: column) : nil,
                    isActive: index == pass.activeIndex, isSettled: pass.isSettled
                )
        )
        if pass.context.recordsPresentationGeometry {
            column.column.edgeHiddenFrame = visibility.isEdgeHidden ? visibility.visibleRect : nil
            if case .hidden = visibility.state {
                column.column.isParked = true
            } else {
                column.column.isParked = false
            }
        }
        let renderedRect = renderedColumnFrame(column, at: index, visibility: visibility, pass: pass, result: &result)
        layoutContainer(
            container: column.column,
            windows: column.windows,
            placement: NiriContainerPlacement(
                canonicalRect: visibility.canonicalRect,
                renderedRect: renderedRect,
                secondarySpanOverride: nil
            ),
            context: NiriContainerLayoutContext(
                frames: pass.context.frames,
                secondaryGap: pass.context.secondaryGap,
                time: pass.context.time
            ),
            result: &result.frames
        )
        if visibility.isEdgeHidden {
            recordEdgeHiddenFrames(column, visibility: visibility, pass: pass, result: &result.edgeHiddenFrames)
        }
    }

    private func recordEdgeHiddenFrames(
        _ column: NiriProjectedColumn,
        visibility: NiriColumnVisibility,
        pass: NiriColumnLayoutPass,
        result: inout [WindowToken: CGRect]
    ) {
        let activeTab = column.column.isTabbed ? projectedActiveWindow(in: column) : nil
        let hasTopBar = activeTab != nil && column.windows.count > 1
            && renderStyle.tabIndicatorEdge == .top && renderStyle.tabIndicatorWidth > 0
        let clampRect = hasTopBar
            ? NiriContainerLayoutFrames.belowTopBar(visibility.visibleRect, reserve: renderStyle.tabIndicatorWidth)
            : visibility.visibleRect
        for window in column.windows {
            guard window.sizingMode == .normal,
                  activeTab == nil || window === activeTab,
                  let canonicalFrame = window.frame
            else { continue }
            let baseFrame = canonicalFrame.offsetBy(
                dx: visibility.visibleRect.minX - visibility.canonicalRect.minX,
                dy: visibility.visibleRect.minY - visibility.canonicalRect.minY
            )
            let frame = window.animatedFrame(
                from: baseFrame,
                within: clampRect,
                at: pass.context.time,
                orientation: pass.context.orientation,
                staysBelowTopBar: hasTopBar
            ).roundedToPhysicalPixels(scale: pass.context.area.scale)
            guard NiriMonitorPlaneGeometry.overlaps(frame, pass.context.area.viewFrame) else { continue }
            result[window.token] = frame
        }
    }

    private func renderedColumnFrame(
        _ projectedColumn: NiriProjectedColumn,
        at idx: Int,
        visibility: NiriColumnVisibility,
        pass: NiriColumnLayoutPass,
        result: inout LayoutResult
    ) -> CGRect {
        let layoutArea = pass.context.area
        let orientation = pass.context.orientation
        let visibilityRect = visibility.visibleRect
        let renderedContainerRect: CGRect
        switch visibility.state {
        case .visible:
            if let tuckContentFrame = pass.tuckContentFrame,
               idx != pass.activeIndex,
               Self.parksOutsideContent(projectedColumn.windows.span, selected: pass.selectedNodeId)
            {
                renderedContainerRect = layoutArea.settledRenderedContainerRect(
                    visibilityRect,
                    contentFrame: tuckContentFrame,
                    orientation: orientation
                )
            } else {
                renderedContainerRect = visibilityRect
            }
            if projectedColumn.column.isTabbed, projectedColumn.windows.count > 1 {
                let parkEdge = layoutArea.hiddenEdge(
                    for: visibilityRect,
                    fallback: idx == 0 ? .minimum : .maximum,
                    orientation: orientation
                )
                let activeWindow = projectedActiveWindow(in: projectedColumn)
                let windowSpan = projectedColumn.windows.span
                for index in windowSpan.indices where windowSpan[index] !== activeWindow {
                    result.hiddenHandles[windowSpan[index].token] = parkEdge.encodedHideSide
                }
            }
        case let .hidden(hiddenEdge):
            let windowSpan = projectedColumn.windows.span
            for index in windowSpan.indices {
                result.hiddenHandles[windowSpan[index].token] = hiddenEdge.encodedHideSide
            }
            renderedContainerRect = layoutArea.hiddenRenderedContainerRect(
                canonicalRect: visibility.canonicalRect,
                edge: hiddenEdge,
                orientation: orientation,
                hiddenPlacementMonitor: pass.context.hiddenPlacementMonitor,
                hiddenPlacementMonitors: pass.context.hiddenPlacementMonitors
            )
        }
        return renderedContainerRect
    }
}
