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

    func applyEffectPlan(
        _ plan: EffectPlan,
        controller: WMController,
        waitsForActiveFrameWritesBeforeParking: Bool = true
    ) {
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
            activeWorkspaceIds: &currentEffectActiveWorkspaceIds,
            acceptedSeqs: &acceptedSeqs,
            waitsForActiveFrameWritesBeforeParking: waitsForActiveFrameWritesBeforeParking
        )
        forwardPendingPostLayoutActions(pendingAtEntry, by: acceptedSeqs)

        let activeWorkspaceIdsForFocusValidation = currentEffectActiveWorkspaceIds ?? currentActiveWorkspaceIds()
        if !plan.effects.focusValidationWorkspaceIds.isEmpty, hasKeyboardHandoff(plan.postLayoutActions) {
            applyKeyboardHandoffActions(
                forwardedPostLayoutActions(acceptedSeqs), effects: plan.effects,
                activeWorkspaceIds: activeWorkspaceIdsForFocusValidation, controller: controller
            )
        } else {
            for workspaceId in plan.effects.focusValidationWorkspaceIds
                where activeWorkspaceIdsForFocusValidation.contains(workspaceId)
            {
                validateWorkspaceFocus(
                    in: workspaceId, preferredRecoveryToken: plan.effects.focusValidationPreferredTokens[workspaceId],
                    controller: controller
                )
            }
            for action in forwardedPostLayoutActions(acceptedSeqs) {
                action.runIfCurrent(using: controller.workspaceManager, keyboardFocusController: controller)
            }
        }
        controller.scratchpadStacking.resumeRehomedScratchpadStackingAfterFocusHandoff()

        completeEffectPlan(plan, controller: controller)
    }

    private nonisolated func hasKeyboardHandoff(_ actions: borrowing [RefreshPostLayoutAction]) -> Bool {
        let candidates = actions.span
        for index in candidates.indices where candidates[index].keyboardFocusTarget != nil {
            return true
        }
        return false
    }

    private func applyKeyboardHandoffActions(
        _ actions: borrowing [RefreshPostLayoutAction], effects: borrowing EffectPlanEffects,
        activeWorkspaceIds: Set<WorkspaceDescriptor.ID>, controller: WMController
    ) {
        let swipe = workspaceSwipe
        var deferredFocusAction: Int?
        for workspaceId in effects.focusValidationWorkspaceIds where activeWorkspaceIds.contains(workspaceId) {
            let preferred = effects.focusValidationPreferredTokens[workspaceId]
            if deferredFocusAction == nil, preferred == nil,
               let index = keyboardHandoffIndex(for: workspaceId, in: actions, swipe: swipe, controller: controller)
            {
                deferredFocusAction = index
            } else {
                validateWorkspaceFocus(in: workspaceId, preferredRecoveryToken: preferred, controller: controller)
            }
        }

        for index in actions.indices {
            let action = actions[index]
            if index == deferredFocusAction, let target = action.keyboardFocusTarget,
               controller.workspaceManager.monitorSessionSnapshots[target.monitorId]?.visibleWorkspaceId == target
                   .workspaceId
            {
                if isCurrentKeyboardHandoff(action, target: target, swipe: swipe, controller: controller) {
                    controller.commitWorkspaceFocusCandidate(target.token, in: target.workspaceId, layout: .niri)
                    if controller
                        .focusWindow(target.token, requiresAppliedFocus: true, isFocusRestoration: true) == nil
                    {
                        validateWorkspaceFocus(
                            in: target.workspaceId,
                            preferredRecoveryToken: nil,
                            controller: controller
                        )
                    }
                    action.submitPlacement()
                    continue
                }
                validateWorkspaceFocus(in: target.workspaceId, preferredRecoveryToken: nil, controller: controller)
            }
            action.runIfCurrent(using: controller.workspaceManager, keyboardFocusController: controller)
        }
    }

    private func keyboardHandoffIndex(
        for workspaceId: WorkspaceDescriptor.ID, in actions: borrowing [RefreshPostLayoutAction],
        swipe: borrowing WorkspaceSwipePresentation, controller: WMController
    ) -> Int? {
        let candidates = actions.span
        for index in candidates.indices {
            guard let target = candidates[index].keyboardFocusTarget, target.workspaceId == workspaceId,
                  canOwnWorkspaceFocus(candidates[index], target: target, swipe: swipe, controller: controller)
            else { continue }
            return index
        }
        return nil
    }

    private func canOwnWorkspaceFocus(
        _ action: borrowing RefreshPostLayoutAction,
        target: borrowing RefreshPostLayoutAction.KeyboardFocusTarget,
        swipe: borrowing WorkspaceSwipePresentation, controller: WMController
    ) -> Bool {
        let manager = controller.workspaceManager
        let workspaceId = target.workspaceId
        guard isCurrentKeyboardHandoff(action, target: target, swipe: swipe, controller: controller),
              let name = manager.workspaceCatalog.name(for: workspaceId),
              manager.settings.workspaces.configScriptLayout(for: name) == .niri,
              !manager.hasPendingNativeFullscreenTransition(in: workspaceId), !manager.isAppHidden(target.token)
        else { return false }
        return manager.withEntry(target.token) { entry in
            guard case .external = entry.target else { return false }
            return entry.workspaceId == workspaceId
                && entry.layoutReason == .standard && !entry.observedState.isNativeSuppressed
        } == true
    }

    private func isCurrentKeyboardHandoff(
        _ action: borrowing RefreshPostLayoutAction,
        target: borrowing RefreshPostLayoutAction.KeyboardFocusTarget,
        swipe: borrowing WorkspaceSwipePresentation, controller: WMController
    ) -> Bool {
        let manager = controller.workspaceManager
        guard manager.interactionMonitorId == target.monitorId,
              controller.intentLedger.newestFocusIntentId() == target.focusIntent,
              swipe.ownsKeyboardFocus(target)
        else { return false }
        return action.isCurrent(using: manager)
    }

    private func validateWorkspaceFocus(
        in workspaceId: WorkspaceDescriptor.ID, preferredRecoveryToken: WindowToken?, controller: WMController
    ) {
        let generation = FrameEffectTraceContext.captureSessionGeneration
        let start = generation == 0 ? 0 : DispatchTime.now().uptimeNanoseconds
        let before = generation == 0 ? 0 : controller.workspaceManager.worldSeq
        controller.ensureFocusedTokenValid(in: workspaceId, preferredRecoveryToken: preferredRecoveryToken)
        if generation != 0, generation == FrameEffectTraceContext.captureSessionGeneration {
            WorkspacePostLayoutTrace.shared.record(.focusValidation(
                generation: generation, start: start, end: DispatchTime.now().uptimeNanoseconds,
                workspace: workspaceId, preferred: preferredRecoveryToken,
                before: before, after: controller.workspaceManager.worldSeq
            ))
        }
    }

    private func applyEffectVisibility(
        _ plan: EffectPlan,
        controller: WMController,
        activeWorkspaceIds: inout Set<WorkspaceDescriptor.ID>?,
        acceptedSeqs: inout [WorkspaceDescriptor.ID: AcceptedSeq],
        waitsForActiveFrameWritesBeforeParking: Bool
    ) {
        if plan.effects.visibility != nil {
            let resolvedActiveWorkspaceIds = activeWorkspaceIds ?? currentActiveWorkspaceIds()
            activeWorkspaceIds = resolvedActiveWorkspaceIds
            controller.withRuntimeFrameJobCancellationSuppressed {
                controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: resolvedActiveWorkspaceIds)
                _ = restoreWorkspaceInactiveFloatingWindows(activeWorkspaceIds: resolvedActiveWorkspaceIds)
                let restoredFloatingWindowNeedsWait = resolvedActiveWorkspaceIds.contains { workspaceId in
                    controller.workspaceManager.floatingEntries(in: workspaceId).contains { entry in
                        entry.axRef != nil && controller.axManager.isAwaitingFrameWrite(entry.windowId)
                    }
                }
                hideInactiveWorkspaces(
                    activeWorkspaceIds: resolvedActiveWorkspaceIds,
                    waitsForActiveFrameWritesBeforeParking: waitsForActiveFrameWritesBeforeParking
                        || restoredFloatingWindowNeedsWait
                        || destinationSkyLightPlacementRequiresFrameWait
                )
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
        controller.niriEdgePictures.reconcile(
            plan, observingRevealsWith: controller.axEventHandler, checkingSizesWith: controller.axManager
        )
        applyLayoutMutations(plan, controller: controller)
        publishAcceptedLayoutSurfaces(plan, controller: controller)
        controller.niriLayoutHandler.followColumnMessage(in: plan.workspaceId)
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
