// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension WorkspaceManager {
    func noteInvalidation(for event: WMEvent, plan: borrowing ActionPlan) {
        switch event.reconcileDomain {
        case .window: noteWindowInvalidation(for: event, plan: plan)
        case .focus: noteFocusEventInvalidation(for: event)
        case .session: noteSessionEventInvalidation(for: event)
        case .viewport: break
        }
    }

    private func noteHiddenStateInvalidation(
        _ hiddenState: HiddenState?,
        of token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID
    ) {
        invalidateWindowGeometry(for: token)
        let isLayoutEdge = switch hiddenState?.reason {
        case .none,
             .layoutTransient:
            !isScratchpadToken(token) && windowQueries.layoutReason(for: token) == .standard
        case .workspaceInactive,
             .scratchpad:
            false
        }
        noteInvalidation(
            workspaceId: workspaceId,
            domains: [.workspace, .layout, .focus],
            surfaceScope: isLayoutEdge ? .layoutEdge : .full
        )
    }

    private func noteReplacementInvalidation(
        in workspaceId: WorkspaceDescriptor.ID,
        restoredTo restoredWorkspaceId: WorkspaceDescriptor.ID?,
        barsOnly: Bool,
        utilityChanged: Bool
    ) {
        var domains: InvalidationDomain = restoredWorkspaceId == nil ? .focus : [.layout, .focus]
        if utilityChanged { domains.insert(.windowRole) }
        noteInvalidation(
            workspaceId: workspaceId,
            domains: domains,
            surfaceScope: barsOnly && restoredWorkspaceId == nil ? .bars : .full
        )
        if let restoredWorkspaceId, restoredWorkspaceId != workspaceId {
            noteInvalidation(workspaceId: restoredWorkspaceId, domains: domains)
        }
    }

    private func noteWindowInvalidation(for event: WMEvent, plan: borrowing ActionPlan) {
        switch event {
        case let .windowAdmitted(_, workspaceId, _, _, _, _, _, _, _, _, _, _),
             let .windowModeChanged(_, workspaceId, _, _, _):
            noteInvalidation(workspaceId: workspaceId, domains: [.workspace, .layout, .focus])

        case let .windowMinimizedChanged(token, workspaceId, _, _),
             let .windowNativeWithdrawalChanged(token, workspaceId, _, _),
             let .windowRekeyed(token, _, workspaceId, _, _, _, _, _):
            noteGeometryTransition(for: token, in: workspaceId, domains: [.workspace, .layout, .focus])

        case let .managedReplacementMetadataChanged(_, workspaceId, _, _, barsOnly, utilityChanged, _):
            noteReplacementInvalidation(
                in: workspaceId, restoredTo: plan.persistedHydration?.workspaceId, barsOnly: barsOnly,
                utilityChanged: utilityChanged
            )

        case let .hiddenStateChanged(token, workspaceId, _, hiddenState, _):
            noteHiddenStateInvalidation(hiddenState, of: token, in: workspaceId)

        case let .floatingGeometryUpdated(_, workspaceId, _, _, _, _, _),
             let .hostedWindowGeometryObserved(_, workspaceId, _, _, _):
            noteInvalidation(
                workspaceId: workspaceId,
                domains: [.workspace, .layout],
                surfaceScope: .border
            )

        case let .floatingStateChanged(_, workspaceId, _, _),
             let .manualLayoutOverrideChanged(_, workspaceId, _, _),
             let .layoutOperationPerformed(workspaceId, _, _):
            noteInvalidation(workspaceId: workspaceId, domains: .layout)

        case .niriPlacementsResolved,
             .dwindlePlacementsResolved,
             .topLevelInventoryObserved,
             .windowAdmissionHintsChanged:
            break

        case let .hiddenApplicationsChanged(_, affectedWorkspaceIds, _):
            noteInvalidation(
                workspaceIds: affectedWorkspaceIds,
                domains: [.workspace, .layout, .focus, .fullscreen]
            )

        case let .appVisibilityInvalidated(pid, affectedWorkspaceIds, _):
            borderBoundsObservation.applicationChanged(pid)
            noteInvalidation(workspaceIds: affectedWorkspaceIds, domains: [.focus])

        case let .workspaceAssigned(_, fromWorkspaceId, toWorkspaceId, _, _):
            noteInvalidation(workspaceId: toWorkspaceId, domains: [.workspace, .layout, .focus])
            if let fromWorkspaceId {
                noteInvalidation(workspaceId: fromWorkspaceId, domains: [.workspace, .layout, .focus])
            }

        case let .windowRemoved(token, workspaceId, _):
            noteGeometryTransition(for: token, in: workspaceId ?? windowQueries.entry(for: token)?.workspaceId)

        case let .nativeFullscreenTransition(token, workspaceId, _, _, _):
            noteNativeFullscreenInvalidation(for: token, in: workspaceId)

        default: preconditionFailure("Expected a Window event")
        }
    }

    private func noteNativeFullscreenInvalidation(for token: WindowToken, in workspaceId: WorkspaceDescriptor.ID) {
        // A window can keep its ID across Spaces without sending a title change notification.
        if let windowId = UInt32(exactly: token.windowId) {
            AXWindowService.invalidateCachedTitle(windowId: windowId)
        }
        noteGeometryTransition(for: token, in: workspaceId)
    }

    private func invalidateWindowGeometry(for token: WindowToken) {
        borderBoundsObservation.windowChanged(token.windowId)
        invalidateScriptWindowGeometry(token.windowId)
    }

    private func noteGeometryTransition(
        for token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID?,
        domains: InvalidationDomain = [.workspace, .layout, .focus, .fullscreen]
    ) {
        invalidateWindowGeometry(for: token)
        noteInvalidation(workspaceId: workspaceId, domains: domains)
    }

    private func noteFocusEventInvalidation(for event: WMEvent) {
        switch event {
        case let .managedFocusRequested(_, workspaceId, _, _, _),
             let .managedFocusConfirmed(_, workspaceId, _, _, _):
            noteInvalidation(workspaceId: workspaceId, domains: .focus)

        case let .managedFocusCancelled(token, workspaceId, _, _):
            noteInvalidation(
                workspaceId: workspaceId ?? token.flatMap { windowQueries.entry(for: $0)?.workspaceId },
                domains: .focus
            )

        case let .focusRemembered(_, workspaceId, _, _),
             let .focusFallbackRemembered(_, workspaceId, _, _):
            noteInvalidation(workspaceId: workspaceId, domains: .focus)

        case .focusForgotten,
             .interactionMonitorChanged,
             .nativeFullscreenPlaceholderSelected,
             .suppressedFocusChanged,
             .systemModalFocusChanged,
             .workspaceFocusCleared:
            break

        case .focusLeaseChanged:
            noteInvalidation(workspaceId: nil, domains: .focus, surfaceScope: .border)

        case .nativeFocusOwnerChanged:
            noteInvalidation(workspaceId: nil, domains: .focus, surfaceScope: .border)

        default: preconditionFailure("Expected a FocusEvent event")
        }
    }

    private func noteSessionEventInvalidation(for event: WMEvent) {
        switch event {
        case .scratchpadMembershipChanged,
             .scratchpadRevealChanged,
             .spaceTopologyChanged,
             .userCommand,
             .visibleWorkspacesChanged:
            break
        case .topologyChanged,
             .activeSpaceChanged,
             .systemSleep,
             .systemWake:
            invalidateAllScriptWindowGeometry()
            noteInvalidation(workspaceId: nil, domains: [.workspace, .layout, .focus, .fullscreen])
        default: preconditionFailure("Expected a SessionEvent event")
        }
    }

    func eventRequiresRuntimeInvalidation(_ event: WMEvent) -> Bool {
        event.requiresRuntimeInvalidation
    }

    func invalidateLayout(for ids: Set<WorkspaceDescriptor.ID>) {
        noteInvalidation(workspaceIds: ids, domains: .layout)
    }

    func invalidateAllLayouts() {
        noteInvalidation(workspaceId: nil, domains: .layout)
    }
}
