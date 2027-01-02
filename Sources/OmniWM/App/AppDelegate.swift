// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMIPC

struct MonitorSetupPresentationPolicy {
    static func shouldAutomaticallyPresent(
        status: MonitorSetupStatus,
        monitors: [Monitor],
        launchOverlayFinished: Bool
    ) -> Bool {
        status == .notPresented
            && monitors.count >= 2
            && monitors.allSatisfy { $0.frame.width > 1 && $0.frame.height > 1 }
            && launchOverlayFinished
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public nonisolated(unsafe) weak static var sharedBootstrap: AppBootstrapState?

    override public init() {
        super.init()
    }

    var welcomeWindowController = WelcomeWindowController.shared
    var newYearGreeting = NewYearGreetingController()
    private var statusBarController: StatusBarController?
    private var ipcServer: IPCServerLifecycle?
    private var cliManager: AppCLIManager?
    private var updateCoordinator: (any AppUpdateCoordinating)?
    private var runtimeStateStore: RuntimeStateStore?
    private var launchOverlayController: LaunchOverlayController?
    private(set) var settingsConfigNoticeController: SettingsConfigNoticeController?
    private(set) var monitorSetupScreenObserver: NSObjectProtocol?
    private(set) var monitorSetupEvaluationTask: Task<Void, Never>?
    private var launchOverlayFinished = false
    private var didFinishBootstrap = false
    private var terminationPending = false

    public func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        if !AppPresence.shared.comeForward() { Self.sharedBootstrap?.showSettings() }
        return false
    }

    public func applicationDidFinishLaunching(_: Notification) {
        AppPresence.shared.launched()
        allowQuittingWithOpenSheets()
        KeyboardLegends.followCurrentLayout()
        _ = OmniWMBuildInfo.executableSHA256
        bootstrapApplication()
    }

    public func applicationWillTerminate(_: Notification) {
        settingsConfigNoticeController = nil
        statusBarController?.cleanup()
        if let controller = AppDelegate.sharedBootstrap?.controller {
            controller.stopConfigScript()
            if !terminationPending { controller.serviceLifecycleManager.stop() }
            controller.workspaceManager.flushPersistedWindowRestoreCatalogNow()
        }
        AppDelegate.sharedBootstrap?.settings?.flushNow()
        stopMonitorSetupPresentationObservation()
        stopIPCServer()
        runtimeStateStore?.flushNow()
    }

    func bootstrapApplication() {
        let checker = LaunchConflictChecker()
        LaunchConflictGate.run(
            scan: checker.scan,
            present: { reason in
                self.presentLaunchConflictAlert(reason: reason, rescan: checker.scan)
            },
            onClear: beginPermissionGate,
            onQuit: { NSApplication.shared.terminate(nil) }
        )
    }

    private func beginPermissionGate() {
        guard !didFinishBootstrap, !welcomeWindowController.isVisible, !newYearGreeting.isVisible else { return }

        let runtimeState = RuntimeStateStore(directory: OmniWMStoragePaths.live.stateDirectory)
        runtimeStateStore = runtimeState
        InactiveWindowDimmer.recover(runtimeState)
        let permissions = LaunchPermissionsModel()
        guard !runtimeState.welcomePresented || !permissions.snapshot.isComplete else {
            finishBootstrap(runtimeState: runtimeState)
            return
        }

        greetThenWelcome(runtimeState: runtimeState, permissions: permissions)
    }

    func greetThenWelcome(runtimeState: RuntimeStateStore, permissions: LaunchPermissionsModel) {
        guard !runtimeState.welcomePresented else {
            beginWelcome(runtimeState: runtimeState, permissions: permissions)
            return
        }
        newYearGreeting.showIfDue(
            runtimeState, animates: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ) { [weak self] in
            self?.beginWelcome(runtimeState: runtimeState, permissions: permissions)
        }
    }

    private func beginWelcome(runtimeState: RuntimeStateStore, permissions: LaunchPermissionsModel) {
        let flow = WelcomeFlow(
            reason: runtimeState.welcomePresented ? .permissionsOnly : .firstRun, permissions: permissions,
            plan: runtimeState.welcomePresented ? nil : runtimeState.welcomePlan,
            isNewSetup: !SettingsFilePersistence.hasSettings(in: OmniWMStoragePaths.live.configDirectory)
        )
        flow.remember = { runtimeState.welcomePlan = $0 }
        welcomeWindowController.begin(
            flow, runtimeState: runtimeState,
            start: { [weak self] in
                KeyboardLegends.followCurrentLayout()
                self?.finishBootstrap(runtimeState: runtimeState)
            },
            quit: { NSApplication.shared.terminate(nil) }
        )
    }

