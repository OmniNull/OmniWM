// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class StatusMenuModel {
    let settings: SettingsStore
    let communityService: CommunityCatalogService
    private(set) weak var controller: WMController?
    var cliManager: AppCLIManager?
    var updateCoordinator: (any AppUpdateCoordinating)?
    var checkForUpdatesAction: (() -> Void)?
    var ipcMenuEnabled = false
    var infoAlertPresenter: (String, String) -> Void
    var confirmationAlertPresenter: (String, String, String, String) -> Bool
    var settingsFileActionPerformer: (SettingsFileAction, SettingsStore) throws -> SettingsFileStatus
    private(set) var cliStatus: AppCLIExposureStatus?
    private(set) var menuPresentationGeneration = 0

    init(settings: SettingsStore, controller: WMController, communityService: CommunityCatalogService = .shared) {
        self.settings = settings
        self.communityService = communityService
        self.controller = controller
        infoAlertPresenter = { title, message in
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = title
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            NSApplication.shared.activate(ignoringOtherApps: true)
            _ = alert.runModal()
        }
        confirmationAlertPresenter = { title, message, confirmTitle, cancelTitle in
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = title
            alert.informativeText = message
            alert.addButton(withTitle: confirmTitle)
            alert.addButton(withTitle: cancelTitle)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn
        }
        settingsFileActionPerformer = { action, settings in
            try SettingsFileWorkflow.perform(
                action,
                settings: settings
            )
        }
    }

    var diagnosticsIssues: [DiagnosticsIssue] {
        controller?.diagnosticsIssues ?? []
    }

    var displaySpacesMode: DisplaySpacesMode {
        controller?.displaySpacesMode ?? .enabled
    }

    var isTraceCaptureActive: Bool {
        controller?.isTraceCaptureActive ?? false
    }

    var traceCapturePhase: TraceCapturePhase {
        controller?.traceCaptureStatus.phase ?? .idle
    }

    var traceCaptureProfile: TraceCaptureProfile? {
        controller?.traceCaptureStatus.profile
    }

    var canShowHiddenIcons: Bool {
        settings.effectiveHiddenBarEnabled && controller?.isHiddenBarHidingAvailable == true
    }

    func menuWillOpen() {
        menuPresentationGeneration += 1
        controller?.refreshDiagnosticsIssues()
        refreshCLIStatus()
    }

    var visibleToggleTiles: [ToggleTileSpec] {
        toggleTiles.filter { settings.statusMenu.isControlVisible($0.control.rawValue) }
    }

    func isMenuItemVisible(_ item: StatusMenuItem) -> Bool {
        settings.statusMenu.isMenuItemVisible(item)
    }

    var hasVisiblePrimaryRows: Bool {
        if canShowHiddenIcons, isMenuItemVisible(.hiddenIcons) { return true }
        if checkForUpdatesAction != nil, isMenuItemVisible(.checkForUpdates) { return true }
        if canEditBar, isMenuItemVisible(.editBar) { return true }
        return [StatusMenuItem.settings, .appRules, .openShellFolder, .community]
            .contains { isMenuItemVisible($0) }
    }

    var hasVisiblePageRows: Bool {
        [StatusMenuItem.advanced, .diagnostics, .helpLinks].contains { isMenuItemVisible($0) }
    }

    func refreshCLIStatus() {
        cliStatus = cliManager?.exposureStatus()
    }

    func menuDidClose() {
        menuPresentationGeneration += 1
    }

    var toggleTiles: [ToggleTileSpec] {
        let settings = settings
        weak let controller = controller
        var tiles: [ToggleTileSpec] = [
            ToggleTileSpec(
                control: .bordersEnabled,
                isOn: Binding(
                    get: { settings.borders.enabled },
                    set: {
                        settings.borders.enabled = $0
                        controller?.borderSettingsChanged()
                    }
                )
            ),
            ToggleTileSpec(
                control: .workspaceBarEnabled,
                isOn: Binding(
                    get: { settings.workspaceBar.enabled },
                    set: {
                        settings.workspaceBar.enabled = $0
                        controller?.setWorkspaceBarEnabled($0)
                    }
                )
            ),
            ToggleTileSpec(
                control: .preventSleepEnabled,
                isOn: Binding(
                    get: { SleepPreventionManager.shared.awake.on },
                    set: { controller?.performKeepAwake($0 ? .on : .off) }
                )
            ),
            ToggleTileSpec(
                control: .focusFollowsMouse,
                isOn: Binding(
                    get: { settings.focus.followsMouse },
                    set: {
                        settings.focus.followsMouse = $0
                        controller?.setFocusFollowsMouse($0)
                    }
                )
            ),
            ToggleTileSpec(
                control: .focusCrossesMonitorAtEdge,
                isOn: Binding(
                    get: { settings.focus.crossesMonitorAtEdge },
                    set: { settings.focus.crossesMonitorAtEdge = $0 }
                )
            ),
            ToggleTileSpec(
                control: .moveMouseToFocusedWindow,
                isOn: Binding(
                    get: { settings.focus.moveMouseToFocusedWindow },
                    set: {
                        settings.focus.moveMouseToFocusedWindow = $0
                        controller?.setMoveMouseToFocusedWindow($0)
                    }
                )
            ),
            ToggleTileSpec(
                control: .focusFollowsWindowToMonitor,
                isOn: Binding(
                    get: { settings.focus.followsWindowToMonitor },
                    set: { settings.focus.followsWindowToMonitor = $0 }
                )
            ),
            ToggleTileSpec(
                control: .moveCrossesMonitorAtEdge,
                isOn: Binding(
                    get: { settings.focus.moveCrossesMonitorAtEdge },
                    set: { settings.focus.moveCrossesMonitorAtEdge = $0 }
                )
            ),
            ToggleTileSpec(
                control: .mouseWarpEnabled,
                isOn: Binding(
                    get: { settings.warpsPointer },
                    set: { settings.pointer.enabled = $0 }
                ),
                isHeldOn: settings.monitors.arrangesAutomatically
            )
        ]
        if controller?.isHiddenBarHidingAvailable == true {
            tiles.append(
                ToggleTileSpec(
                    control: .hiddenBarEnabled,
                    isOn: Binding(
                        get: { settings.hiddenBar.resolvedEnabled },
                        set: { [weak self] enabled in
                            guard let self, let controller else { return }
                            Task {
                                do {
                                    try await ShellSettingsEdits.set(
                                        enabled,
                                        key: "enabled",
                                        table: "hiddenBar",
                                        settings: settings,
                                        controller: controller
                                    )
                                } catch {
                                    infoAlertPresenter(
                                        "Unable to Save Shell Settings",
                                        error.localizedDescription
                                    )
                                }
                            }
                        }
                    )
                )
            )
        }
        tiles.append(
            ToggleTileSpec(
                control: .inactiveDimmingEnabled,
                isOn: Binding(
                    get: { settings.borders.inactiveWindowDimming.enabled },
                    set: { _ = controller?.performInactiveDimming(.set(enabled: $0)) }
                )
            )
        )
        return tiles
    }

    func openSettings(section: SettingsSection? = nil) {
        guard let controller else { return }
        SettingsWindowController.shared.show(
            settings: settings,
            controller: controller,
            updateCoordinator: updateCoordinator,
            section: section
        )
    }

    var canEditBar: Bool {
        controller?.workspaceBarManager.canEditBar == true
    }

    func editBar() {
        controller?.workspaceBarManager.editBar()
    }

    func showHiddenIcons() {
        guard canShowHiddenIcons else { return }
        controller?.toggleHiddenBarPanel()
    }

    func openAppRules() {
        guard let controller else { return }
        AppRulesWindowController.shared.show(settings: settings, controller: controller)
    }

    func openShellFolder() {
        ShellProfiles
            .openFolder(ShellWidgetHost.shellDirectory(in: settings.settingsFileURL.deletingLastPathComponent()))
    }

    func checkForUpdates() {
        checkForUpdatesAction?()
    }

    func openWelcome() {
        controller?.commandHandler.openWelcome?()
    }

    func openSponsors() {
        controller?.openSponsorsWindow()
    }

    var communityTitle: String {
        switch communityService.updateCount {
        case 0: StatusMenuItem.community.title
        case 1: "Community · 1 update"
        case let count: "Community · \(count) updates"
        }
    }

    func openCommunity() {
        controller?.openCommunityWindow(showingUpdates: communityService.updateCount > 0)
    }

    func quit(terminate: @escaping @MainActor () -> Void = { NSApplication.shared.terminate(nil) }) {
        scheduleOnMainRunLoop(terminate)
    }

    func toggleTraceRecording(profile: TraceCaptureProfile = .problem) {
        guard let controller else { return }
        let wasRecording = controller.isTraceCaptureActive
        Task {
            switch await controller.toggleTraceCapture(desiredState: .toggle, profile: profile) {
            case .noChange,
                 .started:
                break
            case let .stopped(artifact):
                NSWorkspace.shared.activateFileViewerSelecting([artifact.url])
            case let .writeFailed(reason):
                infoAlertPresenter(
                    wasRecording
                        ? "Recording could not be saved"
                        : "Recording could not be started",
                    reason
                )
            }
        }
    }

    func performSettingsFileAction(_ action: SettingsFileAction) {
        do {
            _ = try settingsFileActionPerformer(
                action,
                settings
            )
        } catch {
            Log.config.error("settings file action failed: \(error.localizedDescription)")
        }
    }
}

