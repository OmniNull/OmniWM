// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension NiriLayoutHandler {
    func focusDestination(of direction: Direction, in workspaceId: WorkspaceDescriptor.ID) -> WindowToken? {
        guard let controller, let engine = controller.niriEngine,
              let monitor = controller.workspaceManager.monitor(for: workspaceId),
              let selected = controller.workspaceManager.niriViewportState(for: workspaceId).selectedNodeId,
              let current = engine.findNode(by: selected, in: workspaceId)
        else { return nil }
        let orientation = resolvedOrientation(for: workspaceId, monitor: monitor, engine: engine)
        let target = if let step = direction.primaryStep(for: orientation) {
            engine.moveSelectionByColumns(steps: step, currentSelection: current, in: workspaceId)
        } else {
            engine.moveSelectionWithinContainer(
                direction: direction, currentSelection: current, orientation: orientation, workspaceId: workspaceId
            )
        }
        return (target as? NiriWindow)?.token
    }

    func selectedToken(in workspaceId: WorkspaceDescriptor.ID) -> WindowToken? {
        guard let controller,
              let selected = controller.workspaceManager.niriViewportState(for: workspaceId).selectedNodeId
        else { return nil }
        return (controller.niriEngine?.findNode(by: selected, in: workspaceId) as? NiriWindow)?.token
    }
}

extension DwindleLayoutHandler {
    func focusDestination(of direction: Direction, in workspaceId: WorkspaceDescriptor.ID) -> WindowToken? {
        guard let engine = controller?.dwindleEngine,
              let active = engine.projectedActiveToken(in: workspaceId)
        else { return nil }
        return groupMemberReorderDestination(direction: direction, engine: engine, workspaceId: workspaceId)
            ?? engine.findGeometricNeighbor(from: active, direction: direction, in: workspaceId)
    }
}
