// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
final class WindowActionHandler {
    enum AppUnhideRequestResult {
        case applicationUnavailable
        case requestReportedSent
        case requestReportedNotSent
    }

    weak var controller: WMController?
    private let floatingWindows: FloatingWindowRaiser
    private let appReveal: AppRevealActions
    private let unminimizeWindow: (AXWindowRef) -> Bool

    @ObservationIgnored
    private var overviewControllerStorage: OverviewController?
    var overviewController: OverviewController {
        if let overviewControllerStorage {
            return overviewControllerStorage
        }
        guard let controller else { fatal("WindowActionHandler requires controller") }
        let oc = OverviewController(wmController: controller, motionPolicy: controller.motionPolicy)
        oc.onVisibilityChanged = { [weak self] in
            guard let controller = self?.controller else { return }
            controller.niriEdgePictures.reconcileLiveStreams()
            controller.layoutRefreshController.slidePictures?.endAll()
            controller.surfaceReconciler.noteOverviewVisibilityChanged(isOpen: controller.isOverviewOpen())
        }
        oc.onPresentationChanged = {
            NotificationCenter.default.post(name: .omniwmOverviewVisibilityChanged, object: nil)
        }
        oc.onPrepareActivation = { [weak self] handle, workspaceId in
            self?.prepareOverviewSelection(handle: handle, workspaceId: workspaceId)
        }
        oc.onActivateWindow = { [weak self] handle, workspaceId in
            self?.activateWindowFromOverview(handle: handle, workspaceId: workspaceId)
        }
        oc.onActivateWorkspace = { [weak self] workspaceId in
            self?.controller?.workspaceNavigationHandler.activateOverviewWorkspace(workspaceId) ?? false
        }
        oc.onCloseWindow = { [weak self] handle in
            self?.closeWindow(handle: handle) ?? false
        }
        overviewControllerStorage = oc
        return oc
    }

    init(
        controller: WMController,
        visibleOwnedWindowsProvider: @escaping () -> [NSWindow] = {
            OwnedWindowRegistry.shared.visibleWindows(kind: .utility)
        },
        frontOwnedWindow: @escaping (NSWindow) -> Void = { window in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        },
        requestApplicationUnhide: @escaping (pid_t) -> AppUnhideRequestResult = { pid in
            guard let app = NSRunningApplication(processIdentifier: pid),
                  !app.isTerminated
            else {
                return .applicationUnavailable
            }
            return app.unhide() ? .requestReportedSent : .requestReportedNotSent
        },
        unminimizeWindow: @escaping (AXWindowRef) -> Bool = AXWindowService.unminimize
    ) {
        self.controller = controller
        self.unminimizeWindow = unminimizeWindow
        floatingWindows = FloatingWindowRaiser(
            controller: controller,
            visibleOwnedWindowsProvider: visibleOwnedWindowsProvider,
            frontOwnedWindow: frontOwnedWindow
        )
        appReveal = AppRevealActions(controller: controller, requestApplicationUnhide: requestApplicationUnhide)
    }

    @discardableResult
    func raiseAllFloatingWindows() -> ExternalCommandResult {
        floatingWindows.raiseAllFloatingWindows()
    }

    func toggleFloatingFocus() -> ExternalCommandResult {
        floatingWindows.toggleFloatingFocus()
    }

    @discardableResult
    func completeAppRevealFocus(intentId: IntentID) -> Bool {
        appReveal.completeAppRevealFocus(intentId: intentId)
    }

    func openMenuAnywhere() {
        guard controller != nil else { return }
        MenuAnywhereController.shared.showNativeMenu()
    }

    func toggleOverview() {
        guard controller?.settings.overview.enabled == true else { return }
        controller?.layoutRefreshController.workspaceSwipe.cancelAll(reason: "overview")
        overviewController.toggle()
    }

    func openOverview() {
        guard controller?.settings.overview.enabled == true else { return }
        controller?.layoutRefreshController.workspaceSwipe.cancelAll(reason: "overview")
        overviewController.input.beginGestureScrollSuppression()
        overviewController.open()
    }

    func dismissOverview() {
        overviewControllerStorage?.input.dismissToSelection(animated: true)
    }

    var overviewState: OverviewState {
        overviewControllerStorage?.state ?? .closed
    }

    var isOverviewGestureActive: Bool {
        overviewControllerStorage?.isInteractiveTransitionActive == true
    }

    var overviewTransitionProgress: Double {
        overviewControllerStorage?.transitionProgress ?? 0
    }

    func beginOverviewGesture() -> Bool {
        guard controller?.settings.overview.enabled == true else { return false }
        controller?.layoutRefreshController.workspaceSwipe.cancelAll(reason: "overview")
        return overviewController.beginInteractiveTransition()
    }

