// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension AXEventHandler {
    private func isLayoutTile(
        _ token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID,
        excludingSelection: Bool = false,
        controller: WMController
    ) -> Bool {
        switch controller.workspaceManager.activeLayoutKind(for: workspaceId) {
        case .niri:
            guard let node = controller.niriEngine?.findNode(for: token, in: workspaceId) else { return false }
            return !excludingSelection || controller.workspaceManager.niriViewportState(for: workspaceId)
                .selectedNodeId != node.id
        case .dwindle:
            guard let engine = controller.dwindleEngine,
                  engine.containsWindow(token, in: workspaceId) else { return false }
            return !excludingSelection || engine.activeToken(in: workspaceId) != token
        }
    }

    private func shouldDeferSameAppActivationForCloseProbe(
        entry observedEntry: WindowState,
        requestDisposition: ActivationRequestDisposition,
        source: ActivationEventSource,
        origin: ActivationCallOrigin,
        observationGeneration: UInt64
    ) -> Bool {
        guard source == .focusedWindowChanged, origin == .external else { return false }
        guard case .unrelatedNoRequest = requestDisposition else { return false }
        guard let controller else { return false }
        let topmost = controller.usesTopmostFocus
        guard topmost || observedEntry.mode == .tiling,
              let focusedToken = controller.workspaceManager.selectedManagedToken,
              focusedToken != observedEntry.token,
              focusedToken.pid == observedEntry.pid,
              let focused = controller.workspaceManager.withEntry(
                  focusedToken,
                  { (mode: $0.mode, workspace: $0.workspaceId) }
              )
        else { return false }

        let awaitingCloseQuery: Bool
        switch focused.mode {
        case .floating:
            awaitingCloseQuery = lifecycleQueries.task != nil && hasPendingLifecycleDestruction(
                focusedToken,
                closeOnly: true
            )
            guard topmost || awaitingCloseQuery || hasPendingManagedReplacementDestroy(
                focusedToken,
                workspaceId: focused.workspace
            )
            else { return false }
        case .tiling:
            awaitingCloseQuery = false
            guard topmost || isLayoutTile(focusedToken, in: focused.workspace, controller: controller) else { return false }
        }
        guard topmost || isLayoutTile(
            observedEntry.token,
            in: observedEntry.workspaceId,
            excludingSelection: focused.mode == .floating && focused.workspace == observedEntry.workspaceId,
            controller: controller
        )
        else { return false }

        deferSameAppCloseProbe(
            focusedToken: focusedToken,
            focusedWorkspaceId: focused.workspace,
            awaitingCloseQuery: awaitingCloseQuery,
            observedToken: observedEntry.token,
            observationGeneration: observationGeneration
        )
        return true
    }

    func shouldSuppressObservedManagedActivation(
        entry observedEntry: WindowState,
        requestDisposition: ActivationRequestDisposition,
        source: ActivationEventSource,
        origin: ActivationCallOrigin,
        observationGeneration: UInt64
    ) -> Bool {
        if hasRecentMouseFocusIntent(for: observedEntry.token) {
            clearManagedReplacementFocusTransaction(
                for: managedReplacementFocusKey(
                    pid: observedEntry.pid,
                    workspaceId: observedEntry.workspaceId
                ),
                reason: "mouse_focus_intent"
            )
            return false
        }

        if shouldSuppressObservedActivationDuringManagedReplacementFocusTransaction(
            entry: observedEntry,
            requestDisposition: requestDisposition,
            source: source,
            origin: origin
        ) {
            return true
        }

        if shouldDeferSameAppActivationForCloseProbe(
            entry: observedEntry,
            requestDisposition: requestDisposition,
            source: source,
            origin: origin,
            observationGeneration: observationGeneration
        ) {
            return true
        }

        if shouldSuppressObservedActivationDuringWindowCloseRecovery(
            observedToken: observedEntry.token,
            requestDisposition: requestDisposition
        ) {
            return true
        }
        return false
    }

    private func shouldSuppressObservedActivationDuringManagedReplacementFocusTransaction(
        entry observedEntry: WindowState,
        requestDisposition: ActivationRequestDisposition,
        source: ActivationEventSource,
        origin: ActivationCallOrigin
    ) -> Bool {
        let key = managedReplacementFocusKey(pid: observedEntry.pid, workspaceId: observedEntry.workspaceId)
        guard let transaction = managedReplacementFocusTransaction(
            for: observedEntry.token,
            workspaceId: observedEntry.workspaceId
        ) else { return false }

        guard case .unrelatedNoRequest = requestDisposition else {
            if !transaction.protects(observedEntry.token) {
                clearManagedReplacementFocusTransaction(for: key, reason: "managed_focus_request")
            }
            return false
        }

        guard source == .focusedWindowChanged else {
            clearManagedReplacementFocusTransaction(for: key, reason: "app_activation")
            return false
        }

        guard transaction.suppressesUnrelatedActivation(
            token: observedEntry.token,
            workspaceId: observedEntry.workspaceId
        ) else {
            return false
        }

        cancelSameAppCloseProbe(
            matchingFocusedToken: transaction.anchorToken,
            reason: "managed_replacement_focus_transaction"
        )
        return true
    }

    func finishMouseFocusIntent(_ token: WindowToken) {
        if let controller,
           let entry = controller.workspaceManager.entry(for: token)
        {
            clearManagedReplacementFocusTransaction(
                for: managedReplacementFocusKey(pid: token.pid, workspaceId: entry.workspaceId),
                reason: "mouse_focus_intent"
            )
        }
        if let open = controller?.intentLedger.openSameAppCloseProbe(),
           open.payload.observedToken == token
        {
            cancelSameAppCloseProbe(reason: "mouse_focus_intent")
        }
    }
}
