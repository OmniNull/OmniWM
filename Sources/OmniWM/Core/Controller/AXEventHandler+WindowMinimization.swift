// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation

extension AXEventHandler {
    func handleWindowMinimized(pid: pid_t, axRef: AXWindowRef, minimized: Bool, sequence: UInt64 = 0) {
        guard let controller else { return }
        let token = canonicalObservedWindowToken(pid: pid, axRef: axRef)
        let entry = controller.workspaceManager.entry(for: token)
        guard let entry, let entryAXRef = entry.axRef, CFEqual(entryAXRef.element, axRef.element) else {
            recordPendingRebindMinimization(axRef: axRef, isMinimized: minimized, sequence: sequence)
            guard entry == nil else { return }
            if minimized {
                controller.workspaceManager.clearExternalFocusIdentity(matching: token)
            }
            if controller.layoutRefreshController.layoutState.activeFullEnumerationCount > 0 {
                controller.workspaceManager.noteInvalidation(workspaceId: nil, domains: .layout)
                requestTargetedFullRescan(for: [pid])
            }
            return
        }
        updateWindowMinimizedState(minimized, token: token)
        if !minimized, entry.mode == .floating {
            requestTargetedFullRescan(for: [pid])
        }
        if !minimized, frontmostApplicationPIDProvider() == pid {
            handleAppActivation(pid: pid, source: .focusedWindowChanged)
        }
    }

    private func recordPendingRebindMinimization(axRef: AXWindowRef, isMinimized: Bool, sequence: UInt64) {
        guard let windowId = UInt32(exactly: axRef.windowId),
              var state = admissionRetryStateByWindowId[windowId],
              case .running = state.executionPhase,
              !state.identityRebindTargetDestroyed,
              case let .identityRebind(_, target, .some, _, _, _) = state.trigger,
              sameAXWindowIdentity(target.axRef, axRef)
        else { return }
        state.rebindMinimization = WindowMinimizationObservation(isMinimized: isMinimized, sequence: sequence)
        admissionRetryStateByWindowId[windowId] = state
    }

    @discardableResult
    func updateWindowMinimizedState(
        _ minimized: Bool,
        token: WindowToken,
        source: WMEventSource = .ax,
        requestRefresh: Bool = true
    ) -> Bool {
        guard let controller,
              controller.workspaceManager.setWindowMinimized(minimized, token: token, source: source)
        else { return false }
        refreshWindowNativeSuppression(
            token: token,
            reason: minimized ? .windowMinimized : .windowDeminiaturized,
            requestRefresh: requestRefresh
        )
        return true
    }

    @discardableResult
    func updateWindowNativeWithdrawalState(
        _ withdrawn: Bool,
        token: WindowToken,
        source: WMEventSource = .ax,
        requestRefresh: Bool = true
    ) -> Bool {
        guard let controller,
              let observed = controller.workspaceManager.withEntry(token, {
                  (isMinimized: $0.observedState.isMinimized, isNativeFullscreen: $0.observedState.isNativeFullscreen)
              }),
              !withdrawn || (!controller.workspaceManager.isAppHidden(token)
                  && !observed.isMinimized && !observed.isNativeFullscreen),
              controller.workspaceManager.setWindowNativeWithdrawn(withdrawn, token: token, source: source)
        else { return false }
        if withdrawn, controller.workspaceManager.hiddenState(for: token) != nil,
           !focusLossRescans.heldByWindowId.values.contains(where: { $0.appPIDs.contains(token.pid) })
        {
            requestTargetedFullRescan(for: [token.pid])
        }
        refreshWindowNativeSuppression(
            token: token,
            reason: withdrawn ? .windowWithdrawn : .windowReopened,
            requestRefresh: requestRefresh
        )
        if !withdrawn, let intent = controller.intentLedger.lastIntent(where: { intent in
            guard intent.phase == .pending, case let .appRevealFocus(payload) = intent.kind else { return false }
            return payload.token == token && payload.coordinatedAppGenerations.isEmpty
        }) {
            controller.windowActionHandler.completeAppRevealFocus(intentId: intent.id)
        }
        return true
    }

    private func refreshWindowNativeSuppression(
        token: WindowToken,
        reason: RefreshReason,
        requestRefresh: Bool
    ) {
        guard let controller, let entry = controller.workspaceManager.entry(for: token) else { return }
        let suppressed = entry.observedState.isNativeSuppressed
        if suppressed {
            controller.layoutRefreshController.cancelPendingScratchpadReveal(for: token)
            controller.dwindleLayoutHandler.groupReveals.cancelPendingGroupReveal(for: token)
            if let request = controller.intentLedger.activeManagedRequest, request.token == token {
                _ = controller.cancelManagedFocusRequest(request)
            }
            controller.intentLedger.discardPendingFocus(token)
            let slideAlreadyPlanned = controller.isNiriStrip(entry.workspaceId)
                && controller.niriLayoutHandler.laidOutExclusions[entry.workspaceId]?.contains(token) == true
            if !slideAlreadyPlanned {
                controller.layoutRefreshController.cancelActiveAnimations(for: entry.workspaceId)
            }
        }
        if entry.axRef != nil { controller.axManager.setWindowNativeSuppressed(suppressed, token: token) }
        if requestRefresh, !suppressed {
            controller.reconcileDisplayableScratchpadMember(token)
        }
        controller.mouseEventHandler.handleAppVisibilityChanged()
        controller.windowActionHandler.refreshOverviewProjection(affectedWorkspaceIds: [entry.workspaceId])
        if requestRefresh {
            controller.layoutRefreshController.requestVisibilityRefresh(
                reason: reason,
                affectedWorkspaceIds: [entry.workspaceId]
            )
        }
        controller.surfaceReconciler.noteWorldChanged()
        controller.windowSwitcherControllerStorage?.refreshWindows()
    }
}
