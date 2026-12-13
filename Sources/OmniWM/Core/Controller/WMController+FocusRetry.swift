// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension WMController {
    func dispatchRetryRaise(for request: ManagedFocusRequest, refronting: Bool, allowsParkedWindow: Bool = false) {
        guard let entry = workspaceManager.entry(for: request.token),
              entry.workspaceId == request.workspaceId,
              let expectedWindow = entry.axRef,
              let handle = workspaceManager.handle(for: request.token),
              !isManagedWindowSuppressedByMacOS(request.token),
              let job = intentLedger.beginDeferredRetryRaise(for: request)
        else { return }
        let handleIdentity = ObjectIdentifier(handle)
        let applied = !refronting || applyManagedFocusRequest(
            request, entry: entry, validatesPointer: true, allowsRaise: true, isRetry: true, raisesWindow: false
        )
        let completion: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            surfaceReconciler.noteRestackOccurred()
            guard let liveRequest = intentLedger.completeDeferredRetryRaise(job: job),
                  let currentEntry = workspaceManager.entry(for: liveRequest.token),
                  currentEntry.workspaceId == liveRequest.workspaceId,
                  let currentAXRef = currentEntry.axRef,
                  sameAXWindowIdentity(currentAXRef, expectedWindow),
                  workspaceManager.handle(for: liveRequest.token).map(ObjectIdentifier.init) == handleIdentity,
                  !isManagedWindowSuppressedByMacOS(liveRequest.token),
                  workspaceManager.pendingManagedFocusMatches(
                      token: liveRequest.token,
                      workspaceId: liveRequest.workspaceId,
                      requestId: liveRequest.requestId
                  )
            else { return }
            axEventHandler.handleAppActivation(
                pid: liveRequest.token.pid,
                source: liveRequest.lastActivationSource ?? .focusedWindowChanged,
                origin: .retry
            )
        }
        let allowsLayoutHiddenWindow = permitsParkedRetryRaise(for: entry, allowsParkedWindow: allowsParkedWindow)
        if !applied || job.isCancelled
            || !windowFocusOperations.enqueueRetryRaise(
                entry.pid,
                expectedWindow,
                job,
                allowsLayoutHiddenWindow,
                completion
            )
        {
            completion()
        }
    }

    private func permitsParkedRetryRaise(for entry: WindowState, allowsParkedWindow: Bool) -> Bool {
        guard entry.hiddenState?.offscreenSide != nil,
              workspaceManager.activeLayoutKind(for: entry.workspaceId) == .niri,
              let monitor = workspaceManager.monitor(for: entry.workspaceId)
        else { return false }
        return allowsParkedWindow || settings.monitors.effectiveOrientation(for: monitor) == .vertical
    }

    @discardableResult
    func retryManagedFocusFronting(_ request: ManagedFocusRequest) -> Bool {
        guard let liveRequest = intentLedger.activeManagedRequest(requestId: request.requestId),
              liveRequest.token == request.token,
              let entry = workspaceManager.entry(for: liveRequest.token),
              entry.workspaceId == request.workspaceId,
              !isManagedWindowSuppressedByMacOS(liveRequest.token)
        else {
            return false
        }
        let allowsRaise = shouldRaiseManagedFocus(liveRequest.origin, entry: entry, request: liveRequest)
        if allowsRaise, entry.axRef != nil, intentLedger.defersRetryRaise(for: liveRequest) {
            dispatchRetryRaise(for: liveRequest, refronting: true)
            return true
        }
        _ = applyManagedFocusRequest(
            liveRequest,
            entry: entry,
            validatesPointer: true,
            allowsRaise: allowsRaise,
            isRetry: true
        )
        return false
    }
}
