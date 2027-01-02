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
        controller.axManager.releasedWindows.forget(pid)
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

        let manager = controller.workspaceManager
        guard let departingToken = manager.nativeManagedFocusToken ?? manager.activeNativeFullscreenFocusOwnerToken,
              departingToken.pid != pid,
              let departingEntry = manager.entry(for: departingToken),
              let monitorId = manager.monitorId(for: departingEntry.workspaceId),
              manager.activeWorkspace(on: monitorId)?.id == departingEntry.workspaceId,
              controller.intentLedger.activeManagedRequest == nil,
              !hasRecentMouseFocusIntent(forPID: pid)
        else {
            return false
        }
        let hasEnded = applicationIsTerminatedProvider(departingToken.pid)
        guard let preferredToken = appTerminationFocusTarget(for: departingEntry, hasEnded: hasEnded, manager: manager),
              hasEnded || preferredToken.pid != pid
        else {
            return false
        }

        let intent = controller.intentLedger.registerAppTerminationFocusRecovery(
            AppTerminationFocusRecoveryPayload(
                departingToken: departingToken,
                workspaceId: departingEntry.workspaceId,
                preferredTiledToken: preferredToken,
                departedFromFloating: departingEntry.mode == .floating,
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

        let manager = controller.workspaceManager
        guard let departingToken = manager.nativeManagedFocusToken ?? manager.activeNativeFullscreenFocusOwnerToken,
              departingToken.pid == pid,
              let departingEntry = manager.entry(for: departingToken),
              let preferredTiledToken = appTerminationFocusTarget(for: departingEntry, hasEnded: true, manager: manager)
        else {
            return nil
        }

        let payload = AppTerminationFocusRecoveryPayload(
            departingToken: departingToken,
            workspaceId: departingEntry.workspaceId,
            preferredTiledToken: preferredTiledToken,
            departedFromFloating: departingEntry.mode == .floating,
            phase: .recovering(
                fallbackPID: appTerminationFallbackPID(
                    fallbackPID,
                    departingToken: departingToken,
                    preferredTiledToken: preferredTiledToken
                )
            ),
            terminationHandled: true
        )
        let intent = controller.intentLedger.registerAppTerminationFocusRecovery(payload)
        controller.deadlineWheel.schedule(
            intentId: intent.id,
            after: Self.appTerminationFocusRecoveryTimeout
        )
        return (payload.workspaceId, payload.preferredTiledToken)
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
                  frontmostApplicationPIDProvider() == fallbackPID
            else {
                return
            }
            if let activeRequest = controller.intentLedger.activeManagedRequest,
               activeRequest.token != payload.preferredTiledToken,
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
              open.payload.preferredTiledToken == token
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
        guard let payload = controller?.intentLedger.openAppTerminationFocusRecovery()?.payload,
              payload.preferredTiledToken == token
        else { return false }
        return payload.departedFromFloating || preferredFrame.map { monitorFrame.contains($0) } == true
    }

    func leavesAppTerminationWorkspace(_ token: WindowToken) -> Bool {
        guard let controller, let recovery = controller.intentLedger.openAppTerminationFocusRecovery()?.payload,
              token.pid == recovery.preferredTiledToken.pid,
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

    private func hasExplicitFocusIntent(forPID pid: pid_t) -> Bool {
        hasRecentMouseFocusIntent(forPID: pid)
            || controller?.intentLedger.activeManagedRequest?.token.pid == pid
    }

    private func appTerminationFallbackPID(
        _ pid: pid_t?,
        payload: AppTerminationFocusRecoveryPayload
    ) -> pid_t? {
        appTerminationFallbackPID(
            pid,
            departingToken: payload.departingToken,
            preferredTiledToken: payload.preferredTiledToken
        )
    }

    private func appTerminationFallbackPID(
        _ pid: pid_t?,
        departingToken: WindowToken,
        preferredTiledToken: WindowToken
    ) -> pid_t? {
        guard let pid,
              pid != departingToken.pid,
              pid != preferredTiledToken.pid
        else {
            return nil
        }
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
        if pid == open.payload.preferredTiledToken.pid {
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
        let resolvedFallbackPID = appTerminationFallbackPID(
            fallbackPID,
            payload: pending
        ) ?? appTerminationFallbackPID(
            pending.phase.candidatePID,
            payload: pending
        )
        var payload = pending
        payload.phase = .recovering(fallbackPID: resolvedFallbackPID)
        payload.terminationHandled = true
        let intent = controller.intentLedger.registerAppTerminationFocusRecovery(payload)
        controller.deadlineWheel.schedule(
            intentId: intent.id,
            after: Self.appTerminationFocusRecoveryTimeout
        )
        return (payload.workspaceId, payload.preferredTiledToken)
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