    func finishBootstrap(runtimeState: RuntimeStateStore) {
        guard !didFinishBootstrap else { return }
        didFinishBootstrap = true
        let storagePaths = OmniWMStoragePaths.live
        let settings = TOMLImportLaunch.loadSettings(
            configDirectory: storagePaths.configDirectory, runtimeState: runtimeState
        )
        welcomeWindowController.flow?.apply(to: settings)
        let menuBarHold = MenuBarAutohideHold(runtimeState: runtimeState)
        let hiddenBarController = HiddenBarController.live(
            settings: settings,
            menuBarHold: menuBarHold,
            stateDirectory: storagePaths.stateDirectory
        )
        let controller = WMController(
            settings: settings,
            hiddenBarController: hiddenBarController,
            clipboardHistoryDirectory: storagePaths.stateDirectory
        )
        controller.workspaceBarManager.menuBarHold = menuBarHold
        controller.workspaceBarManager.installNativeObservers()
        controller.applyPersistedSettings(settings)
        controller.surfaceReconciler.replayInactiveDimmingRecords()
        controller.shellAppCatalog.startObserving()
        startSystemPreferenceObservation(controller)
        let cliManager = AppCLIManager()
        let updateCoordinator = UpdateCoordinator(settings: settings, runtimeState: runtimeState)
        self.cliManager = cliManager
        self.updateCoordinator = updateCoordinator

        AppDelegate.sharedBootstrap?.settings = settings
        AppDelegate.sharedBootstrap?.controller = controller
        AppDelegate.sharedBootstrap?.updateCoordinator = updateCoordinator

        FatalCapture.install(controllerProvider: { AppDelegate.sharedBootstrap?.controller })
        controller.pendingCrashReport = FatalCapture.consumePending()

        statusBarController = StatusBarController(
            settings: settings,
            controller: controller,
            hiddenBarController: hiddenBarController,
            cliManager: cliManager,
            updateCoordinator: updateCoordinator
        )
        controller.statusBarController = statusBarController
        settingsConfigNoticeController = SettingsConfigNoticeController(
            settings: settings,
            ownedWindowRegistry: controller.ownedWindowRegistry
        )
        observeSettings(settings, controller: controller)
        statusBarController?.setup()
        startIPC(settings: settings, controller: controller)
        updateCoordinator.startAutomaticChecks(alongside: controller.checkCommunityUpdates(runtimeState:))

        beginLaunchPresentation(runtimeState: runtimeState, controller: controller)
    }

    private func startIPC(settings: SettingsStore, controller: WMController) {
        do {
            try setIPCEnabled(settings.ipcEnabled, controller: controller)
        } catch {
            presentInfoAlert(
                title: "IPC Failed to Start",
                message: error.localizedDescription
            )
            settings.recordFailedIPCStart()
        }
    }

    private func observeSettings(_ settings: SettingsStore, controller: WMController) {
        controller.commandHandler.openWelcome = { [weak self, weak controller] in
            if let controller { self?.presentWelcome(settings: settings, controller: controller) }
        }
        let configDirectory = settings.settingsFileURL.deletingLastPathComponent()
        ConfigAuthoringFiles.install(in: configDirectory)
        controller.startConfigScript(at: configDirectory.appendingPathComponent(ConfigScriptController.fileName))
        settings.onExternalClaimsChanged = { [weak controller] in
            controller?.serviceLifecycleManager.updateExternalClaims()
        }
        controller.serviceLifecycleManager.checkExternalClaimsAtLaunch()
        settings.onIPCEnabledChanged = { [weak self, weak controller] isEnabled in
            guard let self, let controller else { return }
            do {
                try self.setIPCEnabled(isEnabled, controller: controller)
            } catch {
                self.presentInfoAlert(
                    title: "IPC Failed to Start",
                    message: error.localizedDescription
                )
                if isEnabled {
                    settings.recordFailedIPCStart()
                }
            }
        }
        settings.onExternalSettingsReloaded = { [weak controller] in
            guard let controller else { return }
            controller.applyPersistedSettings(settings)
            controller.shellAppCatalog.requestRefresh()
        }
        controller.observeConfirmedSettingsEdits()
        observeConfigNotices(settings, controller: controller)
    }

    func startIPCServer(controller: WMController) throws {
        if ipcServer != nil {
            stopIPCServer()
        }
        let server = IPCServer(controller: controller)
        try server.start()
        ipcServer = server
    }

    func setIPCEnabled(_ enabled: Bool, controller: WMController) throws {
        if enabled {
            try startIPCServer(controller: controller)
        } else {
            stopIPCServer()
        }
    }

