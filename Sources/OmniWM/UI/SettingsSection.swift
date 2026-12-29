// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, appTheming, styles, menuBar, network
    case workspaces, layouts, monitors, appRules, overview, windowSwitcher
    case hotkeys, mouseTrackpad, commandPalette, launcher, quakeTerminal, diagnostics

    var id: String {
        rawValue
    }

    var displayName: String {
        presentation.title
    }

    var icon: String {
        presentation.icon
    }

    private struct Presentation {
        let title: String
        let icon: String

        init(_ title: String, _ icon: String) {
            self.title = title
            self.icon = icon
        }
    }

    private var presentation: Presentation {
        switch self {
        case .general: Presentation("General", "gearshape")
        case .appearance: Presentation("Appearance", "paintpalette")
        case .appTheming: Presentation("App Theming", "paintbrush.pointed")
        case .styles: Presentation("Styles & Widgets", "square.grid.2x2")
        case .menuBar: Presentation("Menu Bar", "menubar.arrow.up.rectangle")
        case .network: Presentation("Network & Permissions", "network.badge.shield.half.filled")
        case .workspaces: Presentation("Workspaces", "rectangle.3.group")
        case .layouts: Presentation("Layouts", "rectangle.split.3x1")
        case .monitors: Presentation("Displays", "display.2")
        case .appRules: Presentation("App Rules", "app.badge.checkmark")
        case .overview: Presentation("Overview", "rectangle.grid.2x2")
        case .windowSwitcher: Presentation("Window Switcher", "rectangle.stack")
        case .hotkeys: Presentation("Keyboard Shortcuts", "keyboard")
        case .mouseTrackpad: Presentation("Mouse & Trackpad", "computermouse")
        case .commandPalette: Presentation("Command Palette", "magnifyingglass")
        case .launcher: Presentation("Launcher", "square.grid.2x2")
        case .quakeTerminal: Presentation("Quake Terminal", "terminal")
        case .diagnostics: Presentation("Troubleshooting", "stethoscope")
        }
    }
}
