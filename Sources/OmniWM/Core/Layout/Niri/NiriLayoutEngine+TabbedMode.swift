// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension NiriLayoutEngine {
    func updateTabIndicator(width: CGFloat, edge: TabRailPosition, motion: MotionSnapshot) {
        assertSanctionedMutation()
        guard renderStyle.tabIndicatorWidth != width || renderStyle.tabIndicatorEdge != edge else { return }
        let previousHeightInset = renderStyle.tabIndicatorEdge == .top ? renderStyle.tabIndicatorWidth : 0
        renderStyle.tabIndicatorWidth = width
        renderStyle.tabIndicatorEdge = edge
        let heightInset = edge == .top ? width : 0

        for (workspaceId, state) in states {
            for column in state.root.columns where column.isTabbed {
                cancelResizeForDisplayChange(column)
                reclampTabbedSpan(column, axis: .width, in: workspaceId, motion: motion)
                if heightInset != previousHeightInset {
                    reclampTabbedSpan(column, axis: .height, in: workspaceId, motion: motion)
                }
            }
        }
    }

    private enum TabbedSpanAxis {
        case width
        case height
    }

    private func reclampTabbedSpan(
        _ column: NiriContainer,
        axis: TabbedSpanAxis,
        in workspaceId: WorkspaceDescriptor.ID,
        motion: MotionSnapshot
    ) {
        let previous = axis == .width ? column.cachedWidth : column.cachedHeight
        var cacheChanged = false
        if previous > 0 {
            let clamped = clampedTabbedSpan(previous, of: column, axis: axis)
            cacheChanged = clamped != previous
            switch axis {
            case .width: column.cachedWidth = clamped
            case .height: column.cachedHeight = clamped
            }
        }
        guard let target = axis == .width ? column.targetWidth : column.targetHeight else { return }
        let clampedTarget = clampedTabbedSpan(target, of: column, axis: axis)
        guard clampedTarget != target || cacheChanged else { return }
        animateTabbedSpan(column, axis: axis, to: clampedTarget, in: workspaceId, motion: motion)
    }

    @discardableResult
    func toggleColumnTabbed(
        _ column: NiriContainer,
        in workspaceId: WorkspaceDescriptor.ID,
        motion: MotionSnapshot,
        orientation: Monitor.Orientation,
        animateWindowMovement: Bool = true
    ) -> Bool {
        assertSanctionedMutation()
        let newMode: ColumnDisplay = column.displayMode == .normal ? .tabbed : .normal
        return setColumnDisplay(
            newMode,
            for: column,
            in: workspaceId,
            motion: motion,
            orientation: orientation,
            animateWindowMovement: animateWindowMovement
        )
    }

    @discardableResult
    func setColumnDisplay(
        _ mode: ColumnDisplay,
        for column: NiriContainer,
        in workspaceId: WorkspaceDescriptor.ID,
        motion: MotionSnapshot,
        orientation: Monitor.Orientation,
        gaps: CGFloat = 0,
        animateWindowMovement: Bool = true
    ) -> Bool {
        guard column.displayMode != mode else { return false }

        cancelResizeForDisplayChange(column)

        let windows = projectedWindows(in: column, workspaceId: workspaceId)
        guard !windows.isEmpty else {
            column.displayMode = mode
            return true
        }

        let prevOrigin = projectedTilesOrigin(
            displayMode: column.displayMode,
            visibleWindowCount: windows.count
        )

        column.displayMode = mode
        let newOrigin = projectedTilesOrigin(
            displayMode: column.displayMode,
            visibleWindowCount: windows.count
        )
        let originDelta = CGPoint(x: prevOrigin.x - newOrigin.x, y: prevOrigin.y - newOrigin.y)

        if windows.count > 1, motion.animationsEnabled, animateWindowMovement {
            let tileOffsets = projectedSecondaryOffsets(
                for: windows,
                effectiveTabbed: false,
                gaps: gaps,
                orientation: orientation
            )

            for (idx, window) in windows.enumerated() {
                let delta = tabTransitionDelta(
                    tileOffset: idx < tileOffsets.count ? tileOffsets[idx] : 0,
                    prevOrigin: prevOrigin, originDelta: originDelta, mode: mode, orientation: orientation
                )
                if delta.x != 0 || delta.y != 0 {
                    window.animateMoveFrom(
                        displacement: delta,
                        clock: animationClock,
                        config: motion.scaled(windowMovementAnimationConfig),
                        displayRefreshRate: displayRefreshRate(in: workspaceId),
                        animated: motion.animationsEnabled
                    )
                }
            }
        } else if !motion.animationsEnabled {
            for window in windows where window.hasMoveAnimationsRunning {
                window.stopMoveAnimations()
            }
        }

        clampSettledTabbedSpan(column, axis: .width, in: workspaceId, motion: motion)
        if renderStyle.tabIndicatorEdge == .top {
            clampSettledTabbedSpan(column, axis: .height, in: workspaceId, motion: motion)
        }
        updateTabbedColumnVisibility(column: column)

        return true
    }

    private func tabTransitionDelta(
        tileOffset: CGFloat, prevOrigin: CGPoint, originDelta: CGPoint,
        mode: ColumnDisplay, orientation: Monitor.Orientation
    ) -> CGPoint {
        let previousSecondaryOrigin = switch orientation {
        case .horizontal: prevOrigin.y
        case .vertical: prevOrigin.x
        }
        var secondaryDelta = tileOffset
        secondaryDelta -= previousSecondaryOrigin

        if mode == .normal {
            secondaryDelta *= -1
        }

        return switch orientation {
        case .horizontal:
            CGPoint(x: originDelta.x, y: originDelta.y + secondaryDelta)
        case .vertical:
            CGPoint(x: originDelta.x + secondaryDelta, y: originDelta.y)
        }
    }

    private func cancelResizeForDisplayChange(_ column: NiriContainer) {
        if let resize = interactiveResize,
           let resizeWindow = findNode(by: resize.windowId, in: resize.workspaceId) as? NiriWindow,
           let resizeColumn = findColumn(containing: resizeWindow, in: resize.workspaceId),
           resizeColumn.id == column.id
        {
            clearInteractiveResize()
        }
    }

    private func clampSettledTabbedSpan(
        _ column: NiriContainer,
        axis: TabbedSpanAxis,
        in workspaceId: WorkspaceDescriptor.ID,
        motion: MotionSnapshot
    ) {
        let current = axis == .width ? column.settledWidth : column.settledHeight
        guard current > 0 else { return }
        let clamped = clampedTabbedSpan(current, of: column, axis: axis)
        guard clamped != current else { return }
        animateTabbedSpan(column, axis: axis, to: clamped, in: workspaceId, motion: motion)
    }

    private func clampedTabbedSpan(_ span: CGFloat, of column: NiriContainer, axis: TabbedSpanAxis) -> CGFloat {
        switch axis {
        case .width: column.clampedToWidthBounds(span, contentInset: tabContentInset(for: column))
        case .height: column.clampedToHeightBounds(span, contentInset: tabHeightInset(for: column))
        }
    }

    private func animateTabbedSpan(
        _ column: NiriContainer,
        axis: TabbedSpanAxis,
        to span: CGFloat,
        in workspaceId: WorkspaceDescriptor.ID,
        motion: MotionSnapshot
    ) {
        let config = motion.scaled(windowMovementAnimationConfig)
        let refreshRate = displayRefreshRate(in: workspaceId)
        switch axis {
        case .width:
            column.animateWidthTo(
                newWidth: span, clock: animationClock, config: config,
                displayRefreshRate: refreshRate, animated: motion.animationsEnabled
            )
        case .height:
            column.animateHeightTo(
                newHeight: span, clock: animationClock, config: config,
                displayRefreshRate: refreshRate, animated: motion.animationsEnabled
            )
        }
    }

    func hasMultipleProjectedWindows(
        _ column: NiriContainer,
        in workspaceId: WorkspaceDescriptor.ID,
        excluding excluded: borrowing Set<WindowToken>
    ) -> Bool {
        var found = false
        let windows = column.windowNodes
        let members = windows.span
        for index in members.indices {
            let token = members[index].token
            if excluded.contains(token) || isLiveHeldTab(token, in: workspaceId) { continue }
            if found { return true }
            found = true
        }
        return false
    }

    func updateTabbedColumnVisibility(column: NiriContainer) {
        assertSanctionedMutation()
        let windows = column.windowNodes
        guard !windows.isEmpty else { return }

        column.clampActiveTileIdx()

        if column.displayMode == .tabbed {
            for (idx, window) in windows.enumerated() {
                let isActive = idx == column.activeTileIdx
                window.isHiddenInTabbedMode = !isActive
            }
        } else {
            for window in windows {
                window.isHiddenInTabbedMode = false
            }
        }
    }
}