    private func stopIPCServer() {
        ipcServer?.stop()
        ipcServer = nil
    }

    func startMonitorSetupPresentationObservation() {
        guard monitorSetupScreenObserver == nil else { return }
        monitorSetupScreenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleMonitorSetupEvaluation()
            }
        }
    }

    func scheduleMonitorSetupEvaluation() {
        guard launchOverlayFinished, monitorSetupScreenObserver != nil,
              !welcomeWindowController.isVisible else { return }
        monitorSetupEvaluationTask?.cancel()
        monitorSetupEvaluationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.evaluateMonitorSetupPresentation()
        }
    }

    func evaluateMonitorSetupPresentation(monitors: [Monitor] = Monitor.current()) {
        guard let bootstrap = AppDelegate.sharedBootstrap,
              let settings = bootstrap.settings,
              let controller = bootstrap.controller
        else { return }
        let shouldPresent = MonitorSetupPresentationPolicy.shouldAutomaticallyPresent(
            status: settings.monitorSetupStatus,
            monitors: settings.monitors.managedDisplays(in: monitors),
            launchOverlayFinished: launchOverlayFinished
        )
        guard shouldPresent, !welcomeWindowController.isVisible else {
            if settings.monitorSetupStatus != .notPresented {
                stopMonitorSetupPresentationObservation()
            }
            return
        }

        settings.monitorSetupStatus = .dismissed
        stopMonitorSetupPresentationObservation()
        SettingsWindowController.shared.show(
            settings: settings,
            controller: controller,
            updateCoordinator: bootstrap.updateCoordinator,
            presentMonitorSetup: true
        )
    }

    func stopMonitorSetupPresentationObservation() {
        monitorSetupEvaluationTask?.cancel()
        monitorSetupEvaluationTask = nil
        if let monitorSetupScreenObserver {
            NotificationCenter.default.removeObserver(monitorSetupScreenObserver)
            self.monitorSetupScreenObserver = nil
        }
    }

    private func presentLaunchConflictAlert(
        reason: LaunchConflictBlockReason,
        rescan: @escaping @MainActor () -> LaunchConflictCheckResult
    ) -> LaunchConflictGateAction {
        let previousApplication = NSWorkspace.shared.frontmostApplication.flatMap { application in
            application.processIdentifier == getpid() ? nil : application
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        switch reason {
        case let .conflicts(conflicts):
            alert.messageText = "Conflicting Window Managers Detected"
            let conflictList = conflicts.map { "• \($0.displayName)" }.joined(separator: "\n")
            alert.informativeText = "OmniWM has not started. Quit these window managers or stop their background services. OmniWM continues automatically once they are gone, or click Check Again:\n\n\(conflictList)"
        case let .unidentifiedProcess(pid):
            alert.messageText = "Couldn’t Identify a Running Process"
            alert.informativeText = "OmniWM has not started because it could not identify process \(pid) (see `ps -p \(pid)`). It retries every second; click Check Again to retry now, or quit OmniWM."
        case .scanUnavailable:
            alert.messageText = "Couldn’t Check Running Processes"
            alert.informativeText = "OmniWM has not started because it could not safely inspect every running process. It retries every second; click Check Again to retry now, or quit OmniWM."
        }
        alert.addButton(withTitle: "Check Again")
        alert.addButton(withTitle: "Quit OmniWM")
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        NSApplication.shared.activate(ignoringOtherApps: true)
        let autoRecheck = LaunchConflictAutoRecheck(scan: rescan) {
            NSApplication.shared.abortModal()
        }
        autoRecheck.start()
        let response = alert.runModal()
        autoRecheck.stop()
        let action: LaunchConflictGateAction = response == .alertSecondButtonReturn ? .quit : .checkAgain
        if action == .checkAgain {
            NSApplication.shared.deactivate()
            if let previousApplication, !previousApplication.isTerminated {
                previousApplication.activate(options: [])
            }
        }
        return action
    }

    private func confirmQuitWithoutSavingClipboardHistory(_ error: Error) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clipboard History Could Not Be Saved"
        alert.informativeText = "\(error.localizedDescription)\n\nQuit anyway? Unsaved clipboard history will be lost."
        alert.addButton(withTitle: "Keep OmniWM Open")
        alert.addButton(withTitle: "Quit Without Saving")
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}

