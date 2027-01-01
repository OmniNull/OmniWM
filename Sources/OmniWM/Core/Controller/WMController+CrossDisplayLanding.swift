// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension WMController {
    func crossDisplayLanding(for drop: CrossDisplayDrop) -> DragLanding? {
        guard let plan = crossDisplayDropPlan(for: drop, sourceColumn: restoredColumn(for: drop)) else {
            guard case let .swap(target) = drop.placement,
                  isCrossDisplayTransferable(drop.sourceToken, in: drop.sourceWorkspaceId),
                  isCrossDisplayTransferable(target, in: drop.workspaceId)
            else { return nil }
            return DragLanding(
                token: drop.sourceToken, workspaceId: drop.workspaceId,
                place: .swap(target), frame: .zero, refusal: .cannotSwap
            )
        }

        return landing(of: plan)
    }

    func landing(of plan: borrowing CrossDisplayDropPlan) -> DragLanding? {
        landing(for: plan.drop, operation: plan.operation, target: plan.targetLayout)
    }

    private func restoredColumn(for drop: borrowing CrossDisplayDrop) -> NiriContainer? {
        guard case .swap = drop.placement, let engine = niriEngine,
              engine.liveColumnMove?.windowToken == drop.sourceToken,
              engine.liveColumnMove?.workspaceId == drop.sourceWorkspaceId,
              let id = engine.liveColumnMove?.originalSlot.columnId else { return nil }
        return engine.liveColumn(withId: id, in: drop.sourceWorkspaceId)
    }

    private func landing(
        for drop: borrowing CrossDisplayDrop,
        operation: consuming CrossDisplayDropPlan.Operation,
        target layout: ActiveLayoutKind
    ) -> DragLanding? {
        let place: DragLanding.Place
        var frame = drop.previewFrame
        switch operation {
        case let .swap(partner):
            place = .swap(partner.activeToken)
        case let .move(.niriStack(target, after)):
            guard let engine = niriEngine, let window = engine.findNode(for: target, in: drop.workspaceId),
                  let column = engine.findColumn(containing: window, in: drop.workspaceId) else { return nil }
            if column.isTabbed {
                place = .tab(target)
                frame = window.renderedFrame ?? window.frame ?? frame
            } else {
                let horizontal = settings.monitors.effectiveOrientation(for: drop.monitor) == .horizontal
                place = .beside(target, horizontal ? (after ? .up : .down) : (after ? .right : .left))
            }
        case let .move(.niriNewColumn(index)):
            guard let column = columnLanding(at: index, for: drop) else { return nil }
            place = column
        case let .move(.dwindleBeside(target, direction)):
            place = .beside(target, direction)
        case let .move(.dwindleGroup(target, _)):
            place = .tab(target)
        case let .move(.dwindleEdge(direction)):
            place = .side(direction)
        case let .move(.dwindleSplitBoundary(split)):
            guard let splitPlace = dwindleEngine?.splitLandingPlace(split, in: drop.workspaceId) else { return nil }
            place = splitPlace
        case .move(.workspace):
            return workspaceLanding(for: drop, layout: layout)
        case .move(.swap):
            return nil
        }

        return DragLanding(
            token: drop.sourceToken, workspaceId: drop.workspaceId,
            place: place, frame: frame.intersection(drop.monitor.frame)
        )
    }

    private func workspaceLanding(for drop: borrowing CrossDisplayDrop, layout: ActiveLayoutKind) -> DragLanding? {
        let orientation = settings.monitors.effectiveOrientation(for: drop.monitor)
        if case let .niriStack(target, _) = drop.placement {
            guard isCrossDisplayTransferable(target, in: drop.workspaceId) else { return nil }
            return DragLanding(
                token: drop.sourceToken, workspaceId: drop.workspaceId,
                place: .last(orientation), frame: .zero, refusal: .stackIsFull
            )
        }
        let occupied = switch layout {
        case .niri: niriEngine?.hasProjectedColumns(in: drop.workspaceId) == true
        case .dwindle: dwindleEngine?.visibleTiles(in: drop.workspaceId).any == true
        }
        return DragLanding(
            token: drop.sourceToken, workspaceId: drop.workspaceId,
            place: occupied && layout == .niri ? .last(orientation) : .workspace,
            frame: occupied ? .zero : drop.previewFrame.intersection(drop.monitor.frame)
        )
    }

    private func columnLanding(at index: Int, for drop: borrowing CrossDisplayDrop) -> DragLanding.Place? {
        guard let engine = niriEngine else { return nil }
        let columns = engine.projectedColumns(in: drop.workspaceId)
        let next = columns.firstIndex { $0.durableIndex >= index } ?? columns.endIndex
        let before = next > columns.startIndex ? engine.projectedActiveWindow(in: columns[next - 1]) : nil
        let after = next < columns.endIndex ? engine.projectedActiveWindow(in: columns[next]) : nil
        let horizontal = settings.monitors.effectiveOrientation(for: drop.monitor) == .horizontal
        if let before, let after { return .between(before.token, after.token) }
        if let before { return .beside(before.token, horizontal ? .right : .up) }
        if let after { return .beside(after.token, horizontal ? .left : .down) }
        return nil
    }
}
