// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension WorkspaceManager {
    func persistedHydrationMutation(from hydrationPlan: PersistedRestorePlanner.Plan) -> PersistedHydrationMutation {
        PersistedHydrationMutation(
            workspaceId: hydrationPlan.workspaceId,
            monitorId: hydrationPlan.preferredMonitorId ?? effectiveMonitor(for: hydrationPlan.workspaceId)?.id,
            targetMode: hydrationPlan.targetMode,
            floatingFrame: hydrationPlan.floatingFrame,
            niriPlacement: hydrationPlan.niriPlacement,
            detachedNiriContainerSizingState: hydrationPlan.detachedNiriContainerSizingState
                ?? hydrationPlan.niriPlacement?.column.containerSizingState,
            dwindlePlacement: hydrationPlan.dwindlePlacement,
            consumedKey: hydrationPlan.consumedKey,
            consumedEntry: hydrationPlan.consumedEntry,
            claimSource: hydrationPlan.claimSource,
            reservesEntryForItsTitle: hydrationPlan.reservesEntryForItsTitle,
            isTitleClaim: hydrationPlan.isTitleClaim
        )
    }

    func applyRestoreRefresh(_ plan: RestoreRefreshPlan) {
        if plan.refreshRestoreIntents {
            refreshRestoreIntentsForAllEntries()
            schedulePersistedWindowRestoreCatalogSave()
        }

        let previousWorkspaceId = focusSessionSnapshot.interactionMonitorId
            .flatMap { activeWorkspace(on: $0)?.id }
        let nextWorkspaceId = plan.interactionMonitorId
            .flatMap { activeWorkspace(on: $0)?.id }
        let interactionChanged = focusSessionSnapshot.interactionMonitorId != plan.interactionMonitorId
            || focusSessionSnapshot.previousInteractionMonitorId != plan.previousInteractionMonitorId
        applyRestoreInteractionMonitors(plan)
        if interactionChanged {
            noteFocusInvalidation(
                previousWorkspaceId: previousWorkspaceId,
                currentWorkspaceId: nextWorkspaceId
            )
        }
    }

    func applyTopologyTransition(_ transition: TopologyTransitionPlan) {
        replaceMonitorsForTopologyTransition(with: transition.newMonitors)
        let context = monitorResolutionContext()

        for monitor in context.sortedMonitors {
            guard let workspaceId = transition.visibleAssignments[monitor.id] else { continue }
            _ = setActiveWorkspaceInternal(
                workspaceId,
                on: monitor.id,
                anchorPoint: monitor.workspaceAnchorPoint,
                updateInteractionMonitor: false,
                notify: false,
                context: context
            )
        }

        reconcileConfiguredVisibleWorkspaces(notify: false)
        applyTopologyInteractionState(transition, context: context)
        reconcileInteractionMonitorState(notify: false)
        refreshWindowMonitorReferencesForAllEntries()
        if transition.refreshRestoreIntents {
            refreshRestoreIntentsForAllEntries()
        }
    }
}

extension RestoreIntent {
    mutating func apply(_ hydration: PersistedHydrationMutation) {
        niriPlacement = hydration.niriPlacement
        detachedNiriContainerSizingState = hydration.detachedNiriContainerSizingState
        detachedNiriSizingIsSavedWidth = hydration.detachedNiriContainerSizingState != nil
        dwindlePlacement = hydration.dwindlePlacement
        savedDwindlePath = hydration.dwindlePlacement.map { SavedDwindlePath($0.steps) }
    }
}