extension AppDelegate {
    private func presentInfoAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApplication.shared.activate(ignoringOtherApps: true)
        _ = alert.runModal()
    }

    private func beginLaunchPresentation(runtimeState: RuntimeStateStore, controller: WMController) {
        startMonitorSetupPresentationObservation()
        let overlay = LaunchOverlayController()
        launchOverlayController = overlay
        overlay.play(
            runtimeState: runtimeState,
            animationsEnabled: controller.motionPolicy.animationsEnabled
        ) { [weak self] in
            guard let self else { return }
            launchOverlayController = nil
            launchOverlayDidFinish(runtimeState: runtimeState, controller: controller)
        }
    }

    private func observeConfigNotices(_ settings: SettingsStore, controller: WMController) {
        settings.onConfigNoticeChanged = { [weak self, weak controller] in
            controller?.refreshDiagnosticsIssues()
            self?.refreshConfigNotice()
        }
        settings.onConfigScriptNoticeChanged = { [weak self] in self?.refreshConfigNotice() }
    }

    private func refreshConfigNotice() {
        guard launchOverlayFinished else { return }
        settingsConfigNoticeController?.refresh()
        AppDelegate.sharedBootstrap?.controller?.serviceLifecycleManager.reconcileDisplayArrangement()
    }

    func launchOverlayDidFinish(runtimeState: RuntimeStateStore, controller: WMController) {
        newYearGreeting.showIfDue(runtimeState, animates: controller.motionPolicy.animationsEnabled) { [weak self] in
            self?.settleAfterLaunch(runtimeState: runtimeState, controller: controller)
        }
    }

    private func settleAfterLaunch(runtimeState: RuntimeStateStore, controller: WMController) {
        launchOverlayFinished = true
        settingsConfigNoticeController?.refresh()
        startOfferingDisplayArrangement(controller: controller)
        presentWelcomeIfNeeded(runtimeState: runtimeState, controller: controller)
    }

    private func presentWelcomeIfNeeded(runtimeState: RuntimeStateStore, controller: WMController) {
        if welcomeWindowController.flow?.reason == .permissionsOnly { welcomeWindowController.close() }
        guard welcomeWindowController.isVisible else {
            if runtimeState.featureAccessPlace == nil {
                scheduleMonitorSetupEvaluation()
            } else {
                presentWelcome(settings: controller.settings, controller: controller)
            }
            return
        }
        runtimeState.welcomePresented = true
        runtimeState.welcomePlan = nil
        runtimeState.welcomeSetupChange = nil
        welcomeWindowController.continueAfterStart(with: controller) { [weak self] in
            self?.scheduleMonitorSetupEvaluation()
        }
    }

    func presentWelcome(settings: SettingsStore, controller: WMController) {
        monitorSetupEvaluationTask?.cancel()
        monitorSetupEvaluationTask = nil
        welcomeWindowController.show(settings: settings, controller: controller) { [weak self] in
            self?.scheduleMonitorSetupEvaluation()
        }
    }

    private func startSystemPreferenceObservation(_ controller: WMController) {
        controller.motionPolicy.systemReducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak controller] _ in
            Task { @MainActor [weak controller] in
                controller?.motionPolicy.systemReducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            }
        }
        for name in [
            Notification.Name("NSWorkspaceIconAppearanceConfigurationDidChangeNotification"),
            Notification.Name("NSWorkspaceMenuBarAppearanceDidChangeNotification")
        ] {
            _ = NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak controller] _ in
                Task { @MainActor [weak controller] in
                    guard let controller else { return }
                    LauncherIconStore.shared.clear()
                    controller.workspaceBarManager.refreshShellIcons()
                }
            }
        }
    }

    public func applicationShouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        guard let controller = AppDelegate.sharedBootstrap?.controller else { return .terminateNow }
        return deferTermination(
            stop: { completion in
                Task { @MainActor in
                    guard await self.prepareShellForQuit(
                        controller: controller,
                        confirmDiscard: self.confirmQuitWithoutSavingClipboardHistory
                    ) else {
                        self.terminationPending = false
                        application.reply(toApplicationShouldTerminate: false)
                        return
                    }
                    await CommunityWindowController.shared.finish()
                    await controller.stopConfigScriptForQuit()
                    controller.serviceLifecycleManager.stopRestoringWindows(forQuit: true, completion: completion)
                }
            },
            reply: {
                controller.workspaceManager.flushPersistedWindowRestoreCatalogNow()
                application.reply(toApplicationShouldTerminate: true)
            }
        )
    }

    func deferTermination(
        stop: @escaping (@escaping @MainActor @Sendable () -> Void) -> Void,
        reply: @escaping @MainActor @Sendable () -> Void
    ) -> NSApplication.TerminateReply {
        guard !terminationPending else { return .terminateLater }
        terminationPending = true
        Task { @MainActor in stop(reply) }
        return .terminateLater
    }
}
