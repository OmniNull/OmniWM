// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension NiriLayoutHandler {
    func selectedWindowHandleInActiveWorkspace() -> WindowHandle? {
        guard let controller,
              let workspaceId = controller.activeWorkspace()?.id,
              controller.workspaceManager.activeLayoutKind(for: workspaceId) == .niri,
              let engine = controller.niriEngine,
              let window = engine.projectedSelectedWindow(
                  state: controller.workspaceManager.niriViewportState(for: workspaceId),
                  in: workspaceId
              ),
              let handle = controller.workspaceManager.handle(for: window.token)
        else {
            return nil
        }
        return handle
    }

    func performStructuralMutation(
        handle: WindowHandle,
        preservesViewport: Bool = false,
        operation: (NiriOperationContext, inout ViewportState) -> NiriStructuralMutation?
    ) -> StructuralMutationOutcome {
        guard let context = structuralMutationContext(for: handle) else { return .unchanged }
        let controller = context.controller
        let engine = context.engine
        let workspaceId = context.wsId
        let windowNode = context.windowNode
        let monitor = context.monitor
        var completedMutation: NiriStructuralMutation?
        var committedState: ViewportState?

        controller.workspaceManager.withNiriViewportState(for: workspaceId) { state in
            let originalState = state
            if !preservesViewport { state.selectedNodeId = windowNode.id }
            guard let mutation = operation(context, &state) else {
                state = originalState
                return
            }

            let predictedState = state
            restoreStructuralSelection(context: context, state: &state, preservesViewport: preservesViewport)
            if let swap = mutation.stackSwap {
                context.preparePredictedAnimation(
                    state: predictedState, oldFrames: swap.oldFrames, yContainmentFrame: swap.yContainmentFrame,
                    edgeTuck: context.tuckForStackSwap(before: predictedState, after: state)
                )
            }
            completedMutation = mutation
            committedState = state
        }

        guard let completedMutation, let committedState else { return .unchanged }

        _ = controller.workspaceManager.commitWorkspaceSelection(
            nodeId: windowNode.id,
            focusedToken: handle.id,
            in: workspaceId,
            onMonitor: monitor.id
        )
        recordLayoutOperation(completedMutation.operation, in: workspaceId)

        let scrollWorkspaceId = hasPendingNiriAnimationWork(
            state: committedState,
            driver: controller.workspaceManager.animationDriver,
            engine: engine,
            workspaceId: workspaceId
        ) ? workspaceId : nil

        return .changed(
            StructuralMutation(
                sourceWorkspaceId: workspaceId,
                destinationWorkspaceId: workspaceId,
                selectedHandle: handle,
                scrollWorkspaceId: scrollWorkspaceId,
                preservesViewport: preservesViewport
            )
        )
    }

    @discardableResult
    func commitNormalStructuralMutation(_ outcome: StructuralMutationOutcome) -> Bool {
        guard let controller, case let .changed(mutation) = outcome else { return false }
        if let workspaceId = mutation.scrollWorkspaceId {
            raiseMovingSelection(mutation.selectedHandle.id, in: workspaceId, controller: controller)
        }
        controller.layoutRefreshController.requestLayoutCommandRelayout(
            affectedWorkspaceIds: mutation.affectedWorkspaceIds
        )
        if let scrollWorkspaceId = mutation.scrollWorkspaceId {
            controller.layoutRefreshController.startScrollAnimation(for: scrollWorkspaceId)
        }
        return true
    }

    private func raiseMovingSelection(
        _ token: WindowToken, in workspaceId: WorkspaceDescriptor.ID, controller: WMController
    ) {
        let manager = controller.workspaceManager
        guard manager.nativeManagedFocusToken == token else { return }
        var movingPeerAbove = false
        let found = controller.windowFocusOperations.visitWindowsAbove(token.windowId) { id in
            guard let peer = manager.entry(forWindowId: id) else { return true }
            guard peer.mode == .tiling else { return false }
            if peer.workspaceId == workspaceId, let engine = controller.niriEngine,
               let node = engine.findNode(for: peer.token, in: workspaceId),
               node.hasMoveAnimationsRunning || engine.column(of: node)?.hasMoveAnimationRunning == true
            {
                movingPeerAbove = true
            }
            return true
        }
        guard found, movingPeerAbove, controller.axEventHandler.frontmostApplicationPIDProvider() == token.pid,
              let entry = manager.entry(for: token), entry.workspaceId == workspaceId, entry.mode == .tiling,
              let window = entry.axRef, !controller.isManagedWindowSuppressedByMacOS(token),
              let job = controller.intentLedger.beginStructuralRaise(for: token, in: workspaceId)
        else { return }
        let queued = controller.windowFocusOperations
            .enqueueRetryRaise(token.pid, window, job, false) { [weak controller] in
                guard let controller else { return }
                _ = controller.intentLedger.completeDeferredRetryRaise(job: job)
                controller.surfaceReconciler.noteRestackOccurred()
            }
        if !queued {
            _ = controller.intentLedger.completeDeferredRetryRaise(job: job)
        }
    }

    private func structuralMutationContext(for handle: WindowHandle) -> NiriOperationContext? {
        guard let controller,
              let entry = controller.workspaceManager.entry(for: handle.id),
              controller.workspaceManager.handle(for: handle.id) === handle,
              !controller.workspaceManager.isWindowSuppressedByMacOS(entry.token),
              controller.workspaceManager.activeLayoutKind(for: entry.workspaceId) == .niri,
              let engine = controller.niriEngine,
              !engine.isExcludedFromProjection(handle.id, in: entry.workspaceId),
              let windowNode = engine.findNode(for: handle, in: entry.workspaceId)
        else {
            return nil
        }
        return operationContext(
            controller: controller, engine: engine, workspaceId: entry.workspaceId, windowNode: windowNode
        )
    }

    func operationContext(
        controller: WMController, engine: NiriLayoutEngine,
        workspaceId: WorkspaceDescriptor.ID, windowNode: NiriWindow
    ) -> NiriOperationContext? {
        guard let monitor = controller.workspaceManager.monitor(for: workspaceId) else { return nil }
        let geometry = controller.niriInteractionGeometry(for: monitor)
        let orientation = resolvedOrientation(
            for: workspaceId,
            monitor: monitor,
            engine: engine
        )
        return NiriOperationContext(
            controller: controller,
            engine: engine,
            motion: controller.motionPolicy.snapshot(),
            wsId: workspaceId,
            windowNode: windowNode,
            monitor: monitor,
            orientation: orientation,
            workingFrame: geometry.workingFrame,
            gaps: geometry.innerGap,
            layoutScale: geometry.scale
        )
    }

    private func restoreStructuralSelection(
        context: NiriOperationContext, state: inout ViewportState, preservesViewport: Bool
    ) {
        let engine = context.engine
        let workspaceId = context.wsId
        let windowNode = context.windowNode
        engine.activateWindow(windowNode.id, in: workspaceId)
        state.selectedNodeId = windowNode.id
        guard !preservesViewport else { return }
        if engine.projectionExclusions(in: workspaceId).isEmpty {
            engine.ensureSelectionVisible(
                node: windowNode,
                context: context.interactionContext(motion: context.motion),
                state: &state
            )
        } else {
            engine.ensureProjectedSelectionVisible(
                node: windowNode,
                context: context.interactionContext(motion: context.motion),
                state: &state,
                animationConfig: nil,
                fromContainerIndex: nil
            )
        }
    }
}
