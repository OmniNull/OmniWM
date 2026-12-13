// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension AXEventHandler {
    func handleWindowTitleChanged(windowId: UInt32, pid: pid_t? = nil) {
        guard let controller else { return }
        let token: WindowToken
        let windowServerTitle: String?
        let surfaceScope: SessionSurfaceInvalidationScope
        if let axToken = pid.map({ WindowToken(pid: $0, windowId: Int(windowId)) }),
           let scope = Self.titleSurfaceScope(for: axToken, controller: controller)
        {
            token = axToken
            windowServerTitle = nil
            surfaceScope = scope
        } else {
            guard case let .exact(resolvedToken, windowInfo) = resolveWindowServerIdentity(windowId),
                  let scope = Self.titleSurfaceScope(for: resolvedToken, controller: controller)
            else {
                return
            }
            token = resolvedToken
            windowServerTitle = windowInfo.title
            surfaceScope = scope
        }
        AXWindowService.invalidateCachedTitle(windowId: windowId)
        controller.surfaceReconciler.noteInvalidation(surfaceScope)
        if let title = windowServerTitle ?? windowTitleProvider(windowId) {
            let changed = controller.workspaceManager.updateManagedReplacementTitle(
                title, for: token, barsOnly: surfaceScope == .bars
            )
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

    private static func titleSurfaceScope(
        for token: WindowToken, controller: borrowing WMController
    ) -> SessionSurfaceInvalidationScope? {
        let manager = controller.workspaceManager
        guard let parkedWorkspace = manager.withEntry(token, { entry -> WorkspaceDescriptor.ID? in
            guard entry.hiddenState?.workspaceInactive == true, entry.layoutReason == .standard,
                  entry.lifecyclePhase != .replacing, !entry.observedState.isNativeSuppressed,
                  case .external = entry.target
            else { return nil }
            return entry.workspaceId
        }) else { return nil }
        guard let parkedWorkspace,
              manager.isWorkspaceOutsideVisibleSessions(parkedWorkspace),
              !manager.animationDriver.hasMotion(in: parkedWorkspace),
              manager.nativeFullscreenOriginalToken(forCurrentToken: token) == nil,
              !manager.isScratchpadToken(token),
              !controller.axManager.hasLedgerFrameWrite(for: token.windowId)
        else { return .full }
        let refresh = controller.layoutRefreshController
        guard !refresh.isRefreshQueued, !refresh.workspaceSwipe.hasPresentation,
              !refresh.hasPendingRevealTransaction(for: token.windowId)
        else { return .full }
        return .bars
    }
}