    func updateOverviewGesture(
        cumulativeUnits: Double, timestamp: TimeInterval, recognitionMovement: SwipeEvent? = nil
    ) {
        overviewControllerStorage?.updateInteractiveTransition(
            cumulativeUnits: cumulativeUnits, timestamp: timestamp, recognitionMovement: recognitionMovement
        )
    }

    func endOverviewGesture(timestamp: TimeInterval?) {
        overviewControllerStorage?.endInteractiveTransition(timestamp: timestamp)
    }

    func handleOverviewHotkey(_ invocation: HotkeyInvocation) -> OverviewHotkeyDisposition {
        overviewControllerStorage?.input.handleHotkeyInvocation(invocation) ?? .inactive
    }

    func updateOverviewSettings() {
        overviewControllerStorage?.updateSettings()
    }

    func refreshOverviewShortcutsIfActive() {
        overviewControllerStorage?.refreshOverviewShortcutsIfActive()
    }

    func invalidateOverviewDeferredActionsForServiceStop() {
        overviewControllerStorage?.invalidateDeferredActionsForServiceStop()
    }

    func releaseOverviewController() {
        overviewControllerStorage?.invalidateDeferredActionsForServiceStop()
        overviewControllerStorage = nil
        controller?.niriEdgePictures.reconcileLiveStreams()
        controller?.surfaceReconciler.noteOverviewVisibilityChanged(isOpen: false)
    }

    func handleOverviewWindowRemoved(_ entry: WindowState) {
        overviewControllerStorage?.handleManagedWindowRemoved(entry)
    }

    func refreshOverviewProjection(
        affectedWorkspaceIds: Set<WorkspaceDescriptor.ID>,
        selectedToken: WindowToken? = nil
    ) {
        let selectedHandle = selectedToken.flatMap { controller?.workspaceManager.handle(for: $0) }
        overviewControllerStorage?.refreshCachedOverviewProjection(
            affectedWorkspaceIds: affectedWorkspaceIds,
            selectedHandle: selectedHandle
        )
    }

    func isOverviewOpen() -> Bool {
        overviewState.isOpen
    }

    private func activateWindowFromOverview(handle: WindowHandle, workspaceId: WorkspaceDescriptor.ID) {
        guard let controller else { return }
        guard let entry = controller.workspaceManager.entry(for: handle) else { return }
        if entry.layoutReason == .nativeFullscreen {
            guard let record = controller.workspaceManager.nativeFullscreenRecord(for: entry.token) else { return }
            controller.activateNativeFullscreenPlaceholder(record.originalToken)
            return
        }
        navigateToWindowInternal(
            token: handle.id, workspaceId: workspaceId, affectedWorkspaces: [workspaceId]
        )
    }

