// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#if OMNIWM_SCRIPT_ARC_AUDIT
    import ScriptARCCounters
#endif

extension WorkspaceManager {
    func commitNiriBatch(_ plan: NiriBatchPlan) -> Bool {
        guard worldSeq == plan.seq, let engine = niriEngine, !engine.isMutationSanctioned else { return false }
        #if OMNIWM_SCRIPT_ARC_AUDIT
            script_arc_batch_checkpoint(3)
        #endif
        guard !plan.edits.isEmpty else { return true }
        let before = plan.viewports.map { recordedViewportStates[$0.workspaceId] }
        commitWorldEvent(
            .userCommand(workspaceId: nil, label: "niri_batch", source: .command),
            monitors: monitors,
            preMutate: { applyNiriBatch(plan) },
            resolvePlan: { plan, _, _ in plan }
        )
        for (patch, previous) in zip(plan.viewports, before) {
            animationDriver.reconcileViewportCommit(
                workspaceId: patch.workspaceId, previous: previous,
                next: niriViewportState(for: patch.workspaceId), transition: OffsetTransition()
            )
        }
        noteInvalidation(workspaceIds: plan.workspaceIds, domains: [.workspace, .focus])
        schedulePersistedWindowRestoreCatalogSave()
        return true
    }
}
