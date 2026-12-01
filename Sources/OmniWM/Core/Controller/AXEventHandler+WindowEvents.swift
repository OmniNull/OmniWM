// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension AXEventHandler {
    func handleCGSEvent(_ event: CGSWindowEvent) {
        guard let controller else { return }

        switch event {
        case let .created(windowId, spaceId):
            beginWindowSubscriptionIdentityTransition()
            WindowAdmissionTrace.record(
                .init(action: .cgsCreated, windowId: Int(windowId))
            )
            handleCGSWindowCreated(windowId: windowId, spaceId: spaceId)
            controller.spaceTracker.noteWindowSpace(windowId: Int(windowId), spaceId: spaceId)
            refreshWindowSubscriptions()

        case let .destroyed(windowId, _):
            beginWindowSubscriptionIdentityTransition()
            WindowAdmissionTrace.record(
                .init(action: .cgsDestroyed, windowId: Int(windowId), reason: "destroyed")
            )
            enqueueLifecycleQuery(windowId: windowId, kind: .spaceDestroyed)
            refreshWindowSubscriptions()

        case let .closed(windowId):
            handleCGSWindowClosed(windowId: windowId)

        case let .frameChanged(windowId):
            handleFrameChanged(windowId: windowId)

        case let .frontAppChanged(pid):
            if WindowAdmissionTrace.shared.isActive, !isOwnProcessPid(pid) {
                WindowAdmissionTrace.record(
                    .init(
                        action: .frontmostObserved,
                        pid: pid,
                        bundleId: resolveBundleId(pid)
                    )
                )
            }
            handleAppActivation(pid: pid, source: .cgsFrontAppChanged)

        case let .orderChanged(windowId):
            handleWindowOrderChanged(windowId: windowId)

        case let .visibilityChanged(windowId, orderedIn):
            handleWindowVisibilityChanged(windowId: windowId, orderedIn: orderedIn)

        case let .titleChanged(windowId):
            handleWindowTitleChanged(windowId: windowId)
        }
    }

    func handleWindowTitleChanged(windowId: UInt32, pid: pid_t? = nil) {
        guard let controller else { return }
        let token: WindowToken
        let windowServerTitle: String?
        if let axToken = pid.map({ WindowToken(pid: $0, windowId: Int(windowId)) }),
           controller.workspaceManager.entry(for: axToken) != nil
        {
            token = axToken
            windowServerTitle = nil
        } else {
            guard case let .exact(resolvedToken, windowInfo) = resolveWindowServerIdentity(windowId),
                  controller.workspaceManager.entry(for: resolvedToken) != nil
            else {
                return
            }
            token = resolvedToken
            windowServerTitle = windowInfo.title
        }
        AXWindowService.invalidateCachedTitle(windowId: windowId)
        controller.requestWorkspaceBarRefresh()
        if let title = windowServerTitle ?? windowTitleProvider(windowId) {
            let changed = controller.withWorkspaceSwipeRetirementSuppressed {
                controller.workspaceManager.updateManagedReplacementTitle(title, for: token)
            }
            func publish(_ observer: ConfigScriptEventObservers) {
                observer.titleChanged(title, for: token, metadataChanged: changed, controller: controller)
            }
            if let client = ConfigScriptEventObservers.borrowRegistration(&scriptWindowTitleObserver, publish) {
                publish(client)
            }
        }
        let appInfo = controller.appInfoCache.hasCachedInfo(for: token.pid)
            ? controller.appInfoCache.info(for: token.pid) : nil
        let bundleId = appInfo?.bundleId
            ?? controller.workspaceManager.managedReplacementMetadata(for: token)?.bundleId
        if controller.windowRuleEngine.needsTitleReevaluation(for: bundleId, appName: appInfo?.name) {
            scheduleWindowRuleReevaluationIfNeeded(targets: [.window(token)])
        }
    }

    private func handleCGSWindowClosed(windowId: UInt32) {
        if let refresh = controller?.layoutRefreshController,
           refresh.steamUpdaterWindow?.token.windowId == Int(windowId)
        {
            refresh.retireSteamUpdaterWindow()
        }
        beginWindowSubscriptionIdentityTransition()
        WindowAdmissionTrace.record(.init(action: .cgsDestroyed, windowId: Int(windowId), reason: "closed"))
        cancelQueuedWindowCreation(windowId: windowId)
        cancelCGSWindowAdmission(windowId: windowId)
        enqueueLifecycleQuery(windowId: windowId, kind: .closed)
        refreshWindowSubscriptions()
    }

    private func handleWindowOrderChanged(windowId: UInt32) {
        noteHostedWindowRestack(windowId: windowId)
        enqueueLifecycleQuery(windowId: windowId, kind: .orderChanged)
    }

    private func handleWindowVisibilityChanged(windowId: UInt32, orderedIn: Bool) {
        guard let controller else { return }
        if orderedIn { noteHostedWindowRestack(windowId: windowId) }
        let entry = controller.workspaceManager.entry(forWindowId: Int(windowId))
        let cause: VisibilityQueryCause
        if orderedIn {
            var steamToken: WindowToken?
            let previouslyOrderedOut = entry.map {
                if case .steamUpdater = $0.target { steamToken = $0.token }
                return $0.observedState.isNativeWithdrawn
                    || isBorderSuppressedByOrderOut(for: $0.token, admission: $0.admission)
            } ?? false
            if let steamToken {
                controller.layoutRefreshController.steamUpdaterWindow?.noteWindowOrderedIn(steamToken)
            }
            guard previouslyOrderedOut || hasVisibilityQuery(windowId: windowId) else { return }
            cause = .orderedIn(entry?.admission)
        } else {
            if let entry, entry.axRef != nil {
                hideBorderForNativeOrderOut(of: entry.token, admission: entry.admission, controller: controller)
            }
            cause = .orderedOut
        }
        enqueueLifecycleQuery(windowId: windowId, kind: .visibilityChanged(cause: cause))
    }

    private func noteHostedWindowRestack(windowId: UInt32) {
        guard let controller,
              controller.workspaceManager.entry(forWindowId: Int(windowId))?.target.hostedMetadata != nil
        else { return }
        controller.surfaceReconciler.noteRestackOccurred()
    }

    func applyWindowOrderChanged(windowId: UInt32, windowInfo: WindowServerInfo?) {
        guard let controller,
              case let .exact(token, _) = WindowServerIdentityResolution(windowId: windowId, info: windowInfo),
              controller.workspaceManager.entry(for: token) != nil
        else { return }
        applyObservedWindowOrdering(windowInfo, token: token)
        controller.surfaceReconciler.noteRestackOccurred()
    }

    func applyWindowVisibilityChanged(windowId: UInt32, windowInfo: WindowServerInfo?) {
        guard case let .exact(token, info) = WindowServerIdentityResolution(windowId: windowId, info: windowInfo)
        else { return }
        if info.isOrderedIn == false, let controller,
           let admission = controller.workspaceManager.withEntry(token, { $0.admission }),
           hideBorderForNativeOrderOut(of: token, admission: admission, controller: controller)
        { return }
        applyObservedWindowOrdering(info, token: token)
    }

    @discardableResult
    private func hideBorderForNativeOrderOut(
        of token: WindowToken,
        admission: UInt64,
        controller: WMController
    ) -> Bool {
        guard canApplyNativeOrderOut(to: token, controller: controller) else { return false }
        let retainsNativeFocus = controller.workspaceManager.nativeManagedFocusToken == token
        if controller.workspaceManager.borderFocusToken == token {
            lifecycleQueries.borderSuppressions[token] = .init(admission: admission)
        }
        controller.surfaceReconciler.hideNativeBorder(for: token)
        return retainsNativeFocus
    }

    func applyObservedWindowOrdering(
        _ windowInfo: WindowServerInfo?,
        token: WindowToken,
        appFullscreen: Bool = false,
        requestRefresh: Bool = true
    ) {
        guard let controller,
              let windowInfo,
              windowInfo.id == UInt32(exactly: token.windowId),
              managedWindowTokenUsingCachedIdentity(token, matchesObservedPid: windowInfo.pid),
              let isOrderedIn = windowInfo.isOrderedIn,
              let admission = controller.workspaceManager.withEntry(token, { $0.admission })
        else { return }
        if isOrderedIn, isBorderSuppressedByOrderOut(for: token, admission: admission),
           hasVisibilityQuery(windowId: windowInfo.id)
        {
            return
        }
        clearBorderSuppression(for: token, admission: admission)
        guard isOrderedIn || canApplyNativeOrderOut(to: token, appFullscreen: appFullscreen, controller: controller)
        else { return }
        updateWindowNativeWithdrawalState(!isOrderedIn, token: token, requestRefresh: requestRefresh)
    }

    private func canApplyNativeOrderOut(
        to token: WindowToken,
        appFullscreen: Bool = false,
        controller: WMController
    ) -> Bool {
        guard !appFullscreen else { return false }
        let topology = controller.workspaceManager.spaceTopology
        return !topology.isWindowOnFullscreenSpace(token.windowId)
            && !topology.isWindowOnKnownInactiveSpace(token.windowId)
    }

    private func handleCGSWindowCreated(windowId: UInt32, spaceId: UInt64) {
        captureCreatePlacementContext(windowId: windowId, spaceId: spaceId)
        recordNiriCreateFocusTrace(.init(kind: .createSeen(windowId: windowId)))
        if shouldDeferCreateForInactiveNativeSpace(spaceId) {
            WindowAdmissionTrace.record(
                .init(
                    action: .admissionPending,
                    windowId: Int(windowId),
                    reason: "inactive_native_space_\(spaceId)",
                    outcome: "deferred"
                )
            )
            deferCreatedWindow(windowId)
            return
        }
        if retryWaitingFocusedAdmission(windowId: windowId) { return }
        processCreatedWindow(windowId: windowId)
    }

    private func retryWaitingFocusedAdmission(windowId: UInt32) -> Bool {
        guard let state = admissionRetryStateByWindowId[windowId], case .focused = state.trigger,
              state.executionPhase == .waiting
        else { return false }
        return dispatchAdmissionRetry(windowId: windowId)
    }

    func shouldDeferCreateForInactiveNativeSpace(_ spaceId: UInt64) -> Bool {
        guard spaceId != 0, let controller else { return false }
        let topology = controller.workspaceManager.spaceTopology
        return topology.isKnownSpace(spaceId) && !topology.isCurrentSpace(spaceId)
    }

    func processCreatedWindow(
        windowId: UInt32,
        fallbackToken: WindowToken? = nil,
        fallbackAXRef: AXWindowRef? = nil,
        placementOrigin: WorkspacePlacementOrigin = .liveCreate,
        retryTrigger: AdmissionRetryTrigger = .create,
        retryExecution: AdmissionRetryExecution? = nil
    ) {
        guard canProcessCreatedWindow(windowId: windowId, retryExecution: retryExecution) else { return }
        enqueueLifecycleQuery(
            windowId: windowId,
            kind: .created(.init(
                placementContext: pendingCreatePlacementContext(for: Int(windowId)),
                fallbackToken: fallbackToken, fallbackAXRef: fallbackAXRef,
                placementOrigin: placementOrigin, retryTrigger: retryTrigger, retryExecution: retryExecution
            ))
        )
    }

    func canProcessCreatedWindow(windowId: UInt32, retryExecution: AdmissionRetryExecution?) -> Bool {
        guard let controller else { return false }
        if controller.isDiscoveryInProgress {
            if let retryExecution {
                suspendCreatedWindowLookupExecution(retryExecution)
            }
            deferCreateDuringDiscovery(windowId)
            return false
        }
        if controller.isOwnedWindow(windowNumber: Int(windowId)) {
            rejectOwnedCreate(windowId)
            return false
        }
        return true
    }

    func processCreatedWindowObservation(
        windowId: UInt32,
        windowInfo: WindowServerInfo?,
        fallbackToken: WindowToken? = nil,
        fallbackAXRef: AXWindowRef? = nil,
        placementOrigin: WorkspacePlacementOrigin = .liveCreate,
        retryTrigger: AdmissionRetryTrigger = .create,
        retryExecution: AdmissionRetryExecution? = nil
    ) {
        if let windowInfo, isOwnProcessPid(pid_t(windowInfo.pid)) {
            rejectOwnedCreate(windowId)
            return
        }
        prepareAndTrackCreatedWindow(
            windowId: windowId, windowInfo: windowInfo,
            fallbackToken: fallbackToken, fallbackAXRef: fallbackAXRef,
            placementOrigin: placementOrigin, retryTrigger: retryTrigger, retryExecution: retryExecution
        )
    }

    func prepareAndTrackCreatedWindow(
        windowId: UInt32,
        windowInfo: WindowServerInfo?,
        fallbackToken: WindowToken? = nil,
        fallbackAXRef: AXWindowRef? = nil,
        placementOrigin: WorkspacePlacementOrigin = .liveCreate,
        retryTrigger: AdmissionRetryTrigger = .create,
        retryExecution: AdmissionRetryExecution? = nil
    ) {
        let token = fallbackToken ?? windowInfo?.token(matching: windowId)
        let axRef = fallbackAXRef?.windowId == Int(windowId) ? fallbackAXRef : token.flatMap {
            AXWindowService.pinnedAXWindowRef(for: windowId, pid: $0.pid)
        }
        if let token, axRef == nil {
            requestCreatedWindowIdentity(token: token, execution: retryExecution)
            return
        }
        let createPlacementContext = pendingCreatePlacementContext(for: Int(windowId))
        let effectivePlacementOrigin = Self.effectivePlacementOrigin(
            placementOrigin,
            createPlacementContext: createPlacementContext
        )
        let outcome = prepareCreateCandidate(
            windowId: windowId,
            windowInfo: windowInfo,
            fallbackToken: fallbackToken,
            fallbackAXRef: axRef,
            allowsTrackedIdentityReplacement: retryTrigger.allowsTrackedIdentityReplacement,
            placementOrigin: effectivePlacementOrigin,
            createPlacementContext: createPlacementContext
        )
        guard let candidate = preparedCreateCandidate(
            from: outcome,
            windowId: windowId,
            trigger: retryTrigger
        ) else {
            return
        }

        if completeLiveStructuralReplacementCreate(candidate) {
            return
        }
        if shouldDelayManagedReplacementCreate(candidate) {
            enqueueManagedReplacementCreate(candidate)
            return
        }

        if effectivePlacementOrigin == .liveCreate, controller?.settings.niri.readsObservedWindowWidths == true {
            controller?.niriEngine?.noteOpeningWindow(candidate.token)
        }
        trackPreparedCreate(candidate)
    }

    func deferCreateDuringDiscovery(_ windowId: UInt32) {
        WindowAdmissionTrace.record(
            .init(
                action: .admissionPending,
                windowId: Int(windowId),
                reason: "discovery_in_progress",
                outcome: "deferred"
            )
        )
        deferCreatedWindow(windowId)
    }

    private func rejectOwnedCreate(_ windowId: UInt32) {
        WindowAdmissionTrace.record(
            .init(
                action: .admissionIgnored,
                windowId: Int(windowId),
                reason: WindowAdmissionRejectionReason.ownedWindow.rawValue
            )
        )
        cancelCreatedWindowRetry(windowId: windowId)
        discardCreatePlacementContext(windowId: windowId)
        removeDeferredCreatedWindow(windowId)
        rejectDeferredReplacement(windowId: windowId)
    }

    func subscribeToManagedWindows() {
        refreshWindowSubscriptions()
    }

    func liveCreateSpace(
        for windowId: UInt32,
        spaceIdsForWindow: (UInt32) -> [UInt64] = { SkyLight.shared.spacesForWindow($0) }
    ) -> UInt64 {
        guard let controller else { return 0 }
        return controller.workspaceManager.spaceTopology
            .selectWindowSpace(from: spaceIdsForWindow(windowId)) ?? 0
    }

    func completeCGSWindowDestroyed(
        windowId: UInt32,
        evidence: WindowDestroyEvidence,
        windowInfo: WindowServerInfo?
    ) {
        cancelCGSWindowAdmission(windowId: windowId)
        handleWindowDestroyed(windowId: windowId, pidHint: nil, evidence: evidence, windowInfo: windowInfo)
    }

    func cancelCGSWindowAdmission(windowId: UInt32) {
        AXWindowService.invalidateCachedTitle(windowId: windowId)
        let retryRetainCount = cancelCreatedWindowRetry(windowId: windowId)
        if retryRetainCount == 0 {
            releasePreparedWindowSubscription(windowId)
        }
        discardCreatePlacementContext(windowId: windowId)
        removeDeferredCreatedWindow(windowId)
        rejectDeferredReplacement(windowId: windowId)
        cancelFrameObservation(windowId: windowId)
    }

    func processDeferredCreatedWindow(
        _ windowId: UInt32, controller: WMController, spaceIdsForWindow: @escaping (UInt32) -> [UInt64]
    ) {
        if case .identityRebind = admissionRetryStateByWindowId[windowId]?.trigger {
            removeDeferredCreatedWindow(windowId)
            return
        }
        guard !controller.isOwnedWindow(windowNumber: Int(windowId)) else {
            rejectOwnedCreate(windowId)
            return
        }
        enqueueLifecycleQuery(
            windowId: windowId,
            kind: .created(.init(
                placementContext: pendingCreatePlacementContext(for: Int(windowId)),
                deferredSpaceQuery: spaceIdsForWindow
            ))
        )
    }

    func applyDeferredCreatedWindow(
        _ windowId: UInt32, controller: WMController, windowInfo: WindowServerInfo?,
        spaceIdsForWindow: (UInt32) -> [UInt64]
    ) {
        let retryState = admissionRetryStateByWindowId[windowId]
        let retryTrigger = retryState?.trigger ?? .create
        if case .identityRebind = retryTrigger {
            return
        }
        if controller.isOwnedWindow(windowNumber: Int(windowId)) {
            cancelCreatedWindowRetry(windowId: windowId)
            discardCreatePlacementContext(windowId: windowId)
            rejectDeferredReplacement(windowId: windowId)
            return
        }
        guard let windowInfo else {
            _ = scheduleAdmissionRetry(
                windowId: windowId,
                expectedToken: retryState?.expectedToken,
                axRef: retryState?.axRef,
                reason: .windowInfoMissing,
                trigger: retryTrigger
            )
            return
        }
        if isOwnProcessPid(pid_t(windowInfo.pid)) {
            cancelCreatedWindowRetry(windowId: windowId)
            discardCreatePlacementContext(windowId: windowId)
            rejectDeferredReplacement(windowId: windowId)
            return
        }
        if shouldDeferCreateForInactiveNativeSpace(
            liveCreateSpace(for: windowId, spaceIdsForWindow: spaceIdsForWindow)
        ) {
            WindowAdmissionTrace.record(
                .init(
                    action: .admissionPending,
                    pid: pid_t(windowInfo.pid),
                    windowId: Int(windowId),
                    reason: "inactive_native_space",
                    outcome: "deferred"
                )
            )
            deferCreatedWindow(windowId)
            return
        }
        admitDeferredCreatedWindow(windowId, windowInfo: windowInfo, retryState: retryState, trigger: retryTrigger)
    }

    private func admitDeferredCreatedWindow(
        _ windowId: UInt32, windowInfo: WindowServerInfo?, retryState: AdmissionRetryState?,
        trigger retryTrigger: AdmissionRetryTrigger
    ) {
        prepareAndTrackCreatedWindow(
            windowId: windowId,
            windowInfo: windowInfo,
            fallbackToken: retryState?.expectedToken,
            fallbackAXRef: retryState?.axRef,
            placementOrigin: retryTrigger.placementOrigin,
            retryTrigger: retryTrigger
        )
    }
}
