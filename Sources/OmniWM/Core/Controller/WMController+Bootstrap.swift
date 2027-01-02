// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

extension WMController {
    func configureInputRouting() {
        configureInputTapRecovery(hotkeys.tapRecovery)
        presentationShortcutCache.layoutObserver.observe { [weak self] in
            KeyboardLegends.followCurrentLayout()
            self?.presentationShortcutLayoutDidChange(KeyboardLayoutKeyCode.charactersByKeyCode())
        }
        axManager.isWindowParked = { [workspaceManager] windowId in
            workspaceManager.withEntry(forWindowId: windowId) { $0.hiddenState != nil } == true
        }
        axManager.onParkFrameApplyFailed = { [weak self] result in
            self?.layoutRefreshController.repairLayoutTransientPark(after: result)
        }
        intentLedger.seqProvider = { [eventIntake] in eventIntake.lastSeq }
        intentLedger.deadlineWheel = deadlineWheel
        focusPolicyEngine.intentLedger = intentLedger
        focusPolicyEngine.deadlineWheel = deadlineWheel
        hotkeys.isMouseButtonCaptured = { [weak self] button in
            self?.mouseEventHandler.tapInputs.capturedOtherMouseButton == button
        }
        hotkeys.onCommand = { [weak self] invocation in
            guard let self else { return }
            if !eventIntake.enqueue(.hotkeyInvocation(invocation)) {
                _ = CommandHandler.handleHotkeyInvocation(invocation, controller: self)
            }
        }
        hotkeys.onDragEscape = { [weak self] in self?.mouseEventHandler.cancelDragWithEscape() }
        hotkeys.onKeyboardModeChange = { [weak self] kind in
            self?.keyboardModeDidChange(kind)
        }
        hotkeys.isKeyboardModeArmingBlocked = { [weak self] in
            guard let self else { return true }
            return secureInputMonitor.isSecureInputActive || isLockScreenActive
        }
        hotkeys.onWindowSwitcherAction = { [weak self] action, generation in
            guard let self else { return }
            if !eventIntake.enqueue(.windowSwitcherAction(action, generation: generation)) {
                DispatchQueue.main.async { [weak self] in
                    self?.handleWindowSwitcherAction(action, generation: generation)
                }
            }
        }
        settings.onDynamicHotkeysChanged = { [weak self] in
            guard let self else { return }
            updateHotkeyBindings(settings.hotkeyBindings)
        }
    }

    func configureMotionCallbacks() {
        settings.gestures.onWorkspaceSwipeEnabledChange = { [weak self] in
            self?.layoutRefreshController.workspaceSwipe.syncAvailability()
        }
        settings.onSlideWorkspaceSwitchesChanged = { [weak self] in
            self?.layoutRefreshController.workspaceSwipe.syncAvailability()
        }
        settings.onPicturesWhileSlidingChanged = { [weak self] _ in
            self?.syncPicturesWhileSliding()
        }
        settings.workspaces.onFocusBorderFadeDisabled = { [weak self] in
            self?.surfaceReconciler.cancelWorkspaceBorderFade()
        }
        motionPolicy.onAnimationsEnabledChange = { [weak self] in
            guard let self else { return }
            if !motionPolicy.animationsEnabled { surfaceReconciler.cancelWorkspaceBorderFade() }
            layoutRefreshController.workspaceSwipe.syncAvailability()
            workspaceBarManager.refreshShellShaders()
            shellAppWindowManager.refreshMotion()
            commandPaletteController.presentation.refreshMotion()
        }
    }

