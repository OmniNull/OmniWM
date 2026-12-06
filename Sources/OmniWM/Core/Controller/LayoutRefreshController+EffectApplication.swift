// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Dispatch
import Foundation
import QuartzCore

extension LayoutRefreshController {
    func executeLayoutPlans(
        _ plans: [WorkspaceLayoutPlan],
        suppressWindowActivation: Bool
    ) -> [WorkspaceDescriptor.ID: AcceptedSeq] {
        var acceptedSeqs: [WorkspaceDescriptor.ID: AcceptedSeq] = [:]
        for plan in plans {
            if let acceptedSeq = executeLayoutPlanReturningAcceptedSeq(
                plan,
                suppressWindowActivation: suppressWindowActivation
            ) {
                acceptedSeqs[plan.workspaceId] = acceptedSeq
            }
        }
        return acceptedSeqs
    }

    func publishAcceptedLayoutSurfaces(_ plan: WorkspaceLayoutPlan, controller: WMController) {
        controller.surfaceReconciler.applyAcceptedNativeFullscreenSlots(
            plan.diff.nativeFullscreenSlots,
            workspaceId: plan.workspaceId,
            displayId: plan.monitor.displayId,
            displayContext: NativeFullscreenDisplayContext(
                workingFrame: plan.monitor.workingFrame,
                scale: plan.monitor.scale
            )
        )
        controller.surfaceReconciler.applyAcceptedTabRailGeometry(
            plan.diff.tabRailGeometryCommands,
            workspaceId: plan.workspaceId,
            displayId: plan.monitor.displayId
        )
    }

    func applyEffectPlan(_ plan: EffectPlan, controller: WMController) {
        var currentEffectActiveWorkspaceIds: Set<WorkspaceDescriptor.ID>?
        if plan.effects.visibility != nil {
            let activeWorkspaceIds = currentActiveWorkspaceIds()
            currentEffectActiveWorkspaceIds = activeWorkspaceIds
            rebuildInactiveWorkspaceWindowSet(activeWorkspaceIds: activeWorkspaceIds)
        }

        let actionWorkspacesCurrentAtEntry = plan.postLayoutActions.map {
            $0.currentWorkspaces(using: controller.workspaceManager)
        }
        let pendingAtEntry = currentPendingPostLayoutActions()
        let forwardedPostLayoutActions = { (acceptedSeqs: [WorkspaceDescriptor.ID: AcceptedSeq]) in
            zip(plan.postLayoutActions, actionWorkspacesCurrentAtEntry).map { action, currentAtEntry in
                action.forwarded(by: acceptedSeqs, currentAtEntry: currentAtEntry)
            }
        }

        var acceptedSeqs = executeLayoutPlans(
            plan.workspacePlans,
            suppressWindowActivation: plan.effects.suppressWindowActivation
        )
        layoutState.didExecuteEffectPlan = true

        applyEffectVisibility(
            plan, controller: controller,
            activeWorkspaceIds: &currentEffectActiveWorkspaceIds, acceptedSeqs: &acceptedSeqs
        )
        forwardPendingPostLayoutActions(pendingAtEntry, by: acceptedSeqs)

        let activeWorkspaceIdsForFocusValidation = currentEffectActiveWorkspaceIds ?? currentActiveWorkspaceIds()
        for workspaceId in plan.effects.focusValidationWorkspaceIds
            where activeWorkspaceIdsForFocusValidation.contains(workspaceId)
        {
            let preferredRecoveryToken = plan.effects.focusValidationPreferredTokens[workspaceId]
            let generation = FrameEffectTraceContext.captureSessionGeneration
            let start = generation == 0 ? 0 : DispatchTime.now().uptimeNanoseconds
            let before = generation == 0 ? 0 : controller.workspaceManager.worldSeq
            controller.ensureFocusedTokenValid(
                in: workspaceId,
                preferredRecoveryToken: preferredRecoveryToken
            )
            if generation != 0, generation == FrameEffectTraceContext.captureSessionGeneration {
                WorkspacePostLayoutTrace.shared.record(.focusValidation(
                    generation: generation, start: start, end: DispatchTime.now().uptimeNanoseconds,
                    workspace: workspaceId, preferred: preferredRecoveryToken,
                    before: before, after: controller.workspaceManager.worldSeq
                ))
            }
        }

        for postLayoutAction in forwardedPostLayoutActions(acceptedSeqs) {
            postLayoutAction.runIfCurrent(using: controller.workspaceManager)
        }
        controller.scratchpadStacking.resumeRehomedScratchpadStackingAfterFocusHandoff()

        completeEffectPlan(plan, controller: controller)
    }

