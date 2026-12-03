// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct DeferredNativeFullscreenFocus {
    let record: WorkspaceNativeFullscreenRecord
    let source: WindowToken
    let sourceIntent: IntentID
    let space: UInt64
    var hasResumed = false
}

extension WMController {
    func activateNativeFullscreenPlaceholder(_ originalToken: WindowToken) {
        deferredNativeFullscreenFocus = nil
        frontNativeFullscreenPlaceholder(originalToken)
    }

    func deferNativeFullscreenFocus(_ token: WindowToken, leaving source: WindowToken) -> Bool {
        let manager = workspaceManager
        let topology = manager.spaceTopology
        guard !isLockScreenActive,
              let record = manager.nativeFullscreenRecord(for: token),
              record.transition == .suspended,
              let entry = manager.entry(for: token),
              let sourceWorkspace = manager.workspace(for: source), sourceWorkspace != record.workspaceId,
              manager.monitorId(for: sourceWorkspace) == manager.monitorId(for: record.workspaceId),
              let space = topology.spaceForWindow(token.windowId), topology.isCurrentSpace(space),
              topology.isFullscreenSpace(space),
              let sourceSpace = topology.spaceForWindow(source.windowId), !topology.isFullscreenSpace(sourceSpace),
              case let .lateEcho(intent) = intentLedger.classifyFocusObservation(token: source),
              intentLedger.newestFocusIntentId() == intent.id
        else { return false }

        // WindowServer can still be leaving this Space after the desktop window has received focus.
        selectNativeFullscreenPlaceholder(entry)
        deferredNativeFullscreenFocus = DeferredNativeFullscreenFocus(
            record: record, source: source, sourceIntent: intent.id, space: space
        )
        return true
    }

    func resumeDeferredNativeFullscreenFocus() {
        guard var pending = currentDeferredNativeFullscreenFocus() else { return }
        let isCurrent = workspaceManager.spaceTopology.isCurrentSpace(pending.space)
        if pending.hasResumed {
            if isCurrent { deferredNativeFullscreenFocus = nil }
            return
        }
        guard !isCurrent else { return }
        pending.hasResumed = true
        deferredNativeFullscreenFocus = pending
        frontNativeFullscreenPlaceholder(pending.record.originalToken)
    }

    func deferFullscreenDepartureEcho(_ token: WindowToken) -> Bool {
        guard let pending = currentDeferredNativeFullscreenFocus(), pending.source == token else { return false }
        resumeDeferredNativeFullscreenFocus()
        return true
    }

    private func currentDeferredNativeFullscreenFocus() -> DeferredNativeFullscreenFocus? {
        guard let pending = deferredNativeFullscreenFocus else { return nil }
        let manager = workspaceManager
        let record = pending.record
        guard !isLockScreenActive, automationRefusal == nil,
              let monitor = manager.monitorId(for: record.workspaceId),
              manager.activeWorkspace(on: monitor)?.id == record.workspaceId,
              manager.selectedManagedToken == record.currentToken,
              manager.externalFocusToken == record.currentToken,
              manager.nativeFullscreenRecord(originalToken: record.originalToken) == record,
              intentLedger.newestFocusIntentId() == pending.sourceIntent
        else {
            deferredNativeFullscreenFocus = nil
            return nil
        }
        return pending
    }

    private func frontNativeFullscreenPlaceholder(_ originalToken: WindowToken) {
        guard let record = suspendedNativeFullscreenRecord(originalToken) else { return }
        let currentToken = record.currentToken
        guard let entry = workspaceManager.entry(for: currentToken) else {
            traceNativeFullscreenActivationRejected(record, reason: .entryMissing)
            return
        }
        guard !isManagedWindowSuppressedByMacOS(currentToken) else {
            traceNativeFullscreenActivationRejected(record, reason: .appHidden)
            return
        }
        guard workspaceManager.showsNativeFullscreenPlaceholder(for: currentToken) else {
            traceNativeFullscreenActivationRejected(record, reason: .placeholderUnavailable)
            return
        }
        guard !isLockScreenActive else {
            traceNativeFullscreenActivationRejected(record, reason: .lockScreen)
            return
        }
        if hasStartedServices {
            guard !isFrontmostAppLockScreen() else {
                traceNativeFullscreenActivationRejected(record, reason: .lockScreen)
                return
            }
        }
        NativeFullscreenPlaceholderTrace.record(
            NativeFullscreenPlaceholderTrace.makeRecord(
                .activationResolved,
                originalToken: originalToken,
                currentToken: currentToken,
                workspaceId: record.workspaceId,
                transition: .init(record.transition),
                generation: record.transitionGeneration,
                reason: .accepted
            )
        )
        selectNativeFullscreenPlaceholder(entry)
        if let axRef = entry.axRef {
            performWindowFronting(pid: entry.pid, windowId: entry.windowId, axRef: axRef)
        }
    }

    private func traceNativeFullscreenActivationRejected(
        _ record: WorkspaceManager.NativeFullscreenRecord,
        reason: NativeFullscreenPlaceholderTrace.Reason
    ) {
        NativeFullscreenPlaceholderTrace.record(
            NativeFullscreenPlaceholderTrace.makeRecord(
                .activationRejected,
                originalToken: record.originalToken,
                currentToken: record.currentToken,
                workspaceId: record.workspaceId,
                transition: .init(record.transition),
                generation: record.transitionGeneration,
                reason: reason
            )
        )
    }

    @discardableResult
    func selectNativeFullscreenPlaceholder(_ entry: WindowState) -> Bool {
        let token = entry.token
        let changed = workspaceManager.selectNativeFullscreenPlaceholder(
            token,
            in: entry.workspaceId,
            onMonitor: workspaceManager.monitorId(for: entry.workspaceId)
        )
        let workspaceId = workspaceManager.workspace(for: token) ?? entry.workspaceId
        if let activeRequest = intentLedger.activeManagedRequest {
            _ = cancelManagedFocusRequest(activeRequest)
        } else {
            _ = workspaceManager.cancelCurrentManagedFocusRequest(
                matching: token,
                workspaceId: workspaceId
            )
        }
        intentLedger.discardPendingFocus(token)
        if changed {
            layoutRefreshController.requestImmediateRelayout(
                reason: .appActivationTransition,
                affectedWorkspaceIds: [workspaceId]
            )
        }
        return changed
    }

    private func suspendedNativeFullscreenRecord(_ originalToken: WindowToken) -> WorkspaceManager
        .NativeFullscreenRecord?
    {
        guard let record = workspaceManager.nativeFullscreenRecord(originalToken: originalToken) else {
            NativeFullscreenPlaceholderTrace.record(
                NativeFullscreenPlaceholderTrace.makeRecord(
                    .activationRejected,
                    originalToken: originalToken,
                    reason: .recordLookupFailed
                )
            )
            return nil
        }
        guard record.transition == .suspended else {
            NativeFullscreenPlaceholderTrace.record(
                NativeFullscreenPlaceholderTrace.makeRecord(
                    .activationRejected,
                    originalToken: originalToken,
                    currentToken: record.currentToken,
                    workspaceId: record.workspaceId,
                    transition: .init(record.transition),
                    generation: record.transitionGeneration,
                    reason: .transitionPending
                )
            )
            return nil
        }
        return record
    }
}
