// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
extension AXEventHandler {
    func cleanupFocusStateForTerminatedApp(pid: pid_t) {
        guard let controller else { return }

        cleanupAdmissionStateForTerminatedApp(pid: pid)
        admissionQuarantineByWindowId = admissionQuarantineByWindowId.filter { $0.value.token.pid != pid }
        terminalFrameFailureStateByWindowId = terminalFrameFailureStateByWindowId.filter { windowId, _ in
            controller.workspaceManager.entry(forWindowId: windowId)?.pid != pid
        }
        clearManagedReplacementFocusTransactions(pid: pid, reason: "app_terminated")
        let entries = controller.workspaceManager.entries(forPid: pid)
        for entry in entries {
            clearManagedFocusState(
                matching: entry.token,
                workspaceId: controller.workspaceManager.workspace(for: entry.token) ?? entry.workspaceId
            )
        }

        if let activeRequest = controller.intentLedger.activeManagedRequest,
           activeRequest.token.pid == pid
        {
            clearManagedFocusState(
                matching: activeRequest.token,
                workspaceId: activeRequest.workspaceId
            )
        }

        controller.workspaceManager.clearExternalFocusIdentity(pid: pid)
    }

    func handleAppTerminationFocusActivation(
        pid: pid_t,
        source: ActivationEventSource,
        origin: ActivationCallOrigin,
        callbackGeneration: UInt64?
    ) -> Bool {
        guard origin == .external, let controller else { return false }
        if let open = controller.intentLedger.openAppTerminationFocusRecovery() {
            return handleExistingAppTerminationFocusActivation(pid: pid, open: open, controller: controller)
        }

        guard let departure = appTerminationFocusDeparture(controller: controller),
              departure.token.pid != pid,
              isWorkspaceActive(departure.workspaceId),
              controller.intentLedger.activeManagedRequest == nil,
              !hasTerminationMouseIntent(forPID: pid)
        else { return false }

        let hasEnded = applicationIsTerminatedProvider(departure.token.pid)
        guard let preferredToken = appTerminationFocusCandidate(
            for: departure, hasEnded: hasEnded, controller: controller
        ), controller.usesTopmostFocus || hasEnded || preferredToken.pid != pid
        else {
            return false
        }

        let intent = controller.intentLedger.registerAppTerminationFocusRecovery(
            AppTerminationFocusRecoveryPayload(
                departingToken: departure.token,
                workspaceId: departure.workspaceId,
                preferredToken: preferredToken,
                departedFromFloating: controller.workspaceManager.entry(for: departure.token)?.mode == .floating,
                phase: .verifying(
                    candidatePID: pid,
                    source: source,
                    callbackGeneration: callbackGeneration
                )
            )
        )
        controller.deadlineWheel.schedule(intentId: intent.id, after: .zero)
        return true
    }

    func beginAppTerminationFocusRecovery(
        pid: pid_t,
        fallbackPID: pid_t?
    ) -> (workspaceId: WorkspaceDescriptor.ID, preferredToken: WindowToken)? {
        guard let controller else { return nil }

        if let open = controller.intentLedger.openAppTerminationFocusRecovery(),
           open.payload.departingToken.pid == pid
        {
            return resumeAppTerminationFocusRecovery(open.payload, fallbackPID: fallbackPID, controller: controller)
        }

        guard let departure = appTerminationFocusDeparture(controller: controller),
              departure.token.pid == pid,
              !controller.usesTopmostFocus
              || (controller.intentLedger.activeManagedRequest?.token.pid ?? pid) == pid,
              let preferredToken = appTerminationFocusCandidate(for: departure, hasEnded: true, controller: controller)
        else {
            return nil
        }

        let payload = AppTerminationFocusRecoveryPayload(
            departingToken: departure.token,
            workspaceId: departure.workspaceId,
            preferredToken: preferredToken,
            departedFromFloating: controller.workspaceManager.entry(for: departure.token)?.mode == .floating,
            phase: .recovering(
                fallbackPID: appTerminationFallbackPID(
                    fallbackPID,
                    departingToken: departure.token,
                    preferredToken: preferredToken
                )
            ),
            terminationHandled: true
        )
        let intent = controller.intentLedger.registerAppTerminationFocusRecovery(payload)
        controller.deadlineWheel.schedule(
            intentId: intent.id,
            after: Self.appTerminationFocusRecoveryTimeout
        )
        return (payload.workspaceId, payload.preferredToken)
    }

    private func appTerminationFocusDeparture(
        controller: WMController
    ) -> (token: WindowToken, workspaceId: WorkspaceDescriptor.ID)? {
        let manager = controller.workspaceManager
        if let token = manager.nativeManagedFocusToken ?? manager.activeNativeFullscreenFocusOwnerToken
            ?? pendingTopmostFocus(controller),
           let entry = manager.entry(for: token)
        {
            return (token, entry.workspaceId)
        }
        guard controller.usesTopmostFocus,
              let external = manager.nativeFocusOwner.externalIdentity,
              external.windowId == nil
        else { return nil }
        if let token = missingFocusCloseCandidate, external.pid == token.pid,
           let entry = manager.entry(for: token)
        {
            return (token, entry.workspaceId)
        }
        return nil
    }

