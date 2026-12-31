// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct OverviewNiriFit {
    let engine: NiriLayoutEngine
    let workspace: WorkspaceDescriptor.ID
    let geometry: NiriSizingGeometry
    let constraints: WindowSizeConstraints
    let sourceColumn: NiriContainer?

    @MainActor
    init?(
        controller: WMController, handle: WindowHandle,
        source: WorkspaceDescriptor.ID, destination: WorkspaceDescriptor.ID
    ) {
        let manager = controller.workspaceManager
        guard let engine = controller.niriEngine, manager.activeLayoutKind(for: destination) == .niri,
              let monitor = manager.monitorForWorkspace(destination) else { return nil }
        self.engine = engine
        workspace = destination
        geometry = controller.niriSizingGeometry(for: monitor)
        if let window = engine.findNode(for: handle, in: source) {
            constraints = window.constraints
            sourceColumn = source == destination ? engine.findColumn(containing: window, in: source) : nil
        } else {
            constraints = controller.layoutRefreshController.destinationConstraints(for: handle.id, on: monitor)
            sourceColumn = nil
        }
    }

    func unchangedPosition(of moved: WindowHandle, beside target: WindowHandle) -> InsertPosition? {
        guard let column = sourceColumn, let window = engine.findNode(for: target, in: workspace),
              window.parent === column, let index = column.children.firstIndex(where: { $0 === window })
        else { return nil }
        if index > 0, (column.children[index - 1] as? NiriWindow)?.token == moved.id { return .after }
        if index + 1 < column.children.count, (column.children[index + 1] as? NiriWindow)?.token == moved.id {
            return .before
        }
        return nil
    }

    func accepts(_ target: WindowHandle) -> Bool {
        guard let window = engine.findNode(for: target, in: workspace),
              let column = engine.findColumn(containing: window, in: workspace) else { return false }
        return column === sourceColumn || engine.columnCanAcceptTransfer(
            column, with: constraints, in: workspace, geometry: geometry
        )
    }
}
