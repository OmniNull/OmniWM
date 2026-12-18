// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension NiriLayoutHandler {
    func consumeOrExpelWindow(direction: Direction) -> Bool {
        guard let handle = selectedWindowHandleInActiveWorkspace() else { return false }
        return commitNormalStructuralMutation(consumeOrExpelWindow(handle: handle, direction: direction))
    }

    func consumeOrExpelWindow(
        handle: WindowHandle,
        direction: Direction
    ) -> StructuralMutationOutcome {
        guard direction == .left || direction == .right else { return .unchanged }
        return performStructuralMutation(handle: handle) { ctx, state in
            let movement: Direction = ctx.orientation == .horizontal ? direction : (direction == .left ? .down : .up)
            return performWindowMove(in: ctx, direction: movement, state: &state, explicitTransfer: true)
        }
    }

    func consumeWindowIntoColumn() -> Bool {
        guard let handle = selectedWindowHandleInActiveWorkspace() else { return false }
        return commitNormalStructuralMutation(consumeWindowIntoColumn(containing: handle))
    }

    func consumeWindowIntoColumn(containing handle: WindowHandle) -> StructuralMutationOutcome {
        performStructuralMutation(handle: handle) { ctx, state in
            guard let column = ctx.engine.findColumn(containing: ctx.windowNode, in: ctx.wsId) else {
                return nil
            }
            let projectedColumns = ctx.engine.projectedColumns(in: ctx.wsId)
            guard let projectedIndex = projectedColumns.firstIndex(where: { $0.column === column }),
                  projectedColumns.indices.contains(projectedIndex + 1),
                  let movedToken = projectedColumns[projectedIndex + 1].windows.last?.token
            else { return nil }
            let oldFrames = ctx.captureTransferFrames()
            switch ctx.engine.consumeWindowIntoColumn(
                focusedColumn: column,
                context: .init(
                    workspaceId: ctx.wsId,
                    motion: ctx.motion,
                    workingFrame: ctx.workingFrame,
                    gaps: ctx.gaps,
                    orientation: ctx.orientation
                ),
                state: &state
            ) {
            case .changed:
                ctx.prepareTransferAnimation(state: state, oldFrames: oldFrames)
                return NiriStructuralMutation(operation: .windowConsumedOrExpelled(token: movedToken))
            case let .lacksRoom(neighbor):
                return swapColumn(withColumnAt: neighbor, in: ctx, state: &state)
            case .unchanged:
                return nil
            }
        }
    }

    func swapColumn(
        withColumnAt neighbor: Int,
        in ctx: NiriOperationContext,
        state: inout ViewportState
    ) -> NiriStructuralMutation? {
        guard let column = ctx.engine.findColumn(containing: ctx.windowNode, in: ctx.wsId) else { return nil }
        let swapped = ctx.engine.swapColumn(
            column,
            withColumnAt: neighbor,
            context: ctx.interactionContext(motion: ctx.motion),
            state: &state
        )
        pendingColumnMessage = PendingColumnMessage(
            message: .stackRefused(swapped: swapped, columnId: column.id),
            workspaceId: ctx.wsId,
            userActionCount: ctx.controller.userActionCount,
            trigger: .layout(ctx.monitor.id)
        )
        guard swapped else {
            followColumnMessage(in: ctx.wsId)
            return nil
        }
        return NiriStructuralMutation(operation: .columnMoved)
    }

    func expelWindowFromColumn() -> Bool {
        guard let handle = selectedWindowHandleInActiveWorkspace() else { return false }
        return commitNormalStructuralMutation(expelWindowFromColumn(containing: handle))
    }

    func expelWindowFromColumn(containing handle: WindowHandle) -> StructuralMutationOutcome {
        performStructuralMutation(handle: handle) { ctx, state in
            guard let column = ctx.engine.findColumn(containing: ctx.windowNode, in: ctx.wsId) else {
                return nil
            }
            let visible = ctx.engine.projectedWindows(in: column, workspaceId: ctx.wsId)
            guard visible.count > 1, let movedToken = visible.first?.token else { return nil }
            let oldFrames = ctx.captureTransferFrames()
            guard ctx.engine.expelWindowFromColumn(
                focusedColumn: column, context: ctx.interactionContext(motion: ctx.motion), state: &state
            ) else { return nil }
            ctx.prepareTransferAnimation(state: state, oldFrames: oldFrames)
            return NiriStructuralMutation(
                operation: .windowConsumedOrExpelled(token: movedToken)
            )
        }
    }

    func moveColumn(direction: Direction) {
        guard let handle = selectedWindowHandleInActiveWorkspace() else { return }
        commitNormalStructuralMutation(moveColumn(containing: handle, direction: direction))
    }

    func moveColumn(
        containing handle: WindowHandle,
        direction: Direction
    ) -> StructuralMutationOutcome {
        moveColumn(containing: handle, target: .direction(direction))
    }

    func moveColumnToFirst() {
        guard let handle = selectedWindowHandleInActiveWorkspace() else { return }
        commitNormalStructuralMutation(moveColumnToFirst(containing: handle))
    }

    func moveColumnToFirst(containing handle: WindowHandle) -> StructuralMutationOutcome {
        moveColumn(containing: handle, target: .first)
    }

    func moveColumnToLast() {
        guard let handle = selectedWindowHandleInActiveWorkspace() else { return }
        commitNormalStructuralMutation(moveColumnToLast(containing: handle))
    }

    func moveColumnToLast(containing handle: WindowHandle) -> StructuralMutationOutcome {
        moveColumn(containing: handle, target: .last)
    }

    func moveColumn(toOneBasedIndex index: Int) {
        guard let handle = selectedWindowHandleInActiveWorkspace() else { return }
        commitNormalStructuralMutation(moveColumn(containing: handle, toOneBasedIndex: index))
    }

    func moveColumnToIndex(_ index: Int) {
        moveColumn(toOneBasedIndex: index)
    }

    func moveColumn(
        containing handle: WindowHandle,
        toOneBasedIndex index: Int
    ) -> StructuralMutationOutcome {
        moveColumn(containing: handle, target: .index(index))
    }

    func moveColumn(
        containing handle: WindowHandle,
        target: NiriColumnMoveTarget,
        preservingViewport: Bool = false
    ) -> StructuralMutationOutcome {
        performStructuralMutation(handle: handle, preservesViewport: preservingViewport) { ctx, state in
            guard let column = ctx.engine.findColumn(containing: ctx.windowNode, in: ctx.wsId) else { return nil }
            let oldFrames = ctx.engine.captureWindowFrames(in: ctx.wsId)
            guard ctx.engine.moveColumn(
                column,
                target: target,
                context: ctx.interactionContext(motion: ctx.motion),
                state: &state,
                preservingViewport: preservingViewport
            ) else { return nil }
            ctx.prepareCapturedAnimation(oldFrames: oldFrames)
            return NiriStructuralMutation(operation: .columnMoved)
        }
    }

    func moveOverviewColumn(
        containing handle: WindowHandle,
        target: NiriColumnMoveTarget
    ) -> StructuralMutationOutcome {
        guard let controller, let engine = controller.niriEngine,
              let workspaceId = controller.workspaceManager.workspace(for: handle.id),
              let node = engine.findNode(for: handle, in: workspaceId),
              let column = engine.column(of: node),
              let columnIndex = engine.columnIndex(of: column, in: workspaceId)
        else { return .unchanged }

        let activeIndex = controller.workspaceManager.niriViewportState(for: workspaceId).activeColumnIndex
        let movesBackgroundColumn = activeIndex != columnIndex
        return moveColumn(
            containing: handle, target: target,
            preservingViewport: movesBackgroundColumn || preservedOverviewViewports.contains(workspaceId)
        )
    }

    func moveColumnPreservingFocus(
        containing handle: WindowHandle,
        target: NiriColumnMoveTarget
    ) -> Bool {
        var moved = false
        withNiriWindowContext(.window(handle)) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return }
            moved = moveColumnPreservingFocus(column, target: target, engine: engine, context: context, state: &state)
        }
        return moved
    }

    func placeWindowInOwnColumn(containing handle: WindowHandle, at slot: Int) -> Bool {
        guard let controller,
              let workspaceId = controller.workspaceManager.entry(for: handle.id)?.workspaceId,
              let engine = controller.niriEngine,
              let windowNode = engine.findNode(for: handle, in: workspaceId),
              let ctx = operationContext(
                  controller: controller, engine: engine, workspaceId: workspaceId, windowNode: windowNode
              )
        else { return false }
        return controller.workspaceManager.withNiriViewportState(for: workspaceId) { state in
            _ = engine.reconcileProjectedSelection(state: &state, in: workspaceId)
            guard let column = engine.findColumn(containing: windowNode, in: workspaceId) else { return false }
            let context = ctx.interactionContext(motion: ctx.motion)
            guard column.windowNodes.count > 1 else {
                return moveColumnPreservingFocus(
                    column, target: .index(slot), engine: engine, context: context, state: &state
                )
            }
            let oldFrames = ctx.captureTransferFrames()
            guard engine.expelWindow(windowNode, toProjectedPosition: slot - 1, context: context, state: &state)
            else { return false }
            ctx.prepareTransferAnimation(state: state, oldFrames: oldFrames)
            recordLayoutOperation(.windowConsumedOrExpelled(token: handle.id), in: workspaceId)
            requestLayoutCommandRelayout(in: workspaceId)
            startScrollAnimationIfNeeded(for: workspaceId, state: state, engine: engine)
            return true
        }
    }

    private func moveColumnPreservingFocus(
        _ column: NiriContainer,
        target: NiriColumnMoveTarget,
        engine: NiriLayoutEngine,
        context: NiriInteractionContext,
        state: inout ViewportState
    ) -> Bool {
        let workspaceId = context.workspaceId
        let focusedColumn = state.selectedNodeId
            .flatMap { engine.findNode(by: $0, in: workspaceId) }
            .flatMap(engine.column(of:))
        let oldFrames = engine.captureWindowFrames(in: workspaceId)
        let didMove = if let focusedColumn {
            engine.moveColumnPreservingFocus(
                column,
                target: target,
                focused: focusedColumn,
                context: context,
                state: &state
            )
        } else {
            engine.moveColumn(column, target: target, context: context, state: &state)
        }
        guard didMove else { return false }
        _ = engine.triggerMoveAnimations(
            in: workspaceId,
            oldFrames: oldFrames,
            newFrames: engine.captureWindowFrames(in: workspaceId),
            motion: context.motion
        )
        recordLayoutOperation(.columnMoved, in: workspaceId)
        requestLayoutCommandRelayout(in: workspaceId)
        startScrollAnimationIfNeeded(for: workspaceId, state: state, engine: engine)
        return true
    }

    @discardableResult
    func toggleColumnTabbed(target: WindowTarget) -> Bool {
        guard let controller else { return false }
        var toggled = false
        withNiriWindowContext(target) { engine, windowNode, context, _ in
            let workspaceId = context.workspaceId
            guard let column = engine.column(of: windowNode) else { return }
            let previousPlaces = context.motion.animationsEnabled
                ? engine.liveWindowPlaces(in: [column], context: context) : [:]
            let shownTab = context.motion.animationsEnabled && column.isTabbed
                ? engine.projectedActiveWindow(in: column, workspaceId: workspaceId)
                : nil
            guard engine.toggleColumnTabbed(
                column,
                in: workspaceId,
                motion: context.motion,
                orientation: context.orientation,
                animateWindowMovement: false
            ) else { return }
            if context.motion.animationsEnabled {
                engine.animateDisplayChange(of: column, from: previousPlaces, onlyMoving: shownTab, context: context)
            }
            recordLayoutOperation(.displayModeChanged, in: workspaceId)
            if case .focused = target {
                queueColumnModeMessage(for: column, in: workspaceId, controller: controller)
            }
            controller.layoutRefreshController.requestLayoutCommandRelayout(affectedWorkspaceIds: [workspaceId])
            if engine.hasAnyWindowAnimationsRunning(in: workspaceId) {
                controller.layoutRefreshController.startScrollAnimation(for: workspaceId)
            }
            toggled = true
        }
        return toggled
    }
}
