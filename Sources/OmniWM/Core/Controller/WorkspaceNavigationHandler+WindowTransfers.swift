// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMAutomation
import OmniWMIPC

extension WorkspaceNavigationHandler {
    struct WindowTransferResult {
        let succeeded: Bool
        let newSourceFocusToken: WindowToken?
    }

    @discardableResult
    func moveFocusedWindow(toWorkspaceSlot slot: Int) -> Bool {
        moveFocusedWindowToWorkspaceSlot(slot) == .executed
    }

    func moveFocusedWindowToWorkspaceSlot(
        _ slot: Int, on originatingMonitor: Monitor.ID? = nil
    ) -> ExternalCommandResult {
        guard slot >= 1 else { return .invalidArguments }
        guard let controller,
              let token = controller.workspaceManager.selectedManagedToken,
              let targetWorkspace = workspaceSlot(slot, on: originatingMonitor)
        else { return .notFound }
        guard controller.workspaceManager.workspace(for: token) != targetWorkspace.id else { return .noChange }
        if case .changed = commitWindowMove(handle: WindowHandle(id: token), toWorkspaceId: targetWorkspace.id) {
            return .executed
        }
        return .workspaceStateConflict
    }

    private func transferWindowFromSourceEngine(
        token: WindowToken,
        from sourceWsId: WorkspaceDescriptor.ID?,
        to targetWsId: WorkspaceDescriptor.ID,
        placement: NiriColumnPlacement?,
        dwindlePlacement: DwindleTransferPlacement
    ) -> WindowTransferResult {
        guard let controller else { return WindowTransferResult(succeeded: false, newSourceFocusToken: nil) }
        let transfer = WindowEngineTransfer(
            token: token,
            sourceWorkspaceId: sourceWsId,
            targetWorkspaceId: targetWsId,
            placement: placement,
            controller: controller
        )
        var progress = WindowEngineTransferProgress()
        if controller.workspaceManager.windowMode(for: token) == .floating {
            controller.reassignManagedWindow(token, to: targetWsId)
            relocateFloatingWindow(token, to: targetWsId, controller: controller)
            if let sourceWsId {
                recordLayoutOperation(.windowMovedToWorkspace(token: token, to: targetWsId), in: sourceWsId)
            }
            return WindowTransferResult(succeeded: true, newSourceFocusToken: nil)
        }
        if transfer.sourceIsDwindle, transfer.targetIsDwindle, let sourceWsId {
            return transferDwindleWindow(
                token, from: sourceWsId, to: targetWsId, placement: dwindlePlacement, controller: controller
            )
        }
        if transfer.sourceIsDwindle != transfer.targetIsDwindle, let sourceWsId {
            return transferMixedWindow(
                token, from: sourceWsId, to: targetWsId, placement: placement,
                dwindlePlacement: dwindlePlacement, controller: controller
            )
        }
        transferNiriWindow(transfer, controller: controller, progress: &progress)
        detachTransferredWindow(transfer, controller: controller, progress: &progress)
        let succeeded = progress.movedWithNiri || sourceWsId == nil || transfer.sourceIsDwindle || transfer
            .targetIsDwindle
        if succeeded {
            if !progress.movedWithNiri {
                controller.reassignManagedWindow(token, to: targetWsId)
            }
            if let sourceWsId {
                recordLayoutOperation(.windowMovedToWorkspace(token: token, to: targetWsId), in: sourceWsId)
            }
        }

        return WindowTransferResult(succeeded: succeeded, newSourceFocusToken: progress.newSourceFocusToken)
    }

    func relocateFloatingWindow(
        _ token: WindowToken,
        to workspaceId: WorkspaceDescriptor.ID,
        controller: WMController
    ) {
        let workspaceManager = controller.workspaceManager
        guard let monitor = workspaceManager.monitor(for: workspaceId),
              let state = workspaceManager.floatingState(for: token),
              state.referenceMonitorId != monitor.id,
              let frame = workspaceManager.resolvedFloatingFrame(for: token, preferredMonitor: monitor)
        else { return }
        workspaceManager.updateFloatingGeometry(
            frame: frame,
            for: token,
            referenceMonitor: monitor,
            restoreToFloating: state.restoreToFloating
        )
        controller.layoutRefreshController.enqueueRefresh(
            .init(
                kind: .immediateRelayout,
                reason: .workspaceTransition,
                affectedWorkspaceIds: [workspaceId],
                workspaceMonitorRelocations: [
                    .init(
                        relocation: WorkspaceFloatingRelocation(workspaceId: workspaceId, token: token, frame: frame),
                        allowsTerminalRecovery: true
                    )
                ]
            )
        )
    }