    private func appTerminationFocusCandidate(
        for departure: (token: WindowToken, workspaceId: WorkspaceDescriptor.ID),
        hasEnded: Bool,
        controller: WMController
    ) -> WindowToken? {
        if controller.usesTopmostFocus {
            guard isWorkspaceActive(departure.workspaceId),
                  !controller.workspaceManager.hasPendingNativeFullscreenTransition(in: departure.workspaceId),
                  controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange,
                  !controller.isSystemModalFocusActive
            else { return nil }
            return topmostRecoveryWindows()?.first {
                $0.pid != departure.token.pid && isEligibleTopmostFocusWindow($0, controller: controller)
            }
        }
        let manager = controller.workspaceManager
        guard let entry = manager.entry(for: departure.token) else { return nil }
        return appTerminationFocusTarget(for: entry, hasEnded: hasEnded, manager: manager)
    }

    func handleAppTerminationFocusRecoveryDeadline(
        intentId: IntentID,
        payload: AppTerminationFocusRecoveryPayload
    ) {
        guard let controller,
              controller.intentLedger.openAppTerminationFocusRecovery()?.intent.id == intentId
        else {
            return
        }

        switch payload.phase {
        case .verifying:
            verifyAppTerminationRecovery(intentId: intentId, payload: payload, controller: controller)

        case let .recovering(fallbackPID):
            _ = controller.intentLedger.markExpired(id: intentId)
            guard let fallbackPID,
                  frontmostApplicationPIDProvider() == fallbackPID,
                  !controller.usesTopmostFocus
                  || controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange
            else {
                return
            }
            if let activeRequest = controller.intentLedger.activeManagedRequest,
               activeRequest.token != payload.preferredToken,
               activeRequest.token.pid != fallbackPID
            {
                return
            }
            handleAppActivation(
                pid: fallbackPID,
                source: .workspaceDidActivateApplication,
                origin: .external
            )

        case .retiring:
            _ = controller.intentLedger.markExpired(id: intentId)
        }
    }

    func completeAppTerminationFocusRecoveryIfNeeded(_ token: WindowToken) {
        guard let controller,
              let open = controller.intentLedger.openAppTerminationFocusRecovery(),
              open.payload.preferredToken == token
        else {
            return
        }
        let fallbackPID = open.payload.phase.fallbackPID
        controller.intentLedger.updateAppTerminationFocusRecovery(id: open.intent.id) {
            $0.phase = .retiring(fallbackPID: fallbackPID)
        }
        controller.deadlineWheel.schedule(intentId: open.intent.id, after: .zero)
    }

    func preservesAppTerminationRecoveryViewport(
        for token: WindowToken,
        frame preferredFrame: CGRect?,
        in monitorFrame: CGRect
    ) -> Bool {
        guard let controller, !controller.usesTopmostFocus,
              let payload = controller.intentLedger.openAppTerminationFocusRecovery()?.payload,
              payload.preferredToken == token
        else { return false }
        return payload.departedFromFloating || preferredFrame.map { monitorFrame.contains($0) } == true
    }

    func leavesAppTerminationWorkspace(_ token: WindowToken) -> Bool {
        guard let controller, let recovery = controller.intentLedger.openAppTerminationFocusRecovery()?.payload,
              token.pid == recovery.preferredToken.pid,
              token != recovery.preferredToken,
              let workspaceId = controller.workspaceManager.workspace(for: token), workspaceId != recovery.workspaceId
        else { return false }
        return controller.workspaceManager.systemModalFocusToken != token && !hasRecentMouseFocusIntent(for: token)
    }

    private func appTerminationFocusTarget(
        for departing: WindowState,
        hasEnded: Bool,
        manager: WorkspaceManager
    ) -> WindowToken? {
        if hasEnded { return manager.lastUsedToken(in: departing.workspaceId, outside: departing.pid) }
        if departing.mode == .floating {
            guard let target = manager.preferredFocusToken(in: departing.workspaceId),
                  target.pid != departing.pid
            else { return nil }
            return target
        }
        guard manager.nativeFullscreenRecord(for: departing.token)?.transition == .suspended else { return nil }
        return manager.focusSessionSnapshot.tiledFocusHistory.first { token in
            token.pid != departing.pid
                && manager.eligibleFocusCandidate(token, in: departing.workspaceId, mode: .tiling) != nil
                && !manager.isNativeFullscreenSuspended(token)
        }
    }

    private func hasTerminationMouseIntent(forPID pid: pid_t) -> Bool {
        if controller?.usesTopmostFocus == true, !mouseIntentSinceManagedFocus { return false }
        return hasRecentMouseFocusIntent(forPID: pid)
    }

    private func hasExplicitFocusIntent(forPID pid: pid_t) -> Bool {
        hasTerminationMouseIntent(forPID: pid)
            || controller?.intentLedger.activeManagedRequest?.token.pid == pid
    }