    func configureSurfaceCallbacks() {
        configureAppTheming()
        settings.focus.onParkingEdgeSettingsChange = { [weak self] in
            self?.surfaceReconciler.noteWorldChanged()
        }
        traceCaptureCoordinator.onStateChange = { [weak self] in
            self?.syncScopeValidationWithRecording()
            self?.statusBarController?.handleTraceCaptureStateChange()
        }
        secureInputIndicator.openHotkeysSettings = { [weak self] in
            self?.statusBarController?.openSettings(section: .hotkeys)
        }
        secureInputIndicator.showsExplanationAutomatically = settings.showSecureInputExplanation
        settings.onShowSecureInputExplanationChanged = { [weak self] enabled in
            self?.secureInputIndicator.showsExplanationAutomatically = enabled
        }
        tabRailManager.ringOrderedAbove = { [weak self] in self?.surfaceReconciler.ringWindowId(orderedAbove: $0) }
        tabRailManager.onDrag = { [weak self] drag in
            self?.mouseEventHandler.handleTabRailDrag(drag)
        }
        tabRailManager.acceptsDrags = { [weak self] info in
            guard let self else { return false }
            switch info.owner {
            case .niriColumn: return isNiriStrip(info.workspaceId)
            case .dwindleTile: return workspaceManager.activeLayoutKind(for: info.workspaceId) == .dwindle
            }
        }
        tabRailManager.onSelect = { [weak self] info, visualIndex, token in
            guard let self else { return }
            switch info.owner {
            case .niriColumn:
                layoutRefreshController.selectTabInNiri(
                    info: info,
                    visualIndex: visualIndex,
                    expectedToken: token
                )
            case .dwindleTile:
                dwindleLayoutHandler.selectGroupMember(
                    info: info,
                    visualIndex: visualIndex,
                    expectedToken: token
                )
            }
        }
    }

    func configureWorldCallbacks() {
        workspaceManager.onHostedFamilyWorkspaceChanged = { [weak self] token, workspace in
            self?.retargetHostedChildFocus(afterMoving: token, to: workspace)
        }
        workspaceManager.onSessionStateChanged = { [weak self] surfaceScope in
            self?.handleSessionStateChanged(surfaceScope: surfaceScope)
        }
        workspaceManager.onRuntimeInvalidation = { [weak self] workspaceId, domains, surfaceScope in
            self?.handleRuntimeInvalidation(
                workspaceId: workspaceId,
                domains: domains,
                surfaceScope: surfaceScope
            )
        }
        workspaceManager.onWindowPresenceObserved = { [weak self] handle in
            self?.layoutRefreshController.recordWindowPresence(handle)
            self?.axEventHandler.probeUnresolvedNativeFocus(after: handle.token)
        }
        workspaceManager.onWindowRemoved = { [weak self] entry in
            self?.windowMarkRegistry.retire(entry.token)
            self?.windowActionHandlerStorage?.handleOverviewWindowRemoved(entry)
            self?.layoutRefreshController.workspaceSwipe.windowRemoved(entry.token)
            self?.layoutRefreshController.slidePictures?.windowRemoved(entry.token)
            self?.niriEdgePictures.remove(entry.token)
            PreviewCaptureCoordinator.shared.windowRemoved(entry.token)
            self?.windowSwitcherControllerStorage?.refreshWindows()
        }
        workspaceManager.onDeferredWorkspaceMonitorMove = { [weak self] outcome in
            self?.layoutRefreshController.commitWorkspaceMonitorTransition(outcome)
        }
        workspaceManager.onAnimationMotionsWillBeRemoved = { [weak self] workspaceIds in
            guard let self else { return }
            for workspaceId in workspaceIds {
                self.niriLayoutHandler.terminateViewportGesture(
                    for: workspaceId,
                    disposition: .settleLiveOffset
                )
                let displayIds = self.niriLayoutHandler.scrollAnimationByDisplay.compactMap { displayId, registered in
                    registered == workspaceId ? displayId : nil
                }
                for displayId in displayIds {
                    self.layoutRefreshController.stopScrollAnimation(for: displayId)
                }
                for displayId in self.dwindleLayoutHandler.animationDisplayIds(for: workspaceId) {
                    self.layoutRefreshController.stopDwindleAnimation(for: displayId)
                }
            }
        }
    }

    func configureFocusAndMenuCallbacks() {
        focusPolicyEngine.onLeaseChanged = { [weak self] lease in
            self?.workspaceManager.recordReconcileEvent(
                .focusLeaseChanged(
                    lease: lease,
                    source: .focusPolicy
                )
            )
            self?.surfaceReconciler.reapplyParkingEdgeMasks()
        }
        MenuAnywhereController.shared.navigationKeys = { [weak presentationShortcutCache] in
            presentationShortcutCache?.shortcuts.menuNavigation ?? .init()
        }
        MenuAnywhereController.shared.onMenuTrackingChanged = { [weak self] isTracking in
            guard let self else { return }
            if isTracking {
                self.focusPolicyEngine.beginLease(
                    owner: .nativeMenu,
                    reason: "menu_anywhere",
                    suppressesFocusFollowsMouse: true,
                    duration: nil
                )
            } else {
                self.focusPolicyEngine.endLease(owner: .nativeMenu)
            }
        }
        self.hiddenBarController.onCursorWarp = { [weak self] point in
            self?.mouseWarpHandler.noteProgrammaticCursorMove(to: point)
        }
        ownedWindowRegistry.onWindowWillClose = { [weak self] in
            self?.releaseStaleOwnedSurfaceFocus()
        }
        AppPresence.shared.hiddenChanged = { [weak self] window, isHidden in
            self?.shellAppWindowManager.setMinimized(isHidden, window: window)
            self?.releaseStaleOwnedSurfaceFocus()
        }
    }

