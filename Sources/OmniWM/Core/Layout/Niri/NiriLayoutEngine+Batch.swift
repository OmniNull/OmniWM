// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension NiriLayoutEngine {
    func applyBatch(_ plan: borrowing NiriBatchPlan) {
        assertSanctionedMutation()
        for edit in plan.edits {
            let row = edit.row
            guard let source = states[row.source], let window = source.nodesByToken[row.token],
                  window.id == row.node, let column = window.parent as? NiriContainer, column.id == row.column
            else { preconditionFailure("A checked batch must be committed against its original world state") }
            switch edit.kind {
            case .reorder:
                source.root.insertChild(column, at: edit.insertionIndex)
            case let .insert(activeSourceTile, clearsEmptyColumns):
                applyBatchInsertion(
                    edit,
                    window: window,
                    column: column,
                    source: source,
                    settlement: (activeSourceTile, clearsEmptyColumns)
                )
            }
        }
        for viewport in plan.viewports {
            clearManualSpanOverridesOnSingleWindowEntry(
                in: viewport.workspaceId,
                wasSingleWindow: viewport.wasSingleWindow
            )
        }
    }

    private func applyBatchInsertion(
        _ edit: borrowing NiriBatchPlan.Edit, window: NiriWindow, column: NiriContainer, source: NiriWorkspaceState,
        settlement: (active: Int?, clearsEmptyColumns: Bool)
    ) {
        let row = edit.row
        window.detach()
        if let active = settlement.active {
            column.setActiveTileIdx(active)
            updateTabbedColumnVisibility(column: column)
        } else {
            column.remove()
        }
        let destination = ensureState(for: row.destination)
        if settlement.clearsEmptyColumns {
            for empty in destination.root.children { empty.remove() }
        }
        let inserted = NiriContainer()
        initializeNewContainerSizing(inserted, in: row.destination, initialState: row.sizing)
        destination.root.insertChild(inserted, at: edit.insertionIndex)
        inserted.appendChild(window)
        resetMovedWindowColumnLocalSizing(window)
        window.isHiddenInTabbedMode = false
        if row.assignment != nil {
            source.unindex(window)
            destination.index(window)
        }
    }
}
