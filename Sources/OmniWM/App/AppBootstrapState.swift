// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation

@MainActor @Observable
public final class AppBootstrapState {
    var settings: SettingsStore?
    var controller: WMController?
    var updateCoordinator: (any AppUpdateCoordinating)?

    public init() {}

    public var isReady: Bool {
        settings != nil && controller != nil
    }

    public func showSettings() {
        guard let settings, let controller else { return }
        controller.settingsWindowController.show(
            settings: settings,
            controller: controller,
            updateCoordinator: updateCoordinator
        )
    }

    public func quitFromShortcut() {
        quitFromShortcut { NSApplication.shared.terminate(nil) }
    }

    func quitFromShortcut(terminate: () -> Void) {
        guard controller?.hasFrontmostOwnedWindow != false else { return }
        terminate()
    }
}