    func setHotkeyRecordingActive(_ active: Bool) {
        hotkeys.setCommandHotkeysSuspended(active)
        refreshHotkeyFailureSnapshots()
    }

    func presentSeparateSpacesAlert() {
        Task { @MainActor in
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Enable “Displays have separate Spaces”"
            alert.informativeText = "OmniWM requires the macOS setting “Displays have separate Spaces.” Turn it on in System Settings > Desktop & Dock > Mission Control, then log out and back in. Window management stays paused until it is enabled."
            alert.addButton(withTitle: "OK")
            _ = alert.runModal()
        }
    }

    func startConfigScript(at fileURL: URL) {
        guard configScript == nil else { return }
        let script = ConfigScriptController(
            fileURL: fileURL,
            settings: settings,
            loader: configScriptLoader,
            wmController: self,
            recipeStore: flexRecipeStore
        ) { [weak self] resolution in
            guard let self else { return }
            updateHotkeyBindings(settings.hotkeyBindings, scriptResolution: resolution)
        }
        script.onDiagnosticChanged = { [weak self] diagnostic in self?.configScriptDiagnostic = diagnostic }
        script.onRulesChanged = { [weak self] in self?.updateAppRules() }
        configScript = script
        script.start()
    }

    func stopConfigScript() {
        configScript?.stop()
        configScript = nil
    }

    func stopConfigScriptForQuit() async {
        guard let script = configScript else { return }
        stopConfigScript()
        await script.waitForLaunchCancellation()
    }

    func updateHotkeyBindings(
        _ bindings: [HotkeyBinding],
        force: Bool = false,
        scriptResolution: ConfigScriptShortcutResolution? = nil
    ) {
        if let mask = windowRuleEngine.shortcutYields.hyperMask, mask != settings.hyperKeyModifiers.carbonMask {
            reloadRuleShortcutYields()
        }
        let resolved = scriptResolution ?? configScript?.resolveBindings(for: bindings)
        let enabledBindings = resolved?.bindings ?? bindings.filter {
            !$0.command.isPresentationLocal && settings.isCommandFeatureEnabled($0.command)
        }
        hotkeys.updateBindings(
            enabledBindings,
            systemHyperTrigger: settings.systemHyperTrigger,
            capsLockTapEnabled: settings.capsLockTapEnabled,
            namedModes: resolved?.namedModes,
            force: force,
            preservingRegistrations: resolved?.preservingRegistrations == true
        )
        keyboardModeIndicator.commandLabels = resolved?.commandLabels ?? [:]
        mouseEventHandler.syncTapFilterSnapshot()
        layoutRefreshController.slidePictures?.setShortcuts(enabledBindings)
        if scriptResolution == nil {
            configScript?.publishDiagnostics(overrides: resolved?.overrides)
        }
        if presentationShortcutCache.updateBindings(settings.hotkeyBindings, effectiveBindings: enabledBindings) {
            refreshOpenPresentationShortcuts()
        }
        refreshHotkeyFailureSnapshots()
        refreshDiagnosticsIssues()
        refreshKeyboardModeIndicator()
    }

    func presentationShortcuts() -> PresentationShortcuts {
        presentationShortcutCache.shortcuts
    }

    func presentationShortcutLayoutDidChange(_ layout: [UInt16: UInt16]) {
        guard presentationShortcutCache.updateLayout(layout) else { return }
        refreshOpenPresentationShortcuts()
    }

    private func refreshOpenPresentationShortcuts() {
        if focusPolicyEngine.hasLease(owner: .commandPalette) {
            commandPaletteController.refreshPaletteShortcutsIfVisible()
        }
        windowActionHandlerStorage?.refreshOverviewShortcutsIfActive()
    }

    var isHyperTriggerActive: Bool {
        hotkeys.isHyperTriggerActive
    }
}