    private func appTerminationFallbackPID(
        _ pid: pid_t?,
        departingToken: WindowToken,
        preferredToken: WindowToken
    ) -> pid_t? {
        guard let pid, pid != departingToken.pid, pid != preferredToken.pid else { return nil }
        return pid
    }

    private func cancelAppTerminationFocusRecovery(_ intentId: IntentID) {
        guard let controller else { return }
        _ = controller.intentLedger.cancel(id: intentId)
        controller.deadlineWheel.cancel(intentId: intentId)
    }
}

extension AppTerminationFocusRecoveryPhase {
    fileprivate var candidatePID: pid_t? {
        guard case let .verifying(candidatePID, _, _) = self else { return nil }
        return candidatePID
    }

    fileprivate var fallbackPID: pid_t? {
        switch self {
        case .verifying:
            nil
        case let .recovering(fallbackPID),
             let .retiring(fallbackPID):
            fallbackPID
        }
    }
}

extension AXEventHandler {
    private func handleExistingAppTerminationFocusActivation(
        pid: pid_t,
        open: (intent: Intent, payload: AppTerminationFocusRecoveryPayload),
        controller: WMController
    ) -> Bool {
        if pid == open.payload.preferredToken.pid,
           !controller.usesTopmostFocus || open.payload.phase.candidatePID == nil
        {
            return false
        }
        if hasExplicitFocusIntent(forPID: pid) {
            cancelAppTerminationFocusRecovery(open.intent.id)
            return false
        }
        if pid == open.payload.departingToken.pid {
            return true
        }

        switch open.payload.phase {
        case let .verifying(candidatePID, _, _):
            guard pid == candidatePID else {
                cancelAppTerminationFocusRecovery(open.intent.id)
                return false
            }
            return true

        case let .recovering(fallbackPID):
            guard let fallbackPID else {
                controller.intentLedger.updateAppTerminationFocusRecovery(id: open.intent.id) {
                    $0.phase = .recovering(fallbackPID: pid)
                }
                return true
            }
            guard pid == fallbackPID else {
                cancelAppTerminationFocusRecovery(open.intent.id)
                return false
            }
            return true

        case let .retiring(fallbackPID):
            guard fallbackPID == nil || pid == fallbackPID else {
                cancelAppTerminationFocusRecovery(open.intent.id)
                return false
            }
            return true
        }
    }

    private func resumeAppTerminationFocusRecovery(
        _ pending: AppTerminationFocusRecoveryPayload,
        fallbackPID: pid_t?,
        controller: WMController
    ) -> (workspaceId: WorkspaceDescriptor.ID, preferredToken: WindowToken)? {
        guard !pending.terminationHandled else { return nil }
        let preferredToken = if controller.usesTopmostFocus {
            appTerminationFocusCandidate(
                for: (pending.departingToken, pending.workspaceId), hasEnded: true,
                controller: controller
            )
        } else {
            Optional(pending.preferredToken)
        }
        var payload = pending
        payload.preferredToken = preferredToken ?? pending.preferredToken
        let resolvedFallbackPID = appTerminationFallbackPID(
            fallbackPID,
            departingToken: payload.departingToken,
            preferredToken: payload.preferredToken
        ) ?? appTerminationFallbackPID(
            pending.phase.candidatePID,
            departingToken: payload.departingToken,
            preferredToken: payload.preferredToken
        )
        payload.phase = .recovering(fallbackPID: resolvedFallbackPID)
        payload.terminationHandled = true
        let intent = controller.intentLedger.registerAppTerminationFocusRecovery(payload)
        controller.deadlineWheel.schedule(
            intentId: intent.id,
            after: Self.appTerminationFocusRecoveryTimeout
        )
        return preferredToken.map { (payload.workspaceId, $0) }
    }

    private func verifyAppTerminationRecovery(
        intentId: IntentID,
        payload: AppTerminationFocusRecoveryPayload,
        controller: WMController
    ) {
        guard case let .verifying(candidatePID, source, callbackGeneration) = payload.phase else { return }
        if hasExplicitFocusIntent(forPID: candidatePID) {
            _ = controller.intentLedger.markExpired(id: intentId)
            handleAppActivation(
                pid: candidatePID,
                source: source,
                origin: .appTerminationProbe,
                callbackGeneration: callbackGeneration
            )
            return
        }
        if applicationIsTerminatedProvider(payload.departingToken.pid) {
            var recoveryPayload = payload
            recoveryPayload.phase = .recovering(fallbackPID: candidatePID)
            let recoveryIntent = controller.intentLedger.registerAppTerminationFocusRecovery(
                recoveryPayload
            )
            controller.deadlineWheel.schedule(
                intentId: recoveryIntent.id,
                after: Self.appTerminationFocusRecoveryTimeout
            )
            if !EventIntake.post(
                .application(.terminated(
                    pid: payload.departingToken.pid,
                    frontmostPID: candidatePID
                ))
            ) {
                cancelAppTerminationFocusRecovery(recoveryIntent.id)
            }
            return
        }

        _ = controller.intentLedger.markExpired(id: intentId)
        handleAppActivation(
            pid: candidatePID,
            source: source,
            origin: .appTerminationProbe,
            callbackGeneration: callbackGeneration
        )
    }
}