    func closeWindow(handle: WindowHandle) -> Bool {
        guard let controller else { return false }
        guard let entry = controller.workspaceManager.entry(for: handle) else { return false }

        guard let axRef = entry.axRef else {
            return controller.shellAppWindowManager.close(entry.token)
        }
        let element = axRef.element
        return MainThreadAXSpanTrace.measure(.closeButtonPress, pid: entry.pid, windowId: entry.windowId) {
            var closeButton: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute as CFString, &closeButton) == .success,
               let closeButton = AXUIElement.from(closeButton)
            {
                return performAXAction(
                    closeButton,
                    kAXPressAction as CFString,
                    noteKey: "performPressFailed"
                ) == .success
            }
            return false
        } succeeded: { $0 }
    }

    @discardableResult
    func navigateToWindow(handle: WindowHandle) -> Bool {
        guard let controller else { return false }
        guard let entry = controller.workspaceManager.entry(for: handle) else { return false }
        return navigateToWindowInternal(token: handle.id, workspaceId: entry.workspaceId)
    }

    @discardableResult
    func navigateToExplicitlySelectedWindow(
        handle: WindowHandle,
        restoringMinimizedWindow: Bool = false,
        focusOrigin: ManagedFocusOrigin = .keyboardOrProgrammatic
    ) -> Bool {
        guard let controller else { return false }
        let destination: AppRevealFocusDestination = controller.workspaceManager
            .scratchpadIndex(for: handle.id)
            .map { .scratchpadWindow(index: $0, monitorId: nil) } ?? .window
        return appReveal.requestIfNeeded(
            handle: handle, destination: destination,
            restoringMinimizedWindow: restoringMinimizedWindow, focusOrigin: focusOrigin
        )
    }

    @discardableResult
    func revealScratchpadWindowFromBar(
        handle: WindowHandle,
        index: ScratchpadIndex,
        monitorId: Monitor.ID
    ) -> Bool {
        appReveal.requestIfNeeded(
            handle: handle,
            destination: .scratchpadWindow(index: index, monitorId: monitorId),
            focusOrigin: .pointerSelection
        )
    }

    @discardableResult
    func revealScratchpadFromBar(
        handle: WindowHandle,
        index: ScratchpadIndex,
        monitorId: Monitor.ID?
    ) -> Bool {
        appReveal.requestIfNeeded(
            handle: handle,
            destination: .scratchpad(index: index, monitorId: monitorId)
        )
    }

    @discardableResult
    func focusWorkspaceFromBar(named name: String) -> Bool {
        guard let controller else { return false }
        if let currentWorkspace = controller.activeWorkspace() {
            controller.workspaceNavigationHandler.saveNiriViewportState(for: currentWorkspace.id)
        }

        guard let result = controller.workspaceManager.focusWorkspace(named: name) else { return false }
        return completeWorkspaceFocusFromBar(result, focusOrigin: .keyboardOrProgrammatic)
    }

    @discardableResult
    func focusWorkspaceFromBar(
        id workspaceId: WorkspaceDescriptor.ID,
        focusOrigin: ManagedFocusOrigin = .keyboardOrProgrammatic
    ) -> Bool {
        guard let controller else { return false }
        if let currentWorkspace = controller.activeWorkspace() {
            controller.workspaceNavigationHandler.saveNiriViewportState(for: currentWorkspace.id)
        }

        guard let result = controller.workspaceManager.focusWorkspace(id: workspaceId) else { return false }
        return completeWorkspaceFocusFromBar(result, focusOrigin: focusOrigin)
    }

    private func completeWorkspaceFocusFromBar(
        _ result: (workspace: WorkspaceDescriptor, monitor: Monitor),
        focusOrigin: ManagedFocusOrigin
    ) -> Bool {
        guard let controller else { return false }
        let focusedToken = controller.resolveAndSetWorkspaceFocusToken(for: result.workspace.id)
        if let focusedToken {
            _ = prepareDwindleNavigationTarget(focusedToken, workspaceId: result.workspace.id)
        }
        controller.layoutRefreshController
            .commitWorkspaceTransition(reason: .workspaceTransition) { [weak controller] in
                if let focusedToken {
                    controller?.focusWindow(focusedToken, origin: focusOrigin, isFocusRestoration: true)
                }
            }
        return true
    }

    @discardableResult
    func focusWindowFromBar(token: WindowToken) -> Bool {
        guard let controller else { return false }
        guard let handle = controller.workspaceManager.handle(for: token) else { return false }
        return focusWindowFromBar(handle: handle)
    }

    @discardableResult
    func focusWindowFromBar(
        handle: WindowHandle,
        focusOrigin: ManagedFocusOrigin = .keyboardOrProgrammatic
    ) -> Bool {
        guard let controller, let entry = controller.workspaceManager.entry(for: handle),
              restoreMinimizedWindowIfNeeded(entry, controller: controller)
        else { return false }
        let navigated = navigateToExplicitlySelectedWindow(
            handle: handle, restoringMinimizedWindow: entry.observedState.isMinimized, focusOrigin: focusOrigin
        )
        if navigated,
           let originalToken = AppRevealActions.suspendedNativeFullscreenOriginalToken(
               for: handle.id,
               controller: controller
           )
        {
            controller.activateNativeFullscreenPlaceholder(originalToken)
        }
        return navigated
    }
}

extension WindowActionHandler {
    func runningAppsWithWindows() -> [RunningAppInfo] {
        guard let controller else { return [] }
        let windows = controller.workspaceManager.windowQueries
        var groups = TrackedAppGroups()
        var icons: [WindowToken: NSImage] = [:]
        groups.collect(windows: windows, cache: controller.appInfoCache) { token, icon in
            icons[token] = icon
        }
        return groups.order.map { index in
            let app = groups.apps[index]
            let frame = windows.entry(for: app.token)?.axRef.flatMap(AXWindowService.framePreferFast)
                ?? controller.shellAppWindowManager.frame(for: app.token) ?? .zero
            return RunningAppInfo(
                id: TrackedAppGroups.key(bundleId: app.bundleId, pid: app.token.pid),
                pid: app.token.pid,
                bundleId: app.bundleId,
                appName: app.displayName,
                icon: icons[app.token],
                windowSize: frame.size
            )
        }
    }

    private func restoreMinimizedWindowIfNeeded(_ entry: WindowState, controller: WMController) -> Bool {
        if entry.target.hostedMetadata != nil {
            return controller.shellAppWindowManager.restoreFamilyIfMinimized(for: entry.token)
        }
        guard entry.observedState.isMinimized, let axRef = entry.axRef else { return true }
        guard unminimizeWindow(axRef) else { return false }
        controller.axEventHandler.updateWindowMinimizedState(false, token: entry.token)
        return true
    }
}
