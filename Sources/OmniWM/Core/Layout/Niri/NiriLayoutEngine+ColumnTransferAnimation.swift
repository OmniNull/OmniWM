// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import QuartzCore

extension NiriLayoutEngine {
    struct WindowTransferAnimationSample {
        let source: ColumnRenderPosition
        let sampling: ColumnRenderSampling

        init(
            source: ColumnRenderPosition,
            geometry: NiriProjectedGeometrySnapshot,
            time: TimeInterval,
            context: NiriInteractionContext
        ) {
            self.source = source
            sampling = ColumnRenderSampling(geometry: geometry, time: time, context: context)
        }
    }

    func animateConsumedWindow(
        _ window: NiriWindow,
        from source: NiriContainer,
        target: (column: NiriContainer, fallbackIndex: Int),
        sample: WindowTransferAnimationSample,
        state: ViewportState
    ) {
        let context = sample.sampling.context
        let columns = columns(in: context.workspaceId)
        let index = columnIndex(of: target.column, in: context.workspaceId) ?? target.fallbackIndex
        let destination = sampleColumnPosition(
            in: (target.column, index), columns: columns, state: state, sampling: sample.sampling
        )
        animateTransferredWindow(window, from: sample.source, to: destination, context: context)
        coordinateTransfer(window, source: source, target: target.column, sample: sample, entering: true)
    }

    func animateExpelledWindow(
        _ window: NiriWindow,
        from source: NiriContainer,
        into column: NiriContainer,
        sample: WindowTransferAnimationSample,
        state: ViewportState
    ) {
        let context = sample.sampling.context
        let columns = columns(in: context.workspaceId)
        guard let index = columnIndex(of: column, in: context.workspaceId) else { return }
        let destination = sampleColumnPosition(
            in: (column, index), columns: columns, state: state, sampling: sample.sampling
        )
        animateTransferredWindow(window, from: sample.source, to: destination, context: context)
        coordinateTransfer(window, source: source, target: column, sample: sample, entering: false)
    }

    private func coordinateTransfer(
        _ window: NiriWindow,
        source: NiriContainer,
        target: NiriContainer,
        sample: WindowTransferAnimationSample,
        entering: Bool
    ) {
        let context = sample.sampling.context
        guard context.motion.animationsEnabled else { return }
        let start = sample.sampling.time
        let primary = context.orientation == .horizontal
            ? window.moveXAnimation?.transferTiming(since: start)
            : window.moveYAnimation?.transferTiming(since: start)
        let timing = primary
            ?? source.moveAnimation?.transferTiming(since: start)
            ?? target.moveAnimation?.transferTiming(since: start)
            ?? SpringAnimation.UnitDecay(startTime: start, config: context.motion.scaled(windowMovementAnimationConfig))

        let columns = sample.sampling.geometry.columns
        var sourceIndex: Int?
        var targetIndex: Int?
        for i in columns.indices {
            if columns[i].projectedColumn.column === source { sourceIndex = i }
            if columns[i].projectedColumn.column === target { targetIndex = i }
        }
        let (curve, crossing) = entering ? (CGFloat(1), nil) : expelCurve(
            for: window, columns: columns, from: sourceIndex, to: targetIndex, context: context
        )
        if let sourceIndex {
            beginTransferResize(
                in: columns[sourceIndex].projectedColumn.windows,
                timing: timing,
                curve: entering ? -1 : curve,
                orientation: context.orientation, crossing: crossing
            )
        }
        if let targetIndex {
            beginTransferResize(
                in: columns[targetIndex].projectedColumn.windows,
                timing: timing,
                curve: curve,
                orientation: context.orientation, crossing: crossing
            )
        }
    }

    private func expelCurve(
        for window: NiriWindow,
        columns: [NiriProjectedColumnGeometry],
        from source: Int?,
        to target: Int?,
        context: NiriInteractionContext
    ) -> (CGFloat, NiriWindow.TransferCrossing?) {
        guard let source, let target, let previous = window.renderedFrame,
              let peer = columns[source].projectedColumn.windows.first,
              let sibling = peer.renderedFrame else { return (-1, nil) }
        let start = context.primaryStart(of: previous) - context.primaryStart(of: sibling)
        guard start != 0 else { return (-1, nil) }
        let end = columns[target].primaryPosition - columns[source].primaryPosition
        let distance = abs(start) + abs(end)
        guard start * end < 0, columns[source].projectedColumn.windows.count == 1,
              let movedFrame = window.frame, let peerFrame = peer.frame,
              context.primaryStart(of: movedFrame) == context.primaryStart(of: peerFrame)
        else { return ((abs(start) - abs(end)) / distance, nil) }
        let first = columns[source].projectedColumn.durableIndex
        let second = columns[target].projectedColumn.durableIndex
        let crossing = NiriWindow.TransferCrossing(
            leadingIndex: min(first, second), trailingIndex: max(first, second),
            distance: distance, turn: abs(end) / distance
        )
        return (0, crossing)
    }

