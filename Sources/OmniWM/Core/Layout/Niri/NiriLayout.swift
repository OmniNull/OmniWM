// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

struct LayoutResult {
    var frames: [WindowToken: CGRect]
    var hiddenHandles: [WindowToken: HideSide]
    var edgeHiddenFrames: [WindowToken: CGRect] = [:]
    var parksFullWidthNeighbors = false
}

struct NiriContainerPlacement {
    let canonicalRect: CGRect
    let renderedRect: CGRect
    let secondarySpanOverride: CGFloat?
}

extension NiriLayoutEngine {
    func calculateLayout(
        state: ViewportState,
        workspaceId: WorkspaceDescriptor.ID,
        monitorFrame: CGRect,
        screenFrame: CGRect? = nil,
        gaps: (horizontal: CGFloat, vertical: CGFloat),
        scale: CGFloat = 2.0,
        workingArea: WorkingAreaContext? = nil,
        orientation: Monitor.Orientation,
        isSettled: Bool = false,
        excludedTokens: Set<WindowToken>? = nil
    ) -> [WindowToken: CGRect] {
        calculateLayoutWithVisibility(
            state: state,
            workspaceId: workspaceId,
            monitorFrame: monitorFrame,
            screenFrame: screenFrame,
            gaps: gaps,
            scale: scale,
            workingArea: workingArea,
            orientation: orientation,
            isSettled: isSettled,
            excludedTokens: excludedTokens
        ).frames
    }

