// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension NiriLayoutEngine {
    private func cachedWidthForResizeStart(
        _ column: NiriContainer,
        in workspaceId: WorkspaceDescriptor.ID,
        workingFrame: CGRect,
        gaps: CGFloat
    ) -> CGFloat {
        if column.cachedWidth <= 0 {
            if let singleWindowContext = singleWindowLayoutContext(in: workspaceId),
               singleWindowContext.container === column
            {
                column.cachedWidth = resolvedSingleWindowRect(
                    for: singleWindowContext,
                    in: workingFrame,
                    scale: 1.0,
                    gaps: .init(horizontal: gaps, vertical: 0),
                    orientation: .horizontal
                ).width
            } else {
                column.resolveAndCacheWidth(
                    workingAreaWidth: workingFrame.width,
                    gaps: gaps,
                    contentInset: tabContentInset(for: column)
                )
            }
        }

        return column.cachedWidth
    }

    func tabContentInset(for column: NiriContainer) -> CGFloat {
        column.isTabbed && renderStyle.tabIndicatorEdge == .left ? renderStyle.tabIndicatorWidth : 0
    }

    func tabHeightInset(for column: NiriContainer) -> CGFloat {
        guard renderStyle.tabIndicatorEdge == .top, column.isTabbed, column.windowNodeCount > 1 else { return 0 }
        if !excludedTokensByWorkspace.isEmpty || liveColumnMove?.heldTabs.isEmpty == false,
           let root = column.parent as? NiriRoot,
           !hasMultipleProjectedWindows(
               column,
               in: root.workspaceId,
               excluding: projectionExclusions(in: root.workspaceId)
           )
        {
            return 0
        }
        return renderStyle.tabIndicatorWidth
    }

    func tabPrimaryInset(for column: NiriContainer, orientation: Monitor.Orientation) -> CGFloat {
        orientation == .horizontal ? tabContentInset(for: column) : tabHeightInset(for: column)
    }

    func isViewportAnchor(
        _ column: NiriContainer,
        in workspaceId: WorkspaceDescriptor.ID,
        state: ViewportState
    ) -> Bool {
        if let selectedId = state.selectedNodeId,
           column.windowNodes.contains(where: { $0.id == selectedId })
        {
            return true
        }
        return columnIndex(of: column, in: workspaceId) == state.activeColumnIndex
    }

    func applyColumnWidth(
        _ column: NiriContainer,
        width newWidth: ProportionalSize,
        presetIndex: Int?,
        context: NiriInteractionContext,
        state: inout ViewportState,
        recoversSettledCoverage: Bool = true,
        rechecksObservedWidth: Bool = false,
        readySharedEdgeTokens: borrowing Set<WindowToken>? = nil
    ) {
        cancelInteractiveResize(for: column, in: context.workspaceId)

        column.width = newWidth
        column.presetWidthIdx = presetIndex
        column.isFullWidth = false
        column.savedWidth = nil
        column.hasManualSingleWindowWidthOverride = true
        column.centreCycle = nil
        column.widthPresetRecheck = rechecksObservedWidth ? .init(workspaceId: context.workspaceId) : nil
        if rechecksObservedWidth {
            widthPresetRecheckWorkspaces.insert(context.workspaceId)
        }

        let targetPixels = column.resolvedWidthPixels(
            newWidth,
            availableSpan: context.workingFrame.width,
            gaps: context.gaps,
            contentInset: tabContentInset(for: column)
        )

        column.animateWidthTo(
            newWidth: targetPixels,
            clock: animationClock,
            config: context.motion.scaled(windowMovementAnimationConfig),
            displayRefreshRate: displayRefreshRate(in: context.workspaceId),
            animated: context.motion.animationsEnabled
        )

        guard isViewportAnchor(column, in: context.workspaceId, state: state) else { return }
        if context.orientation == .horizontal {
            ensureContainerSelectionVisible(column, context: context, state: &state)
        }
        if recoversSettledCoverage {
            recoverSettledCoverage(
                context: context,
                state: &state,
                readySharedEdgeTokens: readySharedEdgeTokens
            )
        }
    }

    private func ensureContainerSelectionVisible(
        _ column: NiriContainer,
        context: NiriInteractionContext,
        state: inout ViewportState
    ) {
        guard let window = column.activeWindow ?? column.windowNodes.first else { return }
        ensureSelectionVisible(node: window, context: context, state: &state)
    }

    private func applyContainerHeight(
        _ column: NiriContainer,
        height newHeight: ProportionalSize,
        context: NiriInteractionContext,
        state: inout ViewportState
    ) {
        cancelInteractiveResize(for: column, in: context.workspaceId)

        column.height = newHeight
        column.isFullHeight = false
        column.savedHeight = nil
        column.hasManualSingleWindowHeightOverride = true
        column.animateHeightTo(
            newHeight: column.resolvedHeightPixels(
                newHeight,
                availableSpan: context.workingFrame.height,
                gaps: context.gaps,
                contentInset: tabHeightInset(for: column)
            ),
            clock: animationClock,
            config: context.motion.scaled(windowMovementAnimationConfig),
            displayRefreshRate: displayRefreshRate(in: context.workspaceId),
            animated: context.motion.animationsEnabled
        )

        let verticalContext = context.oriented(.vertical)
        guard isViewportAnchor(column, in: context.workspaceId, state: state) else { return }
        ensureContainerSelectionVisible(column, context: verticalContext, state: &state)
        recoverSettledCoverage(context: verticalContext, state: &state)
    }

    private func toggleContainerHeight(
        _ column: NiriContainer,
        forwards: Bool,
        context: NiriInteractionContext,
        state: inout ViewportState
    ) {
        let contentInset = tabHeightInset(for: column)
        let currentHeight = column.currentHeightForSizing(
            workingAreaHeight: context.workingFrame.height,
            gaps: context.gaps,
            contentInset: contentInset
        )
        let nextIndex = column.nextHeightPresetIndex(
            forwards: forwards,
            currentHeight: currentHeight,
            presets: presetContainerPrimarySpans,
            availableSpan: context.workingFrame.height,
            gaps: context.gaps,
            contentInset: contentInset
        )

        let newHeight = NiriSizeChange(presetContainerPrimarySpans[nextIndex]).primarySpanSpec(
            currentPixels: currentHeight,
            axisSpan: context.workingFrame.height,
            gaps: context.gaps
        )
        applyContainerHeight(
            column,
            height: newHeight,
            context: context,
            state: &state
        )
    }

    private func toggleFullHeight(
        _ column: NiriContainer,
        context: NiriInteractionContext,
        state: inout ViewportState,
        restore: NiriFullSpanViewportRestore?
    ) {
        resolvePrimaryContainerSpans(
            in: context.workspaceId,
            workingFrame: context.workingFrame,
            gaps: context.gaps,
            orientation: .vertical
        )
        let containers = columns(in: context.workspaceId)
        let activeIndex = state.activeColumnIndex.clamped(to: 0 ... max(0, containers.count - 1))
        func activePosition(in viewport: borrowing ViewportState) -> CGFloat {
            viewport.containerPosition(
                at: activeIndex, containers: containers, gap: context.gaps, sizeKeyPath: \.settledHeight
            )
        }
        let previousActivePosition = activePosition(in: state)
        let contentInset = tabHeightInset(for: column)
        let previousHeight = column.currentHeightForSizing(
            workingAreaHeight: context.workingFrame.height,
            gaps: context.gaps,
            contentInset: contentInset
        )
        cancelInteractiveResize(for: column, in: context.workspaceId)
        let effectiveHeight = column.toggleFullHeightSpec()
        let newHeight = column.resolvedHeightPixels(
            effectiveHeight,
            availableSpan: context.workingFrame.height,
            gaps: context.gaps,
            contentInset: contentInset
        )

        guard abs(newHeight - previousHeight) > 0.001 else { return }
        column.animateHeightTo(
            newHeight: newHeight,
            clock: animationClock,
            config: context.motion.scaled(windowMovementAnimationConfig),
            displayRefreshRate: displayRefreshRate(in: context.workspaceId),
            animated: context.motion.animationsEnabled
        )

        guard isViewportAnchor(column, in: context.workspaceId, state: state) else { return }
        if let restore, restoreFullSpanViewport(restore, for: column, context: context, state: &state) {
            return
        }
        let settings = effectiveSettings(in: context.workspaceId)
        if settings.centerFocusedColumn == .always
            || (settings.alwaysCenterSingleColumn && containers.count == 1)
        {
            ensureContainerSelectionVisible(column, context: context, state: &state)
        } else {
            let currentActivePosition = activePosition(in: state)
            state.rebaseOffset(by: previousActivePosition - currentActivePosition)
        }
        recoverSettledCoverage(context: context, state: &state)
    }

    func toggleContainerPrimarySpan(
        _ column: NiriContainer,
        forwards: Bool,
        context: NiriInteractionContext,
        state: inout ViewportState,
        readySharedEdgeTokens: borrowing Set<WindowToken>? = nil
    ) {
        assertSanctionedMutation()
        guard !presetContainerPrimarySpans.isEmpty else { return }
        beginManualPrimarySpanResize(column, in: context.workspaceId, orientation: context.orientation)
        if context.orientation == .vertical {
            toggleContainerHeight(
                column,
                forwards: forwards,
                context: context,
                state: &state
            )
            return
        }

        let previousWidth = cachedWidthForResizeStart(
            column,
            in: context.workspaceId,
            workingFrame: context.workingFrame,
            gaps: context.gaps
        )

        let nextIdx = nextContainerWidthPresetIndex(
            column,
            currentPixels: previousWidth,
            forwards: forwards,
            context: context
        )

        let newWidth = NiriSizeChange(presetContainerPrimarySpans[nextIdx]).primarySpanSpec(
            currentPixels: previousWidth,
            axisSpan: context.workingFrame.width,
            gaps: context.gaps
        )

        applyColumnWidth(
            column,
            width: newWidth,
            presetIndex: nextIdx,
            context: context,
            state: &state,
            rechecksObservedWidth: true,
            readySharedEdgeTokens: readySharedEdgeTokens
        )
    }

    func setContainerPrimarySpan(
        _ column: NiriContainer,
        to span: ProportionalSize,
        presetIndex: Int?,
        context: NiriInteractionContext,
        state: inout ViewportState,
        rechecksObservedWidth: Bool = false,
        readySharedEdgeTokens: borrowing Set<WindowToken>? = nil
    ) {
        assertSanctionedMutation()
        beginManualPrimarySpanResize(column, in: context.workspaceId, orientation: context.orientation)
        switch context.orientation {
        case .horizontal:
            applyColumnWidth(
                column, width: span, presetIndex: presetIndex, context: context, state: &state,
                rechecksObservedWidth: rechecksObservedWidth, readySharedEdgeTokens: readySharedEdgeTokens
            )
        case .vertical:
            applyContainerHeight(column, height: span, context: context, state: &state)
        }
    }

    private func nextContainerWidthPresetIndex(
        _ column: NiriContainer,
        currentPixels: CGFloat,
        forwards: Bool,
        context: NiriInteractionContext
    ) -> Int {
        let presetCount = presetContainerPrimarySpans.count
        let contentInset = tabContentInset(for: column)
        func resolvedWidth(_ width: ProportionalSize) -> CGFloat {
            column.resolvedWidthPixels(
                width,
                availableSpan: context.workingFrame.width,
                gaps: context.gaps,
                contentInset: contentInset
            )
        }
        let currentTile: CGFloat
        if let singleWindowContext = singleWindowLayoutContext(in: context.workspaceId),
           singleWindowContext.container === column,
           !column.hasManualSingleWindowWidthOverride
        {
            currentTile = resolvedWidth(column.width)
        } else {
            currentTile = currentPixels
        }

        let nextIdx: Int
        if !column.isFullWidth, let currentIdx = column.presetWidthIdx,
           presetContainerPrimarySpans.indices.contains(currentIdx)
        {
            let nextStop = (currentIdx + (forwards ? 1 : presetCount - 1)) % presetCount
            nextIdx = firstDistinctPresetIndex(
                startingAt: nextStop,
                forwards: forwards,
                for: column,
                differingFrom: column.targetWidth ?? currentTile,
                context: context
            ) ?? nextStop
        } else {
            if forwards {
                nextIdx = presetContainerPrimarySpans.firstIndex { preset in
                    currentTile + 1 < resolvedWidth(preset.asProportionalSize)
                } ?? 0
            } else {
                let matchingIndex = presetContainerPrimarySpans.lastIndex { preset in
                    resolvedWidth(preset.asProportionalSize) + 1 < currentTile
                }
                nextIdx = matchingIndex ?? (presetCount - 1)
            }
        }
        return nextIdx
    }

    func setContainerPrimarySpan(
        _ column: NiriContainer,
        change: NiriSizeChange,
        context: NiriInteractionContext,
        state: inout ViewportState,
        readySharedEdgeTokens: borrowing Set<WindowToken>? = nil
    ) {
        assertSanctionedMutation()
        beginManualPrimarySpanResize(column, in: context.workspaceId, orientation: context.orientation)
        let horizontal = context.orientation == .horizontal
        let currentSpec = horizontal
            ? (column.isFullWidth ? .proportion(1) : column.width)
            : (column.isFullHeight ? .proportion(1) : column.height)
        let axisSpan = horizontal ? context.workingFrame.width : context.workingFrame.height
        let contentInset = tabPrimaryInset(for: column, orientation: context.orientation)
        let currentPixels: CGFloat
        if case .adjustProportion = change, currentSpec.isProportion {
            currentPixels = column.resolvedPrimarySpan(
                currentSpec,
                orientation: context.orientation,
                availableSpace: axisSpan,
                gaps: context.gaps,
                contentInset: contentInset,
                applyingPackingHints: false
            )
        } else if horizontal {
            currentPixels = column.resolvedWidthPixels(
                currentSpec,
                availableSpan: axisSpan,
                gaps: context.gaps,
                contentInset: contentInset
            )
        } else {
            currentPixels = column.currentHeightForSizing(
                workingAreaHeight: axisSpan,
                gaps: context.gaps,
                contentInset: contentInset
            )
        }
        let newSpan = change.primarySpanSpec(
            currentPixels: currentPixels,
            axisSpan: axisSpan,
            gaps: context.gaps
        )
        if horizontal {
            applyColumnWidth(
                column, width: newSpan, presetIndex: nil, context: context, state: &state,
                readySharedEdgeTokens: readySharedEdgeTokens
            )
        } else {
            applyContainerHeight(column, height: newSpan, context: context, state: &state)
        }
    }

    func toggleContainerFullPrimarySpan(
        _ column: NiriContainer,
        context: NiriInteractionContext,
        state: inout ViewportState,
        restoresViewport: Bool = true,
        readySharedEdgeTokens: borrowing Set<WindowToken>? = nil
    ) {
        assertSanctionedMutation()
        beginManualPrimarySpanResize(column, in: context.workspaceId, orientation: context.orientation)
        if !restoresViewport { discardFullSpanViewportRestore(in: context.workspaceId) }
        let restore = restoresViewport ? prepareFullSpanViewportRestore(for: column, context: context, state: state) :
            nil
        if context.orientation == .vertical {
            toggleFullHeight(
                column,
                context: context,
                state: &state,
                restore: restore
            )
            return
        }

        cancelInteractiveResize(for: column, in: context.workspaceId)
        let targetSpec = column.toggleFullWidthSpec()
        let targetPixels = column.resolvedWidthPixels(
            targetSpec,
            availableSpan: context.workingFrame.width,
            gaps: context.gaps,
            contentInset: tabContentInset(for: column)
        )

        column.animateWidthTo(
            newWidth: targetPixels,
            clock: animationClock,
            config: context.motion.scaled(windowMovementAnimationConfig),
            displayRefreshRate: displayRefreshRate(in: context.workspaceId),
            animated: context.motion.animationsEnabled
        )

        guard isViewportAnchor(column, in: context.workspaceId, state: state) else { return }
        if let restore,
           restoreFullSpanViewport(restore, for: column, context: context, state: &state)
        {
            return
        }
        ensureContainerSelectionVisible(column, context: context, state: &state)
        recoverSettledCoverage(
            context: context,
            state: &state,
            readySharedEdgeTokens: readySharedEdgeTokens
        )
    }
}
