// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWM
import SwiftUI

@main
struct OmniWMApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var bootstrap: AppBootstrapState

    init() {
        FormattingLocale.pinEnglish()
        AppRelaunch.awaitPredecessor()
        let bootstrap = AppBootstrapState()
        _bootstrap = State(wrappedValue: bootstrap)
        AppDelegate.sharedBootstrap = bootstrap
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { bootstrap.showSettings() }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(!bootstrap.isReady)
            }
            CommandGroup(replacing: .appTermination) {
                Button("Quit OmniWM") { bootstrap.quitFromShortcut() }
                    .keyboardShortcut("q", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Link("OmniWM Guide", destination: URL(string: "https://omniwm.app/guides/quick-start/")!)
            }
        }
    }
}