extension StatusMenuModel {
    func installCLI() {
        guard let cliManager else { return }
        let status = cliManager.exposureStatus()
        guard case let .notInstalled(linkURL, directoryOnPath) = status else {
            cliStatus = status
            return
        }

        let directoryURL = linkURL.deletingLastPathComponent()
        var message =
            "OmniWM will create a symlink at \(linkURL.path) pointing to its bundled omniwmctl binary."
        if !directoryOnPath {
            message +=
                "\n\n\(directoryURL.path) is not currently in your PATH, so Terminal may not find `omniwmctl` until you add that directory."
        }

        guard confirmationAlertPresenter(
            "Install CLI to PATH?",
            message,
            "Install",
            "Cancel"
        ) else {
            return
        }

        do {
            let result = try cliManager.installCLIToPATH()
            cliStatus = cliManager.exposureStatus()
            infoAlertPresenter("CLI Installed", installResultMessage(result))
        } catch {
            infoAlertPresenter("CLI Install Failed", error.localizedDescription)
        }
    }

    func removeCLI() {
        guard let cliManager else { return }
        guard confirmationAlertPresenter(
            "Remove CLI from PATH?",
            "OmniWM will remove the symlink it created for `omniwmctl`.",
            "Remove",
            "Cancel"
        ) else {
            return
        }

        do {
            let result = try cliManager.removeInstalledCLI()
            cliStatus = cliManager.exposureStatus()
            infoAlertPresenter("CLI Link Updated", installResultMessage(result))
        } catch {
            infoAlertPresenter("CLI Removal Failed", error.localizedDescription)
        }
    }

    func installResultMessage(_ result: AppCLIInstallResult) -> String {
        switch result {
        case let .installed(linkURL, directoryOnPath),
             let .alreadyInstalled(linkURL, directoryOnPath):
            let state = directoryOnPath
                ? "You can now run `omniwmctl` from Terminal."
                :
                "Add \(linkURL.deletingLastPathComponent().path) to PATH before using `omniwmctl` in Terminal."
            return "\(linkURL.path)\n\n\(state)"
        case let .homebrewManaged(linkURL):
            return "Homebrew already manages `omniwmctl` at \(linkURL.path)."
        case let .notInstalled(linkURL):
            return "No OmniWM-managed CLI symlink was found at \(linkURL.path)."
        case let .removed(linkURL):
            return "Removed OmniWM's CLI symlink at \(linkURL.path)."
        }
    }
}
