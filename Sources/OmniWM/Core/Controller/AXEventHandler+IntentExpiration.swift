// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
extension AXEventHandler {
    func handleIntentExpired(
        _ intentId: IntentID,
        deadlineGeneration: UInt64? = nil
    ) {
        guard let controller else { return }
        if let deadlineGeneration,
           !controller.deadlineWheel.consumeExpiration(
               intentId: intentId,
               generation: deadlineGeneration
           )
        {
            return
        }
        guard let intent = controller.intentLedger.openIntent(id: intentId) else { return }

        switch intent.kind {
        case .activateApp,
             .appRevealFocus,
             .replacementFocus:
            _ = controller.intentLedger.markExpired(id: intentId)

        case let .appTerminationFocusRecovery(payload):
            handleAppTerminationFocusRecoveryDeadline(
                intentId: intentId,
                payload: payload
            )

        case let .focusPolicyLease(owner):
            _ = controller.intentLedger.markExpired(id: intentId)
            controller.focusPolicyEngine.handleLeaseDeadlineExpired(owner: owner, intentId: intentId)

        case let .sameAppCloseProbe(payload):
            if hasPendingLifecycleDestruction(payload.focusedToken) {
                lifecycleQueries.deferredCloseProbeExpiration = intentId
                return
            }
            if hasPendingSameAppCloseHandoff(payload.focusedToken) {
                return
            }
            _ = controller.intentLedger.markExpired(id: intentId)
            handleSameAppCloseProbeDeadline(payload)

        case .focusWindow:
            expireManagedFocusIntent(intentId)
        }
    }

    private func expireManagedFocusIntent(_ intentId: IntentID) {
        guard let controller else { return }
        guard let liveRequest = controller.intentLedger.activeManagedRequest(requestId: intentId) else {
            _ = controller.intentLedger.markExpired(id: intentId)
            return
        }
        switch liveRequest.phase {
        case .awaitingSameAppActivation:
            controller.completeSameAppFocusHandoff(liveRequest)
        case .awaitingConfirmation:
            if controller.retryManagedFocusFronting(liveRequest) { return }
            guard controller.intentLedger.activeManagedRequest(
                requestId: liveRequest.requestId
            )?.phase == .awaitingConfirmation else {
                return
            }
            handleAppActivation(
                pid: liveRequest.token.pid,
                source: liveRequest.lastActivationSource ?? .focusedWindowChanged,
                origin: .retry
            )
        }
    }
}