    @discardableResult
    func moveWindowToAdjacentWorkspace(direction: Direction) -> ExternalCommandResult {
        guard let controller, let token = controller.workspaceManager.selectedManagedToken,
              let sourceWorkspaceId = controller.workspaceManager.workspace(for: token)
        else { return .notFound }

        saveNiriViewportState(for: sourceWorkspaceId)
        guard case let .changed(mutation) = moveWindowToAdjacentWorkspace(
            handle: WindowHandle(id: token),
            direction: direction
        ) else { return .noChange }

        finishWorkspaceMove(mutation)
        return .executed
    }

    @discardableResult
    func moveFocusedWindow(toWorkspaceIndex index: Int) -> ExternalCommandResult {
        guard index >= 0, index < Int.max else { return .invalidArguments }
        return moveFocusedWindow(toRawWorkspaceID: String(index + 1))
    }

    @discardableResult
    func moveFocusedWindow(toRawWorkspaceID rawWorkspaceID: String) -> ExternalCommandResult {
        guard let controller,
              let token = controller.workspaceManager.selectedManagedToken,
              let targetWorkspaceId = controller.workspaceManager.workspaceId(named: rawWorkspaceID)
        else { return .notFound }
        guard controller.workspaceManager.workspace(for: token) != targetWorkspaceId else { return .noChange }
        if case .changed = commitWindowMove(handle: WindowHandle(id: token), toWorkspaceId: targetWorkspaceId) {
            return .executed
        }
        return .notFound
    }

    @discardableResult
    func commitWindowMove(
        handle: WindowHandle,
        toWorkspaceId targetWorkspaceId: WorkspaceDescriptor.ID,
        placement: NiriColumnPlacement? = nil
    ) -> StructuralMutationOutcome {
        let outcome = moveWindow(handle: handle, toWorkspaceId: targetWorkspaceId, placement: placement)
        if case let .changed(mutation) = outcome, let controller {
            let movesSelection = controller.workspaceManager.selectedManagedToken == handle.id
            finishWorkspaceMove(mutation, focusPolicy: movesSelection ? .configured : .retainCurrent)
        }
        return outcome
    }

    @discardableResult
    func moveWindow(
        handle: WindowHandle,
        toWorkspaceId targetWsId: WorkspaceDescriptor.ID,
        placement: NiriColumnPlacement? = nil,
        dwindlePlacement: DwindleTransferPlacement = .defaultPlacement
    ) -> StructuralMutationOutcome {
        guard let controller,
              controller.workspaceManager.descriptor(for: targetWsId) != nil,
              controller.workspaceManager.monitorForWorkspace(targetWsId) != nil,
              !controller.workspaceManager.isWindowSuppressedByMacOS(handle.id)
        else {
            return .unchanged
        }
        let token = handle.id
        guard controller.workspaceManager.entry(for: token)?.target.hostedMetadata?.role.parent == nil else {
            return .unchanged
        }

        guard let currentWorkspaceId = controller.workspaceManager.workspace(for: token),
              currentWorkspaceId != targetWsId
        else {
            return .unchanged
        }
        let transferResult = transferWindowFromSourceEngine(
            token: token,
            from: currentWorkspaceId,
            to: targetWsId,
            placement: placement,
            dwindlePlacement: dwindlePlacement
        )
        guard transferResult.succeeded else { return .unchanged }

        let targetViewportState = transferredWindowNiriViewportState(
            token: token,
            workspaceId: targetWsId
        )
        applySessionPatch(
            workspaceId: targetWsId,
            viewportState: targetViewportState,
            rememberedFocusToken: token
        )

        recoverSourceFocus(after: transferResult, from: currentWorkspaceId)

        return .changed(
            StructuralMutation(
                sourceWorkspaceId: currentWorkspaceId,
                destinationWorkspaceId: targetWsId,
                selectedHandle: handle,
                scrollWorkspaceId: targetViewportState?.hasPendingOffsetAnimation == true ? targetWsId : nil
            )
        )
    }

    func moveWindow(
        handle: WindowHandle,
        toWorkspaceIndex index: Int
    ) -> StructuralMutationOutcome {
        guard let controller,
              let rawWorkspaceId = WorkspaceIDPolicy.rawID(from: max(0, index) + 1),
              let targetWorkspaceId = controller.workspaceManager.workspaceId(
                  for: rawWorkspaceId,
                  createIfMissing: false
              )
        else {
            return .unchanged
        }
        return moveWindow(handle: handle, toWorkspaceId: targetWorkspaceId)
    }

    func moveWindowToAdjacentWorkspace(
        handle: WindowHandle,
        direction: Direction
    ) -> StructuralMutationOutcome {
        guard direction == .up || direction == .down,
              let controller,
              let sourceWorkspaceId = controller.workspaceManager.workspace(for: handle.id),
              canTransferWindow(handle, from: sourceWorkspaceId),
              let sourceMonitorId = controller.workspaceManager.monitorId(for: sourceWorkspaceId),
              let targetWorkspace = resolveOrCreateAdjacentWorkspace(
                  from: sourceWorkspaceId,
                  direction: direction,
                  on: sourceMonitorId
              )
        else {
            return .unchanged
        }
        return moveWindow(handle: handle, toWorkspaceId: targetWorkspace.id)
    }

