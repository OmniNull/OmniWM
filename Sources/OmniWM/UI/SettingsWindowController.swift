// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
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
        destination: SettingsDestination? = nil,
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
        } else if let page = destination ?? section.map({ .page(SettingsRoute(section: $0, anchor: anchor)) }) {
            navigation.request(page)
        }
        if let launcherRequest { navigation.presentLauncherEntry(launcherRequest) }
        if let appRuleDraft { navigation.presentRuleDraft(appRuleDraft) }

        presenter.restore()
        if let window = presenter.window,
           controller.shellAppWindowManager.showSettingsWindow(window)
        {
            return
        }

        presenter.present(
            title: navigation.title,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            contentSize: Self.fittingSize,
            minSize: NSSize(width: 760, height: 560),
            configure: { window in
                controller.workspaceBarManager.shellConfiguration.formulaConfirmation = settings.formulaConfirmation
                settings.formulaConfirmation.canPresent = { [weak window] in
                    guard let window else { return false }
                    return window.isKeyWindow || window.attachedSheet?.isKeyWindow == true
                }
            },
            onWillClose: {
                settings.formulaConfirmation.canPresent = nil
                settings.formulaConfirmation.discard()
            },
            onPresented: { window in
                controller.shellAppWindowManager.showSettingsWindow(window)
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
}