    private func applyEffectVisibility(
        _ plan: EffectPlan,
        controller: WMController,
        activeWorkspaceIds: inout Set<WorkspaceDescriptor.ID>?,
        acceptedSeqs: inout [WorkspaceDescriptor.ID: AcceptedSeq]
    ) {
        if plan.effects.visibility != nil {
            let resolvedActiveWorkspaceIds = activeWorkspaceIds ?? currentActiveWorkspaceIds()
            activeWorkspaceIds = resolvedActiveWorkspaceIds
            controller.withRuntimeFrameJobCancellationSuppressed {
                controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: resolvedActiveWorkspaceIds)
                restoreWorkspaceInactiveFloatingWindows(activeWorkspaceIds: resolvedActiveWorkspaceIds)
                hideInactiveWorkspaces(activeWorkspaceIds: resolvedActiveWorkspaceIds)
            }
            for workspaceId in Array(acceptedSeqs.keys) {
                guard let accepted = acceptedSeqs[workspaceId] else { continue }
                acceptedSeqs[workspaceId] = AcceptedSeq(
                    after: controller.workspaceManager.worldSeq,
                    domains: accepted.domains
                )
            }
        }
    }

    private func completeEffectPlan(_ plan: EffectPlan, controller: WMController) {
        if plan.effects.markInitialRefreshComplete {
            layoutState.hasCompletedInitialRefresh = true
        }

        if plan.effects.drainDeferredCreatedWindows {
            controller.axEventHandler.drainDeferredCreatedWindows()
        }

        if plan.effects.subscribeManagedWindows {
            controller.axEventHandler.subscribeToManagedWindows()
        }
        workspaceSwipe.warmPreviews()
    }
}

extension LayoutRefreshController {
    @discardableResult
    func executeLayoutPlan(_ plan: WorkspaceLayoutPlan) -> Bool {
        executeLayoutPlanReturningAcceptedSeq(plan, suppressWindowActivation: false) != nil
    }

    func executeLayoutPlanReturningAcceptedSeq(
        _ plan: WorkspaceLayoutPlan,
        suppressWindowActivation: Bool = false
    ) -> AcceptedSeq? {
        if carriedWindowDrawStamp?.workspaceId == plan.workspaceId {
            carriedWindowDrawStamp = nil
        }
        guard let controller else { return nil }
        guard plan.sessionPatch.plannedSeq == 0
            || controller.workspaceManager.isSeqCurrent(
                plan.sessionPatch.plannedSeq,
                for: plan.workspaceId,
                domains: .layoutCommit.union(.focusCommit)
            )
        else {
            return nil
        }
        if let disposition = plan.dwindleAnimationTargetDisposition,
           !dwindleHandler.canAcceptAnimationTarget(
               disposition,
               workspaceId: plan.workspaceId,
               monitor: plan.monitor
           )
        {
            return nil
        }
        controller.workspaceManager.quietArrivalTokens.subtract(plan.quietArrivalTokens)
        return acceptLayoutPlan(plan, suppressWindowActivation: suppressWindowActivation, controller: controller)
    }

    private func acceptLayoutPlan(
        _ plan: WorkspaceLayoutPlan,
        suppressWindowActivation: Bool,
        controller: WMController
    ) -> AcceptedSeq {
        controller.niriEdgePictures.reconcile(plan)
        applyLayoutMutations(plan, controller: controller)
        publishAcceptedLayoutSurfaces(plan, controller: controller)
        controller.niriLayoutHandler.followOverflowMessage(in: plan.workspaceId)
        controller.niriLayoutHandler.scheduleOverflowCheck()
        if let disposition = plan.dwindleAnimationTargetDisposition {
            acceptDwindleAnimationTarget(
                disposition,
                workspaceId: plan.workspaceId,
                displayId: plan.monitor.displayId,
                plannedSeq: controller.workspaceManager.worldSeq
            )
        }
        if !plan.animationDirectives.isEmpty {
            applyAnimationDirectives(
                plan.animationDirectives,
                workspaceId: plan.workspaceId,
                focusSeqAccepted: true,
                suppressWindowActivation: suppressWindowActivation,
                controller: controller
            )
        }
        if !plan.isAnimationTick {
            controller.surfaceReconciler.noteInvalidation(plan.isInteractiveMove ? .layoutEdge : .full)
        }
        return AcceptedSeq(
            after: controller.workspaceManager.worldSeq,
            domains: .layoutCommit.union(.focusCommit)
        )
    }
}
