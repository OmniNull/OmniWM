// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct PendingColumnMessage {
    enum Trigger {
        case layout(Monitor.ID)
        case overflowUndo(TimeInterval)
    }

    let message: ColumnModeToastController.Message
    let workspaceId: WorkspaceDescriptor.ID
    let userActionCount: UInt64
    let trigger: Trigger
}

extension NiriLayoutHandler {
    func queueColumnModeMessage(
        for column: NiriContainer,
        in workspaceId: WorkspaceDescriptor.ID,
        controller: WMController
    ) {
        guard let monitorId = controller.workspaceManager.monitorId(for: workspaceId) else {
            pendingColumnMessage = nil
            controller.columnModeToast.hide()
            return
        }
        pendingColumnMessage = PendingColumnMessage(
            message: .columnMode(isTabbed: column.isTabbed, columnId: column.id),
            workspaceId: workspaceId,
            userActionCount: controller.userActionCount,
            trigger: .layout(monitorId)
        )
    }

    func followColumnMessage(in workspaceId: WorkspaceDescriptor.ID) {
        guard let controller else { return }
        if let pending = pendingColumnMessage, pending.workspaceId == workspaceId {
            presentColumnMessage(pending, controller: controller)
            return
        }
        let toast = controller.columnModeToast
        guard let message = toast.message,
              toast.source?.workspaceId == workspaceId,
              let engine = controller.niriEngine
        else { return }
        guard let frame = toastFrame(for: message, in: workspaceId, engine: engine),
              let monitor = controller.workspaceManager.monitor(for: workspaceId)
        else {
            toast.hide()
            return
        }
        toast.move(columnFrame: frame, visibleFrame: monitor.visibleFrame)
    }

    private func presentColumnMessage(_ pending: PendingColumnMessage, controller: WMController) {
        guard let engine = controller.niriEngine else { return }
        let workspaceId = pending.workspaceId
        guard !controller.hasUserActed(since: pending.userActionCount, in: workspaceId) else {
            pendingColumnMessage = nil
            return
        }
        switch pending.trigger {
        case let .layout(monitorId):
            guard controller.workspaceManager.visibleWorkspaceId(on: monitorId) == workspaceId else {
                pendingColumnMessage = nil
                return
            }
        case let .overflowUndo(undoneAt):
            if let step = engine.newestLayoutStep(in: workspaceId), step.timing.recordedAt > undoneAt {
                pendingColumnMessage = nil
                return
            }
            guard !hasPendingNiriAnimationWork(
                state: controller.workspaceManager.niriViewportState(for: workspaceId),
                driver: controller.workspaceManager.animationDriver,
                engine: engine,
                workspaceId: workspaceId
            ) else { return }
        }
        guard let frame = toastFrame(for: pending.message, in: workspaceId, engine: engine) else {
            if case .layout = pending.trigger {
                pendingColumnMessage = nil
                controller.columnModeToast.hide()
            }
            return
        }
        pendingColumnMessage = nil
        guard let monitor = controller.workspaceManager.monitor(for: workspaceId) else {
            controller.columnModeToast.hide()
            return
        }
        controller.columnModeToast.show(
            pending.message,
            columnFrame: frame,
            visibleFrame: monitor.visibleFrame,
            motion: controller.motionPolicy.snapshot(),
            source: .init(workspaceId: workspaceId, monitorId: monitor.id)
        )
    }

    private func toastFrame(
        for message: ColumnModeToastController.Message,
        in workspaceId: WorkspaceDescriptor.ID,
        engine: NiriLayoutEngine
    ) -> CGRect? {
        let followed = message.followed
        let column = followed.window.flatMap { engine.findNode(for: $0, in: workspaceId)?.parent as? NiriContainer }
            ?? engine.liveColumn(withId: followed.columnId, in: workspaceId)
        guard let frame = column?.renderedFrame,
              !frame.isNull,
              !frame.isInfinite,
              frame.width > 0,
              frame.height > 0
        else { return nil }
        return frame
    }
}
