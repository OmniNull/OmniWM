// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension WorkspaceNavigationHandler {
    func moveAllWindows(
        from source: WorkspaceDescriptor.ID,
        to target: WorkspaceDescriptor.ID,
        focusOrigin: ManagedFocusOrigin = .keyboardOrProgrammatic
    ) -> ExternalCommandResult {
        guard let controller else { return .notFound }
        let manager = controller.workspaceManager
        guard manager.descriptor(for: source) != nil, manager.descriptor(for: target) != nil,
              let monitor = manager.monitor(for: target)
        else { return .notFound }
        guard source != target else { return .noChange }
        let tokens = manager.windowQueries.tokens(in: source).filter { !manager.isScratchpadToken($0) }
        guard let first = tokens.first else { return .noChange }
        guard !manager.hasNativeFullscreenRecord(in: source), !manager.hasNativeFullscreenRecord(in: target),
              tokens.allSatisfy({ token in
                  !controller.axManager.isNativeTitleBarDragActive(for: token) && manager.withEntry(token) {
                      !manager.isWindowSuppressedByMacOS($0) && $0.target.hostedMetadata?.role.parent == nil
                  } == true
              })
        else { return .workspaceStateConflict }

        let selection = manager.selectedManagedToken.flatMap { tokens.contains($0) ? $0 : nil }
        let remembered = manager.lastFocusedToken(in: source).flatMap { tokens.contains($0) ? $0 : nil }
        let selected = selection ?? remembered ?? first
        let follows = selection != nil || controller.settings.focus.followsWindowToMonitor
        let resident = follows ? nil : manager.lastFocusedToken(in: target)
        let move = ContentsMove(
            source: source, target: target, monitor: monitor,
            sourceLayout: manager.activeLayoutKind(for: source), targetLayout: manager.activeLayoutKind(for: target)
        )
        guard move.apply(tokens, controller: controller) else { return .workspaceStateConflict }

        for token in tokens where manager.windowMode(for: token) == .floating {
            relocateFloatingWindow(token, to: target, controller: controller)
        }
        controller.recoverSourceFocusAfterMove(in: source)
        let focus = resident ?? selected
        let viewport = transferredWindowNiriViewportState(token: focus, workspaceId: target)
        applySessionPatch(workspaceId: target, viewportState: viewport, rememberedFocusToken: focus)
        if move.targetLayout == .dwindle {
            restoreRememberedSelection(in: target)
        }
        finishWorkspaceMove(
            StructuralMutation(
                sourceWorkspaceId: source, destinationWorkspaceId: target, selectedHandle: WindowHandle(id: selected),
                scrollWorkspaceId: viewport?.hasPendingOffsetAnimation == true ? target : nil
            ),
            focusPolicy: follows ? .configured : .retainCurrent, focusOrigin: focusOrigin
        )
        return .executed
    }

    @MainActor
    private struct ContentsMove {
        let source: WorkspaceDescriptor.ID
        let target: WorkspaceDescriptor.ID
        let monitor: Monitor
        let sourceLayout: ActiveLayoutKind
        let targetLayout: ActiveLayoutKind

        func apply(_ tokens: [WindowToken], controller: WMController) -> Bool {
            let tiled = tokens.filter { controller.workspaceManager.windowMode(for: $0) == .tiling }
            let niri = controller.niriEngine
            let dwindle = controller.dwindleEngine
            guard niri?.interactiveMove == nil, niri?.interactiveResize == nil, niri?.liveColumnMove == nil,
                  dwindle?.interactiveMove == nil, dwindle?.interactiveResize == nil,
                  dwindle?.liveMoveWorkspaceId == nil,
                  tiled.allSatisfy({ controller.isCrossDisplayTransferable($0, in: source) })
            else { return false }
            let units = groups(controller)
            let members = units.flatMap(\.tokens)
            guard members.count == tiled.count, Set(members) == Set(tiled) else { return false }
            let mixed = sourceLayout != targetLayout && !tiled.isEmpty
            let plans = mixed ? mixedPlans(units, controller: controller) : []
            guard !mixed || plans.count == units.count else { return false }
            let niriIds = [source, target].filter { controller.workspaceManager.activeLayoutKind(for: $0) == .niri }
            let history = !tiled.isEmpty && niriIds.count == 2
                ? controller.niriLayoutHandler.layoutChangeStartCoveringEveryNiriWorkspace(in: source) : nil
            var applied = false
            controller.workspaceManager.withBatchedCrossWorkspaceDrop(
                into: target, niriWorkspaceIds: niriIds, label: "move_workspace_windows", source: .command
            ) { states in
                if mixed {
                    guard let capture = controller.mixedLayoutHistoryStart(from: source, to: target)
                    else { return [] }
                    for plan in plans {
                        controller.applyCrossDisplayMove(plan, placement: plan.drop.placement, states: &states)
                    }
                    controller.recordMixedLayoutTransfer(consume capture)
                } else if !tiled.isEmpty {
                    switch sourceLayout {
                    case .niri:
                        guard let niri else { return [] }
                        moveColumns(niri, controller: controller, states: &states)
                    case .dwindle:
                        guard let dwindle else { return [] }
                        dwindle.appendWorkspaceTree(from: source, to: target)
                    }
                }
                applied = true
                return tokens.map { CrossWorkspaceDropAssignment(token: $0, workspaceId: target) }
            }
            controller.niriLayoutHandler.recordLayoutChange(since: history)
            return applied
        }

        private func groups(_ controller: WMController) -> [CrossDisplayDragUnit] {
            switch sourceLayout {
            case .niri:
                return (controller.niriEngine?.columns(in: source) ?? []).compactMap { column in
                    let windows = column.windowNodes
                    guard !windows.isEmpty else { return nil }
                    return CrossDisplayDragUnit(
                        tokens: windows.reversed().map(\.token), activeIndex: windows.count - 1 - column.activeTileIdx
                    )
                }
            case .dwindle:
                return (controller.dwindleEngine?.root(for: source)?.collectAllLeaves() ?? []).compactMap { leaf in
                    guard let tile = leaf.tile else { return nil }
                    return CrossDisplayDragUnit(tokens: tile.members.map(\.token), activeIndex: tile.activeIndex)
                }
            }
        }

        private func mixedPlans(_ units: [CrossDisplayDragUnit], controller: WMController) -> [CrossDisplayDropPlan] {
            var plans: [CrossDisplayDropPlan] = []
            for unit in units {
                guard unit.tokens.indices.contains(unit.activeIndex) else { return [] }
                let placement: CrossDisplayDrop.Placement
                if targetLayout == .niri {
                    placement = .workspace
                } else if let previous = plans.last {
                    placement = .dwindleBeside(target: previous.unit.activeToken, direction: .right)
                } else {
                    placement = .dwindleEdge(.right)
                }
                let drop = CrossDisplayDrop(
                    sourceToken: unit.activeToken, sourceWorkspaceId: source, workspaceId: target,
                    monitor: monitor, placement: placement, previewFrame: .zero
                )
                guard let plan = controller.crossDisplayDropPlan(for: drop, unit: unit) else { return [] }
                plans.append(plan)
            }
            return plans
        }

        private func moveColumns(
            _ engine: NiriLayoutEngine, controller: WMController,
            states: inout [WorkspaceDescriptor.ID: ViewportState]
        ) {
            let destination = NiriWorkspaceDestination(
                workspaceId: target, orientation: controller.settings.monitors.effectiveOrientation(for: monitor)
            )
            var sourceState = controller.workspaceManager.niriViewportState(for: source)
            var targetState = controller.workspaceManager.niriViewportState(for: target)
            for column in engine.columns(in: source) where !column.windowNodes.isEmpty {
                _ = engine.moveColumnToWorkspace(
                    column, from: source, to: destination, sourceState: &sourceState, targetState: &targetState
                )
            }
            states[source] = sourceState
            states[target] = targetState
        }
    }
}
