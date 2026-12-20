// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

extension WorkspaceNavigationHandler {
    private struct WorkspaceTransitionFocusHandoff {
        let focusToken: WindowToken?
        let shouldClearManagedFocus: Bool
    }

    private func resolveWorkspaceTransitionFocusHandoff(
        for workspaceId: WorkspaceDescriptor.ID
    ) -> WorkspaceTransitionFocusHandoff {
        guard let controller else {
            return WorkspaceTransitionFocusHandoff(
                focusToken: nil,
                shouldClearManagedFocus: false
            )
        }
        let focusToken = controller.resolveAndSetWorkspaceFocusToken(for: workspaceId)
        let shouldClearManagedFocus = focusToken == nil && controller.workspaceManager.entries(in: workspaceId).isEmpty
        return WorkspaceTransitionFocusHandoff(
            focusToken: focusToken,
            shouldClearManagedFocus: shouldClearManagedFocus
        )
    }

    func clearManagedFocusAfterEmptyWorkspaceSwitch() {
        guard let controller else { return }
        let canceledRequest = controller.intentLedger.cancelManagedRequest()
        if let canceledRequest {
            _ = controller.workspaceManager.cancelManagedFocusRequest(
                matching: canceledRequest.token,
                workspaceId: canceledRequest.workspaceId,
                requestId: canceledRequest.requestId
            )
            controller.scratchpadStacking.abortScratchpadStacking(matching: canceledRequest.requestId)
            controller.intentLedger.discardPendingFocus(canceledRequest.token)
        }
        _ = controller.workspaceManager.clearNativeFocusOwner()
        controller.windowFocusOperations.activateApp(getpid())
    }

    func commitWorkspaceTransitionFocusHandoff(
        targetWorkspaceId: WorkspaceDescriptor.ID,
        monitor: Monitor?,
        startScrollAnimation: Bool,
        affectedWorkspaces: Set<WorkspaceDescriptor.ID> = [],
        placementSubmitted: LayoutRefreshController.PostLayoutAction? = nil,
        placementInvalidated: LayoutRefreshController.PostLayoutAction? = nil,
        tracePreview: WorkspacePostLayoutTrace.Preview? = nil,
        keyboardFlight: ObjectIdentifier? = nil
    ) {
        guard let controller else { return }
        let handoff = resolveWorkspaceTransitionFocusHandoff(for: targetWorkspaceId)
        if let monitor {
            controller.layoutRefreshController.stopScrollAnimation(for: monitor.displayId)
        }
        let newestFocusIntentId = controller.intentLedger.newestFocusIntentId()
        let focusEpochSeq = controller.workspaceManager.worldSeq
        let handoffAction: LayoutRefreshController.PostLayoutAction = { [weak self, weak controller] in
            guard let controller else { return }
            if let focusToken = handoff.focusToken {
                controller.focusWindow(focusToken, isFocusRestoration: true)
            } else if handoff.shouldClearManagedFocus {
                self?.clearManagedFocusAfterEmptyWorkspaceSwitch()
            }
            if startScrollAnimation {
                controller.layoutRefreshController.startScrollAnimation(for: targetWorkspaceId)
            }
        }
        let invalidated: LayoutRefreshController.PostLayoutAction = { [weak controller] in
            placementInvalidated?()
            guard let controller,
                  controller.intentLedger.newestFocusIntentId() == newestFocusIntentId,
                  controller.workspaceManager.isSeqEpochCurrent(focusEpochSeq, domains: .focus)
            else { return }
            WorkspacePostLayoutTrace.recordFallback()
            handoffAction()
        }
        let invalidatedAction = traceWorkspaceInvalidation(
            consume invalidated, destination: targetWorkspaceId, target: handoff.focusToken,
            preview: tracePreview, hasPlacementCallback: placementInvalidated != nil
        )
        let keyboardFocusTarget = RefreshPostLayoutAction.KeyboardFocusTarget(
            workspaceId: targetWorkspaceId, token: handoff.focusToken, monitorId: monitor?.id,
            flight: startScrollAnimation || placementSubmitted == nil ? nil : keyboardFlight,
            focusIntent: newestFocusIntentId
        )
        controller.layoutRefreshController.commitWorkspaceTransition(
            affectedWorkspaces: affectedWorkspaces,
            reason: .workspaceTransition,
            postLayout: workspacePlacementAction(
                handoffAction,
                placementSubmitted,
                keyboardFocusTarget: keyboardFocusTarget
            ),
            postLayoutInvalidated: invalidatedAction,
            keyboardFocusTarget: keyboardFocusTarget
        )
    }

    private func traceWorkspaceInvalidation(
        _ action: consuming @escaping LayoutRefreshController.PostLayoutAction,
        destination: WorkspaceDescriptor.ID, target: WindowToken?, preview: WorkspacePostLayoutTrace.Preview?,
        hasPlacementCallback: Bool
    ) -> LayoutRefreshController.PostLayoutAction {
        let generation = FrameEffectTraceContext.captureSessionGeneration
        guard generation != 0 else { return consume action }
        return WorkspacePostLayoutTrace.observeInvalidation(
            consume action,
            transition: .init(
                destination: destination, target: target, preview: preview, hasPlacementCallback: hasPlacementCallback
            ),
            generation: generation
        )
    }

    private func workspacePlacementAction(
        _ handoff: @escaping LayoutRefreshController.PostLayoutAction,
        _ placementSubmitted: LayoutRefreshController.PostLayoutAction?,
        keyboardFocusTarget: RefreshPostLayoutAction.KeyboardFocusTarget?
    ) -> LayoutRefreshController.PostLayoutAction? {
        if keyboardFocusTarget != nil { return placementSubmitted }
        return {
            handoff()
            placementSubmitted?()
        }
    }
}