    private func canTransferWindow(
        _ handle: WindowHandle,
        from workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        guard let controller else { return false }
        if controller.workspaceManager.windowMode(for: handle.id) == .floating {
            return true
        }
        switch controller.workspaceManager.activeLayoutKind(for: workspaceId) {
        case .niri:
            return controller.niriEngine?.findNode(for: handle, in: workspaceId) != nil
        case .dwindle:
            return controller.dwindleEngine?.findNode(for: handle.id, in: workspaceId) != nil
        }
    }

    private func transferNiriWindow(
        _ transfer: WindowEngineTransfer,
        controller: WMController,
        progress: inout WindowEngineTransferProgress
    ) {
        let token = transfer.token
        let sourceWsId = transfer.sourceWorkspaceId
        let targetWsId = transfer.targetWorkspaceId
        let sourceIsDwindle = transfer.sourceIsDwindle
        let targetIsDwindle = transfer.targetIsDwindle
        if !sourceIsDwindle,
           !targetIsDwindle,
           let sourceWsId,
           let engine = controller.niriEngine,
           let windowNode = engine.findNode(for: token, in: sourceWsId)
        {
            let result = controller.workspaceManager.withBatchedWorkspaceMove(
                sourceWorkspaceId: sourceWsId,
                targetWorkspaceId: targetWsId
            ) { sourceState, targetState in
                guard let moveResult = engine.moveWindowToWorkspace(
                    windowNode,
                    from: sourceWsId,
                    to: targetWsId,
                    placement: transfer.placement,
                    sourceState: &sourceState,
                    targetState: &targetState
                ) else { return nil }
                return (moveResult, [token])
            }
            if let result {
                if let newFocusId = result.newFocusNodeId,
                   let newFocusNode = engine.findNode(by: newFocusId, in: sourceWsId) as? NiriWindow
                {
                    progress.newSourceFocusToken = newFocusNode.token
                }
                progress.movedWithNiri = true
            }
        }
    }

    private func detachTransferredWindow(
        _ transfer: WindowEngineTransfer,
        controller: WMController,
        progress: inout WindowEngineTransferProgress
    ) {
        let token = transfer.token
        let sourceWsId = transfer.sourceWorkspaceId
        let sourceIsDwindle = transfer.sourceIsDwindle
        let targetIsDwindle = transfer.targetIsDwindle
        if !progress.movedWithNiri,
           !sourceIsDwindle,
           let sourceWsId,
           let engine = controller.niriEngine
        {
            controller.workspaceManager.withBatchedNiriSourceMutation(workspaceId: sourceWsId) { sourceState in
                if let currentNode = engine.findNode(for: token, in: sourceWsId),
                   sourceState.selectedNodeId == currentNode.id
                {
                    sourceState.selectedNodeId = engine.fallbackSelectionOnRemoval(
                        removing: currentNode.id,
                        in: sourceWsId
                    )
                }

                if targetIsDwindle, let currentNode = engine.findNode(for: token, in: sourceWsId) {
                    let removedColumnIndex = engine.column(of: currentNode)
                        .flatMap { $0.windowNodes.count == 1 ? engine.columnIndex(of: $0, in: sourceWsId) : nil }
                    controller.workspaceManager.captureDetachedNiriPlacement(for: token, in: sourceWsId)
                    engine.removeWindow(token: token, in: sourceWsId)
                    if let removedColumnIndex, removedColumnIndex < sourceState.activeColumnIndex {
                        sourceState.activeColumnIndex -= 1
                    }
                }

                if let selectedId = sourceState.selectedNodeId,
                   engine.findNode(by: selectedId, in: sourceWsId) == nil
                {
                    sourceState.selectedNodeId = engine.validateSelection(selectedId, in: sourceWsId)
                }

                if let selectedId = sourceState.selectedNodeId,
                   let selectedNode = engine.findNode(by: selectedId, in: sourceWsId) as? NiriWindow
                {
                    progress.newSourceFocusToken = selectedNode.token
                }
            }
        } else if sourceIsDwindle,
                  let sourceWsId,
                  let dwindleEngine = controller.dwindleEngine
        {
            progress.newSourceFocusToken = controller.workspaceManager.withEngineMutationScope(in: sourceWsId) {
                dwindleEngine.removeWindow(token: token, from: sourceWsId)
                return dwindleEngine.selectedNode(in: sourceWsId)?.windowToken
            }
        }
    }
}