    func calculateLayoutWithVisibility(
        state: ViewportState,
        workspaceId: WorkspaceDescriptor.ID,
        monitorFrame: CGRect,
        screenFrame: CGRect? = nil,
        gaps: (horizontal: CGFloat, vertical: CGFloat),
        scale: CGFloat = 2.0,
        workingArea: WorkingAreaContext? = nil,
        orientation: Monitor.Orientation,
        animationTime: TimeInterval? = nil,
        hiddenPlacementMonitor: HiddenPlacementMonitorContext? = nil,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext] = [],
        viewOffsetOverride: CGFloat? = nil,
        settledVisibilityOffset: CGFloat? = nil,
        isSettled: Bool = false,
        excludedTokens: Set<WindowToken>? = nil
    ) -> LayoutResult {
        var result = LayoutResult(frames: [:], hiddenHandles: [:])
        let gaps = LayoutGaps(horizontal: gaps.horizontal, vertical: gaps.vertical)
        let geometry: NiriLayoutGeometry
        if let workingArea {
            geometry = NiriLayoutGeometry(workingArea: workingArea, gaps: gaps, orientation: orientation)
        } else {
            geometry = NiriLayoutGeometry(
                monitorFrame: monitorFrame,
                screenFrame: screenFrame,
                scale: scale,
                gaps: gaps,
                orientation: orientation
            )
        }
        calculateLayoutInto(
            result: &result,
            state: state,
            workspaceId: workspaceId,
            geometry: geometry,
            animationTime: animationTime,
            hiddenPlacementMonitor: hiddenPlacementMonitor,
            hiddenPlacementMonitors: hiddenPlacementMonitors,
            viewOffsetOverride: viewOffsetOverride,
            settledVisibilityOffset: settledVisibilityOffset,
            isSettled: isSettled,
            excludedTokens: excludedTokens
        )
        return result
    }

    func calculateLayoutInto(
        result: inout LayoutResult,
        state: ViewportState,
        workspaceId: WorkspaceDescriptor.ID,
        geometry: NiriLayoutGeometry,
        animationTime: TimeInterval? = nil,
        fitSpans: Bool = false,
        hiddenPlacementMonitor: HiddenPlacementMonitorContext? = nil,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext] = [],
        viewOffsetOverride: CGFloat? = nil,
        settledVisibilityOffset: CGFloat? = nil,
        isSettled: Bool = false,
        edgeTuck: NiriEdgeTuck = .settledOnly,
        excludedTokens: Set<WindowToken>? = nil,
        edgePictures: NiriEdgePictureState = .none,
        recordsPresentationGeometry: Bool = false,
        projection: consuming [NiriProjectedColumn]? = nil
    ) {
        result.edgeHiddenFrames.removeAll(keepingCapacity: true)
        result.parksFullWidthNeighbors = false
        if let excludedTokens { setProjectionExclusions(excludedTokens, in: workspaceId) }
        let excludedTokens = projectionExclusions(in: workspaceId)
        let projectedColumns = (consume projection) ?? projectedColumns(in: workspaceId)
        guard !projectedColumns.isEmpty else {
            if recordsPresentationGeometry {
                for column in columns(in: workspaceId) { column.edgeHiddenFrame = nil }
            }
            return
        }
        let context = NiriCalculationContext(
            geometry: geometry, time: animationTime ?? CACurrentMediaTime(),
            hiddenPlacementMonitor: hiddenPlacementMonitor,
            hiddenPlacementMonitors: hiddenPlacementMonitors, edgePictures: edgePictures,
            recordsPresentationGeometry: recordsPresentationGeometry
        )
        clearExcludedColumnFrames(
            in: workspaceId, excluding: excludedTokens, recordsPresentationGeometry: recordsPresentationGeometry
        )
        applyEdgePeekCaps(in: workspaceId, workingFrame: context.area.workingFrame, gap: context.primaryGap)
        if animationTime == nil || fitSpans {
            reconcilePrimarySpanFit(
                in: workspaceId,
                workingFrame: context.area.workingFrame,
                gaps: context.primaryGap,
                orientation: context.orientation,
                motion: nil
            )
        }
        if let single = singleWindowLayoutContext(in: workspaceId, excluding: excludedTokens) {
            layoutSingleWindow(
                single, context: context, result: &result,
                viewportOffset: effectiveSettings(in: workspaceId).edgeOverscroll == .disabled
                    ? 0 : viewOffsetOverride ?? state.viewOffset
            )
            return
        }
        layoutProjectedColumns(
            projectedColumns, selection: NiriViewportSelection(state: state, workspaceId: workspaceId),
            context: context,
            sampling: NiriViewportSampling(
                viewOffset: viewOffsetOverride ?? state.viewOffset,
                settledVisibilityOffset: settledVisibilityOffset,
                isSettled: isSettled, edgeTuck: edgeTuck
            ),
            result: &result
        )
    }

    func prepareLayoutColumns(
        _ projectedColumns: [NiriProjectedColumn],
        context: borrowing NiriCalculationContext,
        settled: Bool = false,
        into columns: inout [NiriPreparedLayoutColumn]
    ) {
        for projectedColumn in projectedColumns {
            switch context.orientation {
            case .horizontal:
                guard projectedColumn.column.cachedWidth <= 0,
                      projectedColumn.windows.count == projectedColumn.column.windowNodeCount
                else { continue }
                projectedColumn.column.resolveAndCacheWidth(
                    workingAreaWidth: context.area.workingFrame.width,
                    gaps: context.primaryGap,
                    contentInset: projectedColumn.windows.count > 1
                        ? tabContentInset(for: projectedColumn.column)
                        : 0
                )
            case .vertical:
                prepareColumnHeight(projectedColumn, context: context)
            }
        }

        columns.removeAll(keepingCapacity: true)
        columns.reserveCapacity(projectedColumns.count)
        let usesTopBarHeight = context.orientation == .vertical && renderStyle.tabIndicatorEdge == .top
        let geometry = NiriSizingGeometry(
            workingFrame: context.area.workingFrame, gaps: context.primaryGap, orientation: context.orientation
        )
        var runningPos: CGFloat = 0
        for projectedColumn in projectedColumns {
            let span = projectedPrimarySpan(
                of: projectedColumn.column, windows: projectedColumn.windows.span, geometry: geometry, settled: settled
            )
            if !settled, usesTopBarHeight, projectedColumn.windows.count == 1, projectedColumn.column.isTabbed,
               projectedColumn.column.liveSlotSpan == nil, projectedColumn.column.cachedHeight != span
            {
                projectedColumn.column.cachedHeight = span
            }
            columns.append(NiriPreparedLayoutColumn(
                span: span,
                renderOffset: settled ? .zero : projectedColumn.column.renderOffset(at: context.time),
                position: runningPos
            ))
            runningPos += span + context.primaryGap
        }
    }

    private func prepareColumnHeight(
        _ projected: borrowing NiriProjectedColumn,
        context: borrowing NiriCalculationContext
    ) {
        let column = projected.column
        if column.cachedHeight <= 0 {
            guard projected.windows.count == column.windowNodeCount else { return }
            column.resolveAndCacheHeight(
                workingAreaHeight: context.area.workingFrame.height,
                gaps: context.primaryGap,
                contentInset: projected.windows.count > 1 ? tabHeightInset(for: column) : 0
            )
            return
        }
        guard renderStyle.tabIndicatorEdge == .top, column.isTabbed, projected.windows.count > 1,
              column.targetHeight == nil, column.liveSlotSpan == nil else { return }
        let minimum = projectedPrimaryBounds(
            of: projected.windows, orientation: .vertical, contentInset: renderStyle.tabIndicatorWidth
        ).min
        if column.cachedHeight < minimum { column.cachedHeight = minimum }
    }

    func layoutContainer(
        container: NiriContainer,
        windows: [NiriWindow],
        placement: NiriContainerPlacement,
        context: NiriContainerLayoutContext,
        result: inout [WindowToken: CGRect]
    ) {
        let layoutFrames = context.frames
        let secondaryGap = context.secondaryGap
        container.frame = placement.canonicalRect
        container.renderedFrame = placement.renderedRect

        guard !windows.isEmpty else { return }

        let isTabbed = container.isTabbed && windows.count > 1
        let containerFrames = NiriContainerLayoutFrames(
            canonicalRect: placement.canonicalRect,
            renderedRect: placement.renderedRect,
            tabInset: (renderStyle.tabIndicatorEdge, isTabbed ? renderStyle.tabIndicatorWidth : 0),
            layoutFrames: layoutFrames
        )

        let resolvedSpans = resolveWindowSpans(
            container: container,
            windows: windows,
            axis: containerFrames.secondaryAxis(gap: secondaryGap, isTabbed: isTabbed),
            secondarySpanOverride: placement.secondarySpanOverride
        )

        var pos = containerFrames.secondaryStart(gap: secondaryGap)

        let windowSpan = windows.span
        for i in windowSpan.indices {
            let window = windowSpan[i]
            let span = resolvedSpans[i].value
            let sizingMode = window.sizingMode

            let layout = containerFrames.windowLayout(
                for: sizingMode,
                position: isTabbed ? containerFrames.tabbedSecondaryStart(pos, span: span, gap: secondaryGap) : pos,
                span: span,
                layoutFrames: layoutFrames
            )
            let renderedFrame = window.applyLayout(
                layout,
                sizingMode: sizingMode,
                within: containerFrames,
                at: context.time
            )
            let anchoredFrame = anchoredToTrailingEdge(
                renderedFrame,
                of: window,
                in: container,
                orientation: layoutFrames.orientation
            )
            window.renderedFrame = anchoredFrame
            result[window.token] = anchoredFrame

            if !isTabbed, i < windows.count - 1 {
                pos += span + secondaryGap
            }
        }
    }

    func resolveWindowSpans(
        container: NiriContainer,
        windows: [NiriWindow],
        axis: NiriAxisLayout,
        secondarySpanOverride: CGFloat?
    ) -> [NiriAxisSolver.Output] {
        if let secondarySpanOverride, windows.count == 1 {
            return [.init(value: secondarySpanOverride, wasConstrained: false)]
        }
        guard !windows.isEmpty else { return [] }

        let cacheKey = NiriAxisSolveKey(
            containerRevision: container.axisSolveRevision,
            configurationRevision: axisSolveConfigurationRevision,
            axis: axis
        )
        let windowSpan = windows.span
        let outputs: [NiriAxisSolver.Output]
        if let memo = container.axisSolveMemo, memo.key == cacheKey {
            outputs = memo.outputs
        } else {
            let inputs = windows.indices.map { index in
                axisSolverInput(for: windows[index], axis: axis)
            }
            let hardOutputs = NiriAxisSolver.solve(
                windows: inputs,
                availableSpace: axis.availableSpace,
                gapSize: axis.gap,
                isTabbed: axis.isTabbed
            )
            outputs = columnFillingSpans(
                packedSecondarySpans(
                    windows: windows,
                    inputs: inputs,
                    hardOutputs: hardOutputs,
                    axis: axis
                ),
                inputs: inputs,
                axis: axis
            )
            container.axisSolveMemo = (cacheKey, outputs)
        }

        for (i, output) in outputs.enumerated() {
            switch axis.orientation {
            case .horizontal:
                windowSpan[i].heightFixedByConstraint = output.wasConstrained
            case .vertical:
                windowSpan[i].widthFixedByConstraint = output.wasConstrained
            }
        }

        return outputs
    }

    private func packedSecondarySpans(
        windows: [NiriWindow],
        inputs: [NiriAxisSolver.Input],
        hardOutputs: [NiriAxisSolver.Output],
        axis: NiriAxisLayout
    ) -> [NiriAxisSolver.Output] {
        let gapCount = axis.isTabbed ? 2 : windows.count + 1
        let usableSpace = max(0, axis.availableSpace - axis.gap * CGFloat(gapCount))
        var packedInputs = inputs
        var floorSum: CGFloat = 0
        var packed = false
        for index in windows.indices {
            let input = inputs[index]
            var floor = max(NiriAxisSolver.minimumRenderableSpan, input.minConstraint)
            if let hinted = windows[index].packingHints.secondary(for: axis.orientation)?
                .floor(for: hardOutputs[index].value, limit: usableSpace),
               hinted > floor
            {
                floor = hinted
                packed = true
                packedInputs[index] = NiriAxisSolver.Input(
                    weight: input.weight,
                    minConstraint: hinted,
                    maxConstraint: input.maxConstraint,
                    hasMaxConstraint: input.hasMaxConstraint,
                    isConstraintFixed: input.isConstraintFixed,
                    hasFixedValue: input.hasFixedValue,
                    fixedValue: input.fixedValue
                )
            }
            floorSum += axis.isTabbed ? 0 : floor
        }
        guard packed, floorSum <= usableSpace + 0.001 else { return hardOutputs }
        return NiriAxisSolver.solve(
            windows: packedInputs,
            availableSpace: axis.availableSpace,
            gapSize: axis.gap,
            isTabbed: axis.isTabbed
        )
    }

    private func columnFillingSpans(
        _ outputs: [NiriAxisSolver.Output],
        inputs: [NiriAxisSolver.Input],
        axis: NiriAxisLayout
    ) -> [NiriAxisSolver.Output] {
        guard outputs.count > 1, !axis.isTabbed else { return outputs }
        let usableSpace = axis.availableSpace - axis.gap * CGFloat(outputs.count + 1)
        let total = outputs.reduce(0) { $0 + $1.value }
        guard total > 0, total < usableSpace - 0.5 else { return outputs }
        let shares = zip(inputs, outputs).map { input, output in
            NiriAxisSolver.Input(
                weight: output.value,
                minConstraint: input.minConstraint,
                maxConstraint: input.maxConstraint,
                hasMaxConstraint: input.hasMaxConstraint,
                isConstraintFixed: input.isConstraintFixed,
                hasFixedValue: false,
                fixedValue: nil
            )
        }
        return NiriAxisSolver.solve(
            windows: shares,
            availableSpace: axis.availableSpace,
            gapSize: axis.gap,
            isTabbed: false
        )
    }

    private func axisSolverInput(
        for window: borrowing NiriWindow,
        axis: NiriAxisLayout
    ) -> NiriAxisSolver.Input {
        if axis.isTabbed {
            return window.axisSolverInput(orientation: axis.orientation, hasFixedValue: false, fixedValue: nil)
        }
        if let override = window.liveSpanOverride {
            let weight = axis.orientation == .horizontal ? window.heightWeight : window.widthWeight
            let minimum: CGFloat
            if override.ignoresMinimum {
                minimum = 0
            } else {
                let size = window.constraints.normalized().minSize
                minimum = axis.orientation == .horizontal ? size.height : size.width
            }
            return liveSpanOverrideInput(override, weight: weight, minimum: minimum)
        }
        let specification = switch axis.orientation {
        case .horizontal: window.height
        case .vertical: window.windowWidth
        }
        let fixedValue: CGFloat?
        switch specification {
        case let .fixed(value):
            fixedValue = value
        case .auto:
            fixedValue = nil
        case let .preset(index):
            fixedValue = resolvePresetSpan(
                presetWindowSecondarySpans,
                index: index,
                availableSpace: axis.availableSpace,
                gap: axis.gap
            )
        }
        return window.axisSolverInput(
            orientation: axis.orientation,
            hasFixedValue: !specification.isAuto,
            fixedValue: fixedValue
        )
    }

    func resolvePresetSpan(
        _ presets: [PresetSize],
        index: Int,
        availableSpace: CGFloat,
        gap: CGFloat
    ) -> CGFloat? {
        guard presets.indices.contains(index) else { return nil }
        switch presets[index].kind {
        case let .proportion(proportion):
            return (availableSpace - gap) * proportion - gap
        case let .fixed(value):
            return value
        }
    }
}
