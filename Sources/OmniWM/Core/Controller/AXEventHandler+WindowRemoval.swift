// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension AXEventHandler {
    func handleRemoved(
        pid: pid_t,
        winId: Int,
        axRef: AXWindowRef? = nil,
        callbackGeneration: UInt64? = nil
    ) {
        guard let windowId = UInt32(exactly: winId) else { return }
        if let axRef,
           !acceptsManagedDestroyCallback(
               .init(token: .init(pid: pid, windowId: winId), axRef: axRef),
               callbackGeneration: callbackGeneration
           ) { return }
        AXWindowService.invalidateCachedTitle(windowId: windowId)
        rejectDeferredReplacement(windowId: windowId)
        removeDeferredCreatedWindow(windowId)
        handleWindowDestroyed(
            windowId: windowId,
            pidHint: pid,
            expectedWindow: axRef,
            callbackGeneration: callbackGeneration,
            evidence: .transientLifecycle
        )
    }

    private func acceptsManagedDestroyCallback(
        _ identity: AXManagedWindowIdentity, callbackGeneration: UInt64?
    ) -> Bool {
        let token = identity.token
        let axRef = identity.axRef
        let windowId = UInt32(token.windowId)
        switch managedWindowDestroyDisposition(windowId: token.windowId, axRef: axRef) {
        case .current:
            return true
        case .stale:
            recordStaleDestroyCallback(identity, callbackGeneration: callbackGeneration)
            return false
        case let .waitingIdentityRebindTarget(
            retryGeneration,
            oldWindow,
            newWindow
        ):
            guard cancelDestroyedWaitingManagedWindowIdentityRebind(
                windowId: windowId,
                retryGeneration: retryGeneration,
                oldWindow: oldWindow,
                newWindow: newWindow,
                axRef: axRef
            ) else {
                requestTargetedFullRescan(for: [oldWindow.token.pid, newWindow.token.pid])
                return false
            }
            discardDestroyedIdentityRebindTarget(identity, callbackGeneration: callbackGeneration)
            requestTargetedFullRescan(for: [oldWindow.token.pid, newWindow.token.pid])
            return false
        case let .pendingIdentityRebindTarget(
            retryGeneration,
            executionOwner,
            oldWindow,
            newWindow
        ):
            if deferDestroyedPendingManagedWindowIdentityRebind(
                execution: .init(
                    windowId: windowId,
                    generation: retryGeneration,
                    executionOwner: executionOwner
                ),
                oldWindow: oldWindow,
                newWindow: newWindow,
                axRef: axRef
            ) {
                discardDestroyedIdentityRebindTarget(identity, callbackGeneration: callbackGeneration)
                requestTargetedFullRescan(for: [oldWindow.token.pid, newWindow.token.pid])
                return false
            }
            requestTargetedFullRescan(for: [oldWindow.token.pid, newWindow.token.pid])
            return false
        }
    }

    private func recordStaleDestroyCallback(
        _ identity: AXManagedWindowIdentity, callbackGeneration: UInt64?
    ) {
        let token = identity.token
        let axRef = identity.axRef
        WindowAdmissionTrace.record(
            .init(
                action: .admissionIgnored,
                pid: token.pid,
                windowId: token.windowId,
                reason: "stale_destroy_callback",
                callbackGeneration: callbackGeneration,
                axRef: axRef
            )
        )
    }

    private func discardDestroyedIdentityRebindTarget(
        _ identity: AXManagedWindowIdentity, callbackGeneration: UInt64?
    ) {
        let token = identity.token
        let axRef = identity.axRef
        let windowId = UInt32(token.windowId)
        AXWindowService.invalidateCachedTitle(windowId: windowId)
        discardCreatePlacementContext(windowId: windowId)
        WindowAdmissionTrace.record(
            .init(
                action: .admissionDisappeared,
                pid: token.pid,
                windowId: token.windowId,
                reason: "identity_rebind_target_destroyed",
                callbackGeneration: callbackGeneration,
                axRef: axRef
            )
        )
    }

    func handleRemoved(token: WindowToken) {
        handleRemoved(token: token, evidence: .transientLifecycle)
    }

    func handleRemoved(
        token: WindowToken, evidence: WindowDestroyEvidence, destroyedAXWindow: AXWindowRef? = nil,
        focusedChild: WindowToken? = nil
    ) {
        guard let controller else { return }
        guard let entry = controller.workspaceManager.entry(for: token) else {
            discardRemovedWindowRuntimeState(token)
            scheduleWindowRuleReevaluationIfNeeded(targets: [.pid(token.pid)])
            return
        }

        if handleNativeFullscreenDestroy(token, evidence: evidence) {
            discardRemovedWindowRuntimeState(token)
            return
        }

        let usesTopmostFocus = controller.usesTopmostFocus
        let followsMissingFocus = missingFocusCloseCandidate == token
        if followsMissingFocus { missingFocusCloseCandidate = nil }
        let lostChildFocus = focusedChild != nil && controller.workspaceManager.nativeFocusOwner == .none
        let wasFocused = lostChildFocus || followsMissingFocus
            || controller.workspaceManager.nativeManagedFocusToken == token
            || pendingTopmostFocus(controller) == token
        let recovery = prepareManagedWindowRemoval(
            entry, destroyedAXWindow: destroyedAXWindow, suppressRecovery: usesTopmostFocus
        )
        retireManagedWindow(
            entry,
            reason: .destroyed(
                shouldRecoverFocus: recovery.shouldRecoverFocus,
                allowsPreferredRecoveryToken: recovery.prefersLayoutFocus
            ),
            suppressWindowActivation: usesTopmostFocus
        )
        if usesTopmostFocus, wasFocused {
            if followsMissingFocus,
               controller.intentLedger.activeManagedRequest == nil,
               controller.workspaceManager.nativeFocusOwner == .external(pid: token.pid, windowId: nil)
            {
                controller.workspaceManager.clearNativeFocusOwner()
            }
            recoverTopmostFocusAfterClose(entry, focusedChild: focusedChild, controller: controller)
        }
        scheduleWindowRuleReevaluationIfNeeded(targets: [.pid(token.pid)])
    }

    private func recoverTopmostFocusAfterClose(
        _ entry: WindowState, focusedChild: WindowToken?, controller: WMController
    ) {
        guard controller.intentLedger.activeManagedRequest == nil,
              !controller.shouldSuppressManagedFocusRecovery,
              isWorkspaceActive(entry.workspaceId),
              !controller.workspaceManager.hasPendingNativeFullscreenTransition(in: entry.workspaceId)
        else { return }

        let frontmostPID = frontmostApplicationPIDProvider()
        let hasNewMouseFocus = mouseIntentSinceManagedFocus
            && !hasRecentMouseFocusIntent(for: entry.token)
            && focusedChild.map { hasRecentMouseFocusIntent(for: $0) } != true
            && hasRecentMouseFocusIntent(forPID: frontmostPID ?? entry.pid)
        guard !hasNewMouseFocus,
              let next = topmostRecoveryWindows()?.first(where: {
                  $0 != entry.token && isEligibleTopmostFocusWindow($0, controller: controller)
              })
        else { return }
        requestTopmostFocus(next, controller: controller)
    }

    func topmostRecoveryWindows() -> [WindowToken]? {
        // Retry a failed read once. A full rescan could restore focus from history instead.
        frontToBackWindowProvider() ?? frontToBackWindowProvider()
    }

    func isEligibleTopmostFocusWindow(_ token: WindowToken, controller: WMController) -> Bool {
        guard let entry = controller.workspaceManager.entry(for: token) else { return false }
        return isWorkspaceActive(entry.workspaceId)
            && controller.isManagedWindowDisplayable(entry)
            && !controller.isManagedWindowSuspendedForNativeFullscreen(token)
            && !controller.workspaceManager.hasPendingNativeFullscreenTransition(in: entry.workspaceId)
            && controller.canFocusWindow(pid: token.pid, windowId: token.windowId)
    }

    private func discardRemovedWindowRuntimeState(_ token: WindowToken) {
        clearTerminalFrameFailure(windowId: token.windowId)
        if let windowId = UInt32(exactly: token.windowId) {
            cancelCreatedWindowRetry(windowId: windowId)
        }
        guard let controller else { return }
        if controller.workspaceManager.entry(forWindowId: token.windowId) == nil {
            controller.axManager.removeWindowLedgerState(pid: token.pid, windowId: token.windowId)
            controller.axManager.bindManagedWindows(
                controller.workspaceManager.entries(forPid: token.pid)
            )
        }
        requestTargetedFullRescan(for: [token.pid])
    }

    private func prepareManagedWindowRemoval(
        _ entry: WindowState, destroyedAXWindow: AXWindowRef?, suppressRecovery: Bool
    ) -> (shouldRecoverFocus: Bool, prefersLayoutFocus: Bool) {
        guard let controller else { return (false, false) }
        let manager = controller.workspaceManager
        if suppressRecovery { endWindowCloseFocusRecovery(reason: "script_focus_policy") }
        let shouldRecoverFocus = !suppressRecovery && manager.nativeManagedFocusToken == entry.token
        let closeRecoveryArmed: Bool
        if shouldRecoverFocus {
            closeRecoveryArmed = beginWindowCloseFocusRecovery(
                in: entry.workspaceId,
                closedToken: entry.token
            )
        } else {
            _ = activeWindowCloseFocusRecoveryWorkspaceId()
            closeRecoveryArmed = false
        }
        let layoutType = manager.descriptor(for: entry.workspaceId)
            .map { controller.settings.workspaces.layoutType(for: $0.name) } ?? .defaultLayout
        guard layoutType != .dwindle,
              let monitor = manager.monitor(for: entry.workspaceId),
              manager.activeWorkspace(on: monitor.id)?.id == entry.workspaceId
        else {
            return (shouldRecoverFocus, closeRecoveryArmed)
        }
        if let current = entry.axRef,
           destroyedAXWindow.map({ sameAXWindowIdentity(current, $0) }) != true,
           controller.niriEngine?.findNode(for: entry.token, in: entry.workspaceId)?.isHiddenInTabbedMode != true
        {
            controller.layoutRefreshController.startWindowCloseAnimation(entry: entry, monitor: monitor)
        }
        if closeRecoveryArmed, entry.mode == .tiling,
           let previous = manager.focusSession.windowFocusHistory.first(where: { $0 != entry.token }),
           let floating = manager.entry(for: previous),
           floating.workspaceId == entry.workspaceId, floating.mode == .floating,
           controller.isManagedWindowDisplayable(floating)
        {
            manager.rememberFocus(previous, in: entry.workspaceId)
            return (shouldRecoverFocus, false)
        }
        return (shouldRecoverFocus, closeRecoveryArmed)
    }
}
