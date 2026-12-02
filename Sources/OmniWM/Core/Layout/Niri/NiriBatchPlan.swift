// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
#if OMNIWM_SCRIPT_ARC_AUDIT
    import ScriptARCCounters
#endif

struct NiriBatchRow {
    struct Assignment {
        let observed: ObservedWindowState
        let desired: DesiredWindowState
    }

    let number: Int
    let token: WindowToken
    let node: NodeId
    let column: NodeId
    let source: WorkspaceDescriptor.ID
    let destination: WorkspaceDescriptor.ID
    let slot: Int?
    let sizing: NiriContainerSizingState?
    let assignment: Assignment?
}

struct NiriBatchPlan {
    enum EditKind {
        case reorder
        case insert(activeSourceTile: Int?, clearsEmptyColumns: Bool)
    }

    struct Edit {
        let row: NiriBatchRow
        let kind: EditKind
        let insertionIndex: Int
    }

    struct Viewport {
        let workspaceId: WorkspaceDescriptor.ID
        let selected: NodeId?
        let active: Int
        let wasSingleWindow: Bool
    }

    let seq: UInt64
    let edits: [Edit]
    let viewports: [Viewport]
    let workspaceIds: Set<WorkspaceDescriptor.ID>
    let focus: FocusSessionSnapshot?
}

struct NiriBatchRefusal: Error {
    let row: Int
    let reason: String
}

@MainActor
extension NiriLayoutEngine {
    func planBatch(
        _ rows: borrowing [NiriBatchRow], seq: UInt64, manager: WorkspaceManager
    ) throws(NiriBatchRefusal) -> NiriBatchPlan {
        var projections: [WorkspaceDescriptor.ID: NiriBatchProjection] = [:]
        var dirty: Set<WorkspaceDescriptor.ID> = []
        var edits: [NiriBatchPlan.Edit] = []
        edits.reserveCapacity(rows.count)
        var focus: FocusSessionSnapshot?
        for index in rows.indices {
            let row = rows[index]
            if projections[row.source] == nil {
                projections[row.source] = try projectBatchWorkspace(row.source, manager: manager, row: row.number)
            }
            if row.source == row.destination {
                if let edit = try projections[row.source]!.place(row) {
                    edits.append(edit)
                    dirty.insert(row.source)
                }
                continue
            }
            if projections[row.destination] == nil {
                projections[row.destination] = try projectBatchWorkspace(
                    row.destination,
                    manager: manager,
                    row: row.number
                )
            }
            let tile = try projections[row.source]!.detach(row)
            edits.append(projections[row.destination]!.insert(row, activeSourceTile: tile))
            dirty.insert(row.source)
            dirty.insert(row.destination)
            if let reassigned = StateReducer.reassigningFocusState(
                from: focus ?? manager.focusSession, token: row.token,
                sourceWorkspaceId: row.source, workspaceId: row.destination
            ) {
                focus = reassigned
            }
        }
        for workspace in dirty where projections[workspace]!.hasOriginalStructure(root: root(for: workspace)) {
            dirty.remove(workspace)
        }
        edits.removeAll { !dirty.contains($0.row.source) }
        let viewports = dirty.map { projections[$0]!.viewport }
        return NiriBatchPlan(
            seq: seq, edits: edits, viewports: viewports, workspaceIds: dirty,
            focus: focus
        )
    }

    func hasBatchNodeOutside(_ token: WindowToken, workspace: WorkspaceDescriptor.ID) -> Bool {
        for (id, state) in states where id != workspace && state.nodesByToken[token] != nil {
            return true
        }
        return false
    }

    private func projectBatchWorkspace(
        _ workspaceId: WorkspaceDescriptor.ID, manager: WorkspaceManager, row: Int
    ) throws(NiriBatchRefusal) -> NiriBatchProjection {
        let state = manager.recordedViewportStates[workspaceId]
        let excluded = projectionExclusions(in: workspaceId)
        var columns: [NiriBatchProjection.Column] = []
        var memberCount = 0
        var visibleCount = 0
        var hasSingleWindowFitCandidate = false
        if let root = root(for: workspaceId) {
            columns.reserveCapacity(root.children.count)
            for child in root.children {
                guard let column = child as? NiriContainer else {
                    throw .init(row: row, reason: "the Niri column topology is unavailable")
                }
                var nodeIds: [NodeId] = []
                nodeIds.reserveCapacity(column.children.count)
                var visible = 0
                for child in column.children {
                    guard let window = child as? NiriWindow else {
                        throw .init(row: row, reason: "the Niri column topology is unavailable")
                    }
                    guard !window.isFullscreen else { throw .init(
                        row: row,
                        reason: "the workspace has a fullscreen layout"
                    ) }
                    nodeIds.append(window.id)
                    if !excluded.contains(window.token) {
                        visible += 1
                        hasSingleWindowFitCandidate = window.sizingMode == .normal && !column.isTabbed
                    }
                }
                columns.append(.init(id: column.id, members: nodeIds, visible: visible, active: column.activeTileIdx))
                visibleCount += visible
                memberCount += nodeIds.count
            }
        }
        #if OMNIWM_SCRIPT_ARC_AUDIT
            script_arc_batch_projection(1, UInt32(columns.count), UInt32(memberCount))
        #endif
        let wasSingleWindow = visibleCount == 1 && hasSingleWindowFitCandidate
            && effectiveSingleWindowFit(in: workspaceId).mode != .containerPrimarySpan
        return NiriBatchProjection(
            workspaceId: workspaceId, columns: columns, selection: state?.selectedNodeId,
            active: state?.activeColumnIndex ?? 0, wasSingleWindow: wasSingleWindow
        )
    }
}

