// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension NiriLayoutEngine {
    @discardableResult
    func alignColumn(
        _ alignment: ColumnAlignment, context: NiriInteractionContext, state: inout ViewportState
    ) -> Bool {
        assertSanctionedMutation()
        resolvePrimaryContainerSpans(
            in: context.workspaceId,
            workingFrame: context.workingFrame,
            gaps: context.gaps,
            orientation: context.orientation
        )
        let scale = displayScale(in: context.workspaceId)
        let viewFrame = monitorForWorkspace(context.workspaceId)?.frame
        return withProjectedViewport(
            state: &state,
            context: context
        ) { columns, projectedState in
            guard alignment == .center
                || singleWindowLayoutContext(in: context.workspaceId) == nil
                && !centresWholeStrip(columns, context: context)
            else { return false }
            let singleOrigin = singleWindowGestureOrigin(context: context)
            projectedState.rebaseOffset(by: singleOrigin)
            defer { projectedState.rebaseOffset(by: -singleOrigin) }
            let activeIndex = projectedState.activeColumnIndex.clamped(to: 0 ... columns.count - 1)
            projectedState.activeColumnIndex = activeIndex
            cancelInteractiveResize(for: columns[activeIndex], in: context.workspaceId)
            let targetOffset = projectedState.computeAlignedOffset(
                alignment,
                containerIndex: activeIndex,
                containers: columns,
                context: context,
                viewFrame: viewFrame,
                scale: scale,
                edgePeeks: alignment == .center ? nil : edgePeekSpans(in: context.workspaceId)
            )
            projectedState.preservesGestureOffset = false
            if targetOffset != projectedState.viewOffset {
                projectedState.fullscreenViewportRestore = nil
            }
            projectedState.explicitAlignment = projectedState.selectedNodeId == nil ? nil : alignmentToPreserve(
                alignment, columns: columns, activeIndex: activeIndex, context: context
            )
            projectedState.animateToOffset(
                targetOffset,
                motion: context.motion,
                scale: scale
            )
            return true
        } ?? false
    }

    private func alignmentToPreserve(
        _ alignment: ColumnAlignment, columns: [NiriContainer], activeIndex: Int, context: NiriInteractionContext
    ) -> NiriExplicitAlignment? {
        if alignment == .center {
            guard let start = fittingStripStart(columns, context: context) else { return nil }
            return .center(stripStart: start, columnIndex: activeIndex)
        }
        return effectiveSettings(in: context.workspaceId).centerFocusedColumn == .always ? .edge : nil
    }

    @discardableResult
    func centerVisibleColumns(context: NiriInteractionContext, state: inout ViewportState) -> Bool {
        assertSanctionedMutation()
        let settings = effectiveSettings(in: context.workspaceId)
        resolvePrimaryContainerSpans(
            in: context.workspaceId,
            workingFrame: context.workingFrame,
            gaps: context.gaps,
            orientation: context.orientation
        )
        let scale = displayScale(in: context.workspaceId)
        let viewFrame = monitorForWorkspace(context.workspaceId)?.frame
        return withProjectedViewport(
            state: &state,
            context: context
        ) { columns, projectedState in
            let singleOrigin = singleWindowGestureOrigin(context: context)
            projectedState.rebaseOffset(by: singleOrigin)
            defer { projectedState.rebaseOffset(by: -singleOrigin) }
            guard projectedState.preservesGestureOffset
                || (settings.centerFocusedColumn != .always
                    && (!settings.alwaysCenterSingleColumn || columns.count > 1))
            else {
                return false
            }

            let activeIndex = projectedState.activeColumnIndex.clamped(to: 0 ... columns.count - 1)
            projectedState.activeColumnIndex = activeIndex
            guard let targetOffset = centeredVisibleColumnsTarget(
                columns: columns, state: projectedState, context: context, viewFrame: viewFrame, scale: scale
            ) else { return false }
            cancelInteractiveResize(for: columns[activeIndex], in: context.workspaceId)

            if targetOffset != projectedState.viewOffset {
                projectedState.fullscreenViewportRestore = nil
            }
            projectedState.animateToOffset(targetOffset, motion: context.motion, scale: scale)
            projectedState.ensureContainerVisible(
                containerIndex: activeIndex,
                containers: columns,
                context: context,
                centerMode: settings.centerFocusedColumn,
                alwaysCenterSingleColumn: settings.alwaysCenterSingleColumn,
                scale: scale,
                viewFrame: viewFrame
            )
            return true
        } ?? false
    }

    private func centeredVisibleColumnsTarget(
        columns: [NiriContainer],
        state: ViewportState,
        context: NiriInteractionContext,
        viewFrame: CGRect?,
        scale: CGFloat
    ) -> CGFloat? {
        let viewportSpan: CGFloat = switch context.orientation {
        case .horizontal: context.workingFrame.width
        case .vertical: context.workingFrame.height
        }

        if let target = centeredVisibleColumnsOffset(
            columns: columns,
            state: state,
            geometry: NiriViewportGeometry(
                gap: context.gaps,
                viewportSpan: viewportSpan,
                orientation: context.orientation,
                workingArea: context.workingFrame,
                viewFrame: viewFrame,
                scale: scale
            )
        ) {
            return target
        }
        guard state.preservesGestureOffset else { return nil }
        return state.computeAlignedOffset(
            .center,
            containerIndex: state.activeColumnIndex,
            containers: columns,
            context: context,
            viewFrame: viewFrame,
            scale: scale
        )
    }

    private func centeredVisibleColumnsOffset(
        columns: [NiriContainer],
        state: ViewportState,
        geometry: NiriViewportGeometry
    ) -> CGFloat? {
        let areas = ViewportFittingAreas(geometry: geometry)
        let gap = geometry.gap
        let sizeKeyPath = areas.orientation.settledSpanKeyPath
        let activePosition = state.containerPosition(
            at: state.activeColumnIndex,
            containers: columns,
            gap: gap,
            sizeKeyPath: sizeKeyPath
        )
        let viewStart = activePosition + state.viewOffset
        let workingStart = areas.origin(of: areas.working)
        let workingSpan = areas.span(of: areas.working)

        var spanTaken: CGFloat = 0
        var firstVisiblePosition: CGFloat?
        var activeContainerPosition: CGFloat?

        for (idx, column) in columns.enumerated() {
            let position = state.containerPosition(
                at: idx,
                containers: columns,
                gap: gap,
                sizeKeyPath: sizeKeyPath
            )
            if position < viewStart + workingStart + gap {
                continue
            }

            if firstVisiblePosition == nil {
                firstVisiblePosition = position
            }

            let span = column[keyPath: sizeKeyPath]
            if viewStart + workingStart + workingSpan < position + span + gap {
                break
            }

            if idx == state.activeColumnIndex {
                activeContainerPosition = position
            }

            spanTaken += span + gap
        }

        guard let firstVisiblePosition, let activeContainerPosition else { return nil }
        let freeSpace = workingSpan - spanTaken + gap
        let newViewStart = firstVisiblePosition - freeSpace / 2 - workingStart
        return newViewStart - activeContainerPosition
    }
}
