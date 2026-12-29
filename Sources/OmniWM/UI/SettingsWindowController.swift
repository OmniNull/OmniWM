// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private static let size = NSSize(width: 1040, height: 832)

    private let presenter: HostedWindowPresenter
    private let navigation = SettingsNavigationModel()
    private let windowCornerPreferences = GlobalWindowCornerPreferences()

    init(presenter: HostedWindowPresenter = HostedWindowPresenter()) {
        self.presenter = presenter
    }

    var window: NSWindow? {
        presenter.window
    }

    private static var fittingSize: NSSize {
        let room = NSScreen.main?.visibleFrame.size ?? size
        return NSSize(width: min(size.width, room.width), height: min(size.height, room.height))
    }

    func show(
        settings: SettingsStore,
        controller: WMController,
        updateCoordinator: (any AppUpdateCoordinating)? = nil,
        section: SettingsSection? = nil,
        anchor: String? = nil,
        presentMonitorSetup: Bool = false,
        appRuleDraft: AppRuleDraft? = nil,
        launcherRequest: LauncherEditorRequest? = nil
    ) {
        let updateCoordinator = updateCoordinator ?? controller.statusBarController?.settingsMenuModel?
            .updateCoordinator
        windowCornerPreferences.refresh()
        controller.workspaceBarManager.updateShellPermissions(settings, reloadingManagedPolicy: true)
        if presenter.window == nil { navigation.startOver() }
        if presentMonitorSetup {
            navigation.requestMonitorSetupPresentation()
        } else if let section {
            navigation.request(SettingsRoute(section: section, anchor: anchor))
        }
        if let launcherRequest { navigation.presentLauncherEntry(launcherRequest) }
        if let appRuleDraft { navigation.presentRuleDraft(appRuleDraft) }

        if let window = presenter.window,
           controller.shellAppWindowManager.showSettingsWindow(window, shouldClose: closeGuard(for: window))
        {
            return
        }

        presenter.present(
            title: navigation.title,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            contentSize: Self.fittingSize,
            minSize: NSSize(width: 760, height: 560),
            configure: { [weak self] window in
                window.delegate = self
                controller.workspaceBarManager.shellConfiguration.formulaConfirmation = settings.formulaConfirmation
                settings.formulaConfirmation.canPresent = { [weak window] in
                    guard let window else { return false }
                    return window.isKeyWindow || window.attachedSheet?.isKeyWindow == true
                }
                self?.navigation.closeWindow = { [weak window] in window?.close() }
            },
            onWillClose: {
                settings.formulaConfirmation.canPresent = nil
                settings.formulaConfirmation.discard()
            },
            onPresented: { [weak self] window in
                guard let self else { return }
                controller.shellAppWindowManager.showSettingsWindow(window, shouldClose: closeGuard(for: window))
            },
            content: {
                SettingsView(
                    settings: settings,
                    controller: controller,
                    windowCornerPreferences: windowCornerPreferences,
                    updateCoordinator: updateCoordinator,
                    navigation: navigation
                )
            }
        )
    }

    private func closeGuard(for window: NSWindow) -> () -> Bool {
        { [weak self, weak window] in
            guard let self, let window else { return true }
            return windowShouldClose(window)
        }
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        navigation.leaveGuard?(nil) != true
    }
}