private struct NiriBatchProjection {
    struct Column {
        let id: NodeId?
        var members: [NodeId]
        var visible: Int
        var active: Int
    }

    let workspaceId: WorkspaceDescriptor.ID
    var columns: [Column]
    var selection: NodeId?
    let active: Int
    let activeColumn: NodeId?
    let wasSingleWindow: Bool

    init(
        workspaceId: WorkspaceDescriptor.ID,
        columns: [Column],
        selection: NodeId?,
        active: Int,
        wasSingleWindow: Bool
    ) {
        self.workspaceId = workspaceId
        self.columns = columns
        self.selection = selection
        self.active = active
        activeColumn = columns.indices.contains(active) ? columns[active].id : nil
        self.wasSingleWindow = wasSingleWindow
    }

    var viewport: NiriBatchPlan.Viewport {
        let selectedIndex = selection.flatMap { node in columns.firstIndex { $0.members.contains(node) } }
        let previousIndex = activeColumn.flatMap { id in columns.firstIndex { $0.id == id } }
        return .init(
            workspaceId: workspaceId, selected: selection,
            active: selectedIndex ?? previousIndex ?? max(0, min(active, columns.count - 1)),
            wasSingleWindow: wasSingleWindow
        )
    }

    func hasOriginalStructure(root: NiriRoot?) -> Bool {
        guard let root, columns.count == root.children.count else { return false }
        for index in columns.indices {
            let original = root.children[index]
            guard columns[index].id == original.id,
                  columns[index].members.count == original.children.count else { return false }
        }
        return true
    }

    mutating func place(_ row: NiriBatchRow) throws(NiriBatchRefusal) -> NiriBatchPlan.Edit? {
        guard let slot = row.slot else { return nil }
        let source = try index(of: row)
        if columns[source].members.count == 1 {
            let target = columnIndex(at: slot, clampingToLast: true)
            guard source != target else { return nil }
            let column = columns.remove(at: source)
            columns.insert(column, at: target)
            return .init(row: row, kind: .reorder, insertionIndex: target)
        }
        let tile = try detach(row, at: source)
        return insert(row, activeSourceTile: tile)
    }

    mutating func detach(_ row: NiriBatchRow) throws(NiriBatchRefusal) -> Int? {
        let source = try index(of: row)
        if selection == row.node {
            selection = NiriLayoutEngine.gatherSurvivorSelection(replacing: row.node, in: columns.lazy.map(\.members)) {
                $0 == row.node
            }
        }
        return try detach(row, at: source)
    }

    mutating func insert(_ row: NiriBatchRow, activeSourceTile: Int?) -> NiriBatchPlan.Edit {
        let clearsEmptyColumns = !columns.isEmpty && columns.allSatisfy(\.members.isEmpty)
        if clearsEmptyColumns { columns.removeAll(keepingCapacity: true) }
        let target = row.slot.map { columnIndex(at: $0, clampingToLast: false) } ?? columns.count
        columns.insert(Column(id: nil, members: [row.node], visible: 1, active: 0), at: target)
        return .init(
            row: row,
            kind: .insert(activeSourceTile: activeSourceTile, clearsEmptyColumns: clearsEmptyColumns),
            insertionIndex: target
        )
    }

    private func index(of row: NiriBatchRow) throws(NiriBatchRefusal) -> Int {
        guard let source = columns.firstIndex(where: { $0.id == row.column }) else {
            throw .init(row: row.number, reason: "the window's Niri column changed")
        }
        return source
    }

    private mutating func detach(_ row: NiriBatchRow, at source: Int) throws(NiriBatchRefusal) -> Int? {
        guard columns[source].visible > 0, let tile = columns[source].members.firstIndex(of: row.node) else {
            throw .init(row: row.number, reason: "the window's Niri column changed")
        }
        if columns[source].members.count == 1 {
            columns.remove(at: source)
            return nil
        }
        columns[source].members.remove(at: tile)
        columns[source].visible -= 1
        let active = columns[source].active
        let next = min(tile < active ? active - 1 : active, columns[source].members.count - 1)
        columns[source].active = next
        return next
    }

    private func columnIndex(at slot: Int, clampingToLast: Bool) -> Int {
        var projected = 0
        var last = columns.endIndex
        for index in columns.indices where columns[index].visible > 0 {
            projected += 1
            if projected == slot { return index }
            last = index
        }
        return clampingToLast ? last : columns.endIndex
    }
}
