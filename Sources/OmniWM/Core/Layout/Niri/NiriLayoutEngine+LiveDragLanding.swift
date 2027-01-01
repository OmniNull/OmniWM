// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension NiriLayoutEngine {
    func liveColumnLanding(
        releasedAt cursor: CGPoint? = nil,
        isAwayFromHome: Bool = false,
        strip: borrowing [LiveColumnMove.StripColumn],
        context: NiriInteractionContext
    ) -> DragLanding? {
        guard let move = liveColumnMove, move.workspaceId == context.workspaceId else { return nil }
        let isAway = isAwayFromHome || move.carry.map { $0.originalWorkspaceId != move.workspaceId } == true
        if let landing = move.landing {
            return liveStackLanding(landing, move: move, strip: strip, context: context)
        }
        if move.home == .stackSlot {
            return liveSlotLanding(isAway: isAway, move: move, strip: strip, context: context)
        }
        if let cursor, let pending = livePendingLanding(at: cursor, strip: strip, move: move, context: context) {
            return pending.returnsHome
                ? liveHomeLanding(isAway: isAway, move: move, strip: strip, context: context) : pending.landing
        }
        if let index = strip.firstIndex(where: { $0.column.isLiveDropSpace }) {
            let place = liveGapPlace(at: index, move: move, strip: strip, context: context)
            return liveLanding(at: place, over: liveRange(of: strip[index], context), move: move, context: context)
        }
        return liveHomeLanding(isAway: isAway, move: move, strip: strip, context: context)
    }

    func liveLandedSpan(
        of window: NiriWindow, in column: NiriContainer, joinedBy tabs: Int, context: NiriInteractionContext
    ) -> ClosedRange<CGFloat>? {
        let spans = liveWindowSpans(in: column, context: context)
        guard let index = spans.firstIndex(where: { $0.window === window }) else { return nil }
        guard tabs > 0, !column.isTabbed else { return spans[index].minY ... max(spans[index].minY, spans[index].maxY) }
        let count = CGFloat(spans.count + tabs)
        let height = max(0, context.secondarySpan - context.gaps * (count + 1)) / count
        let start = liveSecondaryBounds(context).lowerBound + CGFloat(index) * (height + context.gaps)
        return start ... (start + height + CGFloat(tabs) * (height + context.gaps))
    }

    private func livePendingLanding(
        at cursor: CGPoint, strip: borrowing [LiveColumnMove.StripColumn], move: LiveColumnMove,
        context: NiriInteractionContext
    ) -> (returnsHome: Bool, landing: DragLanding?)? {
        var probe = move
        guard case let .reorder(reorder) = liveStepDecision(
            .init(cursor: cursor, time: nil), strip: copy strip, move: &probe, context: context, placesPin: false
        ) else { return nil }
        guard case .openDropSpace = reorder.kind else { return (true, nil) }
        guard let target = strip.first(where: { $0.column === reorder.target }),
              let token = liveNamedWindow(in: target.column, workspaceId: move.workspaceId)
        else { return nil }
        let middle = reorder.side == .after ? target.maxX + context.gaps / 2 : target.minX - context.gaps / 2
        return (false, liveLanding(
            at: .beside(token, reorder.side.direction(in: context.orientation)),
            over: liveGapRange(around: middle, context), move: move, context: context
        ))
    }

    private func liveStackLanding(
        _ landing: LiveColumnMove.LandingSlot, move: LiveColumnMove,
        strip: borrowing [LiveColumnMove.StripColumn], context: NiriInteractionContext
    ) -> DragLanding? {
        guard let placed = strip.first(where: { $0.column.id == landing.columnId }),
              let target = findNode(by: landing.targetWindowId, in: move.workspaceId) as? NiriWindow
        else { return nil }
        return liveLanding(
            at: placed.column.isTabbed
                ? .tab(target.token) : .beside(
                    target.token,
                    Self.stackSide(above: landing.above, in: context.orientation)
                ),
            over: liveRange(of: placed, context), across: move.landedSpan, move: move, context: context
        )
    }

    private func liveSlotLanding(
        isAway: Bool, move: LiveColumnMove, strip: borrowing [LiveColumnMove.StripColumn],
        context: NiriInteractionContext
    ) -> DragLanding? {
        guard let placed = strip.first(where: { $0.column.id == move.homeColumnId }) else { return nil }
        let spans = liveWindowSpans(in: placed.column, context: context)
        guard let index = spans.firstIndex(where: { $0.window.id == move.windowId }) else { return nil }
        let isOriginal = !isAway && move.homeColumnId == move.originalSlot.columnId
            && placed.column.windowNodes.firstIndex { $0.id == move.windowId } == move.originalSlot.index
        let place: DragLanding.Place = if isOriginal || spans.count == 1 {
            .home
        } else if index > 0 {
            .beside(spans[index - 1].window.token, Self.stackSide(above: true, in: context.orientation))
        } else {
            .beside(spans[1].window.token, Self.stackSide(above: false, in: context.orientation))
        }
        return liveLanding(
            at: place, over: liveRange(of: placed, context),
            across: spans[index].minY ... max(spans[index].minY, spans[index].maxY), move: move, context: context
        )
    }

    private func liveHomeLanding(
        isAway: Bool, move: LiveColumnMove, strip: borrowing [LiveColumnMove.StripColumn],
        context: NiriInteractionContext
    ) -> DragLanding? {
        guard let index = strip.firstIndex(where: { $0.column.id == move.homeColumnId }) else { return nil }
        let place = !isAway && move.homeColumnId == move.originalSlot.columnId
            ? .home : liveGapPlace(at: index, move: move, strip: strip, context: context)
        if let single = singleWindowLayoutContext(in: move.workspaceId) {
            return DragLanding(
                token: move.windowToken, workspaceId: move.workspaceId, place: place,
                frame: resolvedSingleWindowRect(
                    for: single, in: context.workingFrame, scale: displayScale(in: move.workspaceId),
                    gaps: LayoutGaps(horizontal: context.gaps, vertical: context.gaps),
                    orientation: context.orientation
                )
            )
        }
        return liveLanding(at: place, over: liveRange(of: strip[index], context), move: move, context: context)
    }

    private func liveRange(
        of placed: borrowing LiveColumnMove.StripColumn, _ context: NiriInteractionContext
    ) -> ClosedRange<CGFloat> {
        guard placed.width < MoveConfiguration.liveGapMarkWidth else { return placed.minX ... placed.maxX }
        return liveGapRange(around: placed.midX, context)
    }

    private func liveGapRange(around middle: CGFloat, _ context: NiriInteractionContext) -> ClosedRange<CGFloat> {
        let half = max(context.gaps, MoveConfiguration.liveGapMarkWidth) / 2
        return (middle - half) ... (middle + half)
    }

    private func liveGapPlace(
        at index: Int, move: LiveColumnMove, strip: borrowing [LiveColumnMove.StripColumn],
        context: NiriInteractionContext
    ) -> DragLanding.Place {
        let before = liveNeighbour(from: index, step: -1, move: move, strip: strip)
        let after = liveNeighbour(from: index, step: 1, move: move, strip: strip)
        let isBeforeNamed = if let locked = move.lockedTarget?.columnId, locked == before?.placed.column.id {
            true
        } else if let locked = move.lockedTarget?.columnId, locked == after?.placed.column.id {
            false
        } else {
            before.map { $0.placed.maxX > context.primaryOrigin } ?? false
        }
        if let before, isBeforeNamed || after == nil {
            return .beside(before.token, LiveColumnMove.Side.after.direction(in: context.orientation))
        }
        return after.map { .beside($0.token, LiveColumnMove.Side.before.direction(in: context.orientation)) }
            ?? .workspace
    }

    private func liveNeighbour(
        from index: Int, step: Int, move: LiveColumnMove, strip: borrowing [LiveColumnMove.StripColumn]
    ) -> (token: WindowToken, placed: LiveColumnMove.StripColumn)? {
        var next = index + step
        while strip.indices.contains(next) {
            let placed = strip[next]
            if !placed.column.isLiveDropSpace, placed.column.id != move.homeColumnId,
               let token = liveNamedWindow(in: placed.column, workspaceId: move.workspaceId)
            { return (token, placed) }
            next += step
        }
        return nil
    }

    private func liveNamedWindow(in column: NiriContainer, workspaceId: WorkspaceDescriptor.ID) -> WindowToken? {
        projectedActiveWindow(in: column, workspaceId: workspaceId)?.token
    }

    private func liveLanding(
        at place: DragLanding.Place, over primary: ClosedRange<CGFloat>, across secondary: ClosedRange<CGFloat>? = nil,
        move: LiveColumnMove, context: NiriInteractionContext
    ) -> DragLanding {
        let secondary = secondary ?? liveSecondaryBounds(context)
        let origin = context.point(primary: primary.lowerBound, secondary: secondary.lowerBound)
        let end = context.point(primary: primary.upperBound, secondary: secondary.upperBound)
        return DragLanding(
            token: move.windowToken, workspaceId: move.workspaceId, place: place,
            frame: CGRect(x: origin.x, y: origin.y, width: end.x - origin.x, height: end.y - origin.y)
                .intersection(context.workingFrame)
        )
    }

    private func liveSecondaryBounds(_ context: NiriInteractionContext) -> ClosedRange<CGFloat> {
        let start = context.secondaryCoordinate(of: context.workingFrame.origin) + context.gaps
        return start ... max(start, start + context.secondarySpan - 2 * context.gaps)
    }

    private static func stackSide(above: Bool, in orientation: Monitor.Orientation) -> Direction {
        orientation == .horizontal ? (above ? .up : .down) : (above ? .right : .left)
    }
}

extension LiveColumnMove.Side {
    func direction(in orientation: Monitor.Orientation) -> Direction {
        switch orientation {
        case .horizontal: self == .after ? .right : .left
        case .vertical: self == .after ? .up : .down
        }
    }
}