    func synchronizeCrossing(
        _ crossing: NiriWindow.TransferCrossing,
        in workspace: WorkspaceDescriptor.ID,
        config: SpringConfig,
        at time: TimeInterval
    ) {
        crossing.synchronize(in: columns(in: workspace), config: config, at: time)
    }

    private func beginTransferResize(
        in members: [NiriWindow],
        timing: SpringAnimation.UnitDecay,
        curve: CGFloat,
        orientation: Monitor.Orientation,
        crossing: NiriWindow.TransferCrossing?
    ) {
        for i in members.indices {
            members[i].beginTransferResize(timing: timing, curve: curve, orientation: orientation, crossing: crossing)
        }
    }

    func animateInsertedColumn(
        _ column: NiriContainer,
        snapshot: ColumnMutationSnapshot,
        context: NiriInteractionContext,
        state: ViewportState
    ) {
        if !snapshot.hasProjectionExclusions,
           let index = columnIndex(of: column, in: context.workspaceId)
        {
            animateColumnsForAddition(columnIndex: index, context: context.columnTransferContext, state: state)
        }
    }
}

extension NiriInteractionContext {
    var columnTransferContext: Self {
        guard predictsVerticalTransfer else { return self }
        return Self(
            workspaceId: workspaceId, motion: .disabled, workingFrame: workingFrame, gaps: gaps,
            orientation: orientation
        )
    }
}

extension NiriWindow.TransferCrossing {
    @inline(never)
    fileprivate func synchronize(in columns: borrowing [NiriContainer], config: SpringConfig, at time: TimeInterval) {
        guard columns.indices.contains(trailingIndex) else { return }
        let columnVelocity = (columns[leadingIndex].moveAnimation?.speed(at: time) ?? 0)
            - (columns[trailingIndex].moveAnimation?.speed(at: time) ?? 0)
        synchronize(
            leading: columns[leadingIndex].windowNodes, trailing: columns[trailingIndex].windowNodes,
            columnVelocity: columnVelocity, config: config, at: time
        )
    }

    @inline(never)
    private func synchronize(
        leading: borrowing [NiriWindow],
        trailing: borrowing [NiriWindow],
        columnVelocity: CGFloat,
        config: SpringConfig,
        at time: TimeInterval
    ) {
        guard let first = leading.firstIndex(where: { $0.transferResize?.crossing != nil }),
              let second = trailing.firstIndex(where: { $0.transferResize?.crossing != nil }) else { return }
        synchronize(
            leading: leading[first], trailing: trailing[second], columnVelocity: columnVelocity,
            config: config, at: time
        )
    }

    private func synchronize(
        leading: NiriWindow,
        trailing: NiriWindow,
        columnVelocity: CGFloat,
        config: SpringConfig,
        at time: TimeInterval
    ) {
        guard let start = leading.transferResize?.timing.startTime,
              start == trailing.transferResize?.timing.startTime else { return }
        let relative = columnVelocity + leading.transferSpeed(at: time) - trailing.transferSpeed(at: time)
        let timing = SpringAnimation.UnitDecay(startTime: time, config: config, initialVelocity: relative / distance)
        leading.updateCrossingTiming(timing)
        trailing.updateCrossingTiming(timing)
    }
}

extension NiriWindow {
    fileprivate func transferSpeed(at time: TimeInterval) -> CGFloat {
        if transferResize?.orientation == .horizontal {
            return moveXAnimation?.speed(at: time) ?? 0
        }
        return moveYAnimation?.speed(at: time) ?? 0
    }
}

extension MoveAnimation {
    fileprivate func speed(at time: TimeInterval) -> CGFloat {
        fromOffset * currentVelocity(at: time)
    }

    fileprivate func transferTiming(since start: TimeInterval) -> SpringAnimation.UnitDecay? {
        guard animation.startTime >= start else { return nil }
        return SpringAnimation.UnitDecay(animation)
    }
}
