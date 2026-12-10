// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension WorldStore {
    func applyNiriBatch(_ plan: borrowing NiriBatchPlan, monitors: [Monitor]) {
        assertInCommit("applyNiriBatch")
        guard let niriEngine else { preconditionFailure("A checked batch requires its original Niri engine") }
        niriEngine.applyBatch(plan)
        for patch in plan.viewports {
            var state = viewports[patch.workspaceId] ?? ViewportState()
            state.selectedNodeId = patch.selected
            state.activeColumnIndex = patch.active
            state.activatePrevColumnOnRemoval = nil
            state.fullscreenViewportRestore = nil
            state.clearOffsetTransition()
            if viewports[patch.workspaceId] != state {
                applyViewportPlan(.set(workspaceId: patch.workspaceId, state: state))
            }
        }
        for edit in plan.edits {
            let row = edit.row
            guard let assignment = row.assignment else { continue }
            assignNiriBatchWorkspace(row.destination, to: row.token)
            setObservedState(assignment.observed, for: row.token)
            setDesiredState(assignment.desired, for: row.token)
        }
        if let focus = plan.focus { applyFocusSession(focus) }
        refreshProjectionExclusions(in: plan.workspaceIds)
        captureNiriBatchRestorePlacements(in: plan.workspaceIds, monitors: monitors)
    }
}
