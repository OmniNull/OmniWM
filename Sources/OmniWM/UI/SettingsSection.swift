// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, appTheming, styles, menuBar, network
    case workspaces, layouts, monitors, appRules, overview, windowSwitcher
    case hotkeys, mouseTrackpad, commandPalette, launcher, quakeTerminal, diagnostics, advanced

    var id: String {
        rawValue
    }

    var displayName: String {
        presentation.title
    }

    var icon: String {
        presentation.icon
    }

    var subtitle: String {
        presentation.subtitle
    }

    var sidebarSection: Self {
        switch self {
        case .appTheming: .appearance
        case .windowSwitcher: .overview
        case .launcher,
             .quakeTerminal: .commandPalette
        default: self
        }
    }

    var sidebarTitle: String {
        switch sidebarSection {
        case .overview: "Overview & Switcher"
        case .commandPalette: "Tools"
        default: sidebarSection.displayName
        }
    }

    var sidebarIcon: String {
        switch sidebarSection {
        case .overview: "rectangle.stack"
        case .commandPalette: "terminal"
        default: sidebarSection.icon
        }
    }

    var usesSidebarTabs: Bool {
        sidebarSection == .overview || sidebarSection == .commandPalette
    }

    private struct Presentation {
        let title: String
        let icon: String
        let subtitle: String

        init(_ title: String, _ icon: String, _ subtitle: String) {
            self.title = title
            self.icon = icon
            self.subtitle = subtitle
        }
    }

    private var presentation: Presentation {
        switch self {
        case .general:
            Presentation(
                "General",
                "gearshape",
                "Startup and updates."
            )
        case .appearance:
            Presentation(
                "Appearance",
                "paintpalette",
                "Choose how OmniWM looks and moves."
            )
        case .appTheming:
            Presentation(
                "App Theming",
                "paintbrush.pointed",
                "Apps update the moment OmniWM’s palette or macOS light and dark changes."
            )
        case .styles:
            Presentation(
                "Styles & Widgets",
                "square.grid.2x2",
                "Choose a style, then arrange its bar, island and drawers, and adjust its look."
            )
        case .menuBar:
            Presentation(
                "Menu Bar",
                "menubar.arrow.up.rectangle",
                "Manage OmniWM’s status item and hidden menu-bar apps."
            )
        case .network:
            Presentation(
                "Network & Permissions",
                "network.badge.shield.half.filled",
                "Review what OmniShell widgets, native programs, and built-in services can reach."
            )
        case .workspaces:
            Presentation(
                "Workspaces",
                "rectangle.3.group",
                "Organize workspaces and choose their layouts and home displays."
            )
        case .layouts:
            Presentation(
                "Layouts",
                "rectangle.split.3x1",
                "Tune window spacing, scrolling columns, and split layouts."
            )
        case .monitors:
            Presentation(
                "Displays",
                "display.2",
                "Set display arrangement, routing, and cross-display behavior."
            )
        case .appRules:
            Presentation(
                "App Rules",
                "app.badge.checkmark",
                "Choose how particular apps and windows are managed."
            )
        case .overview:
            Presentation(
                "Overview",
                "rectangle.grid.2x2",
                "Customize the workspace overview and its controls."
            )
        case .windowSwitcher:
            Presentation(
                "Window Switcher",
                "rectangle.stack",
                "Hold a shortcut to cycle through window previews."
            )
        case .hotkeys:
            Presentation(
                "Keyboard Shortcuts",
                "keyboard",
                "Find commands and assign keyboard or mouse shortcuts."
            )
        case .mouseTrackpad:
            Presentation(
                "Mouse & Trackpad",
                "computermouse",
                "Configure gestures, window manipulation, and pointer focus."
            )
        case .commandPalette:
            Presentation(
                "Command Palette",
                "magnifyingglass",
                "Choose how the palette searches windows, apps, commands, and files."
            )
        case .launcher:
            Presentation(
                "Launcher", "square.grid.2x2",
                "Launch apps, CLI tools, saved commands, and scripts."
            )
        case .quakeTerminal:
            Presentation(
                "Quake Terminal",
                "terminal",
                "Configure your drop-down terminal’s placement and appearance."
            )
        case .diagnostics:
            Presentation(
                "Troubleshooting",
                "stethoscope",
                "Check app health and record a problem or performance capture."
            )
        case .advanced:
            Presentation(
                "Advanced",
                "slider.horizontal.3",
                "Configuration files, scripting, and command-line tools."
            )
        }
    }
}

enum SettingsSectionGroup: String, CaseIterable, Identifiable {
    case app, windows, input, desktop, utilities

    var id: String {
        rawValue
    }

    var displayName: String? {
        switch self {
        case .app: nil
        case .windows: "Windows"
        case .input: "Interaction"
        case .desktop: "Desktop"
        case .utilities: "Utilities"
        }
    }

    var sections: [SettingsSection] {
        switch self {
        case .app: [.general, .appearance]
        case .windows: [.workspaces, .layouts, .monitors, .appRules]
        case .input: [.hotkeys, .mouseTrackpad, .overview]
        case .desktop: [.styles, .menuBar]
        case .utilities: [.commandPalette, .network, .diagnostics, .advanced]
        }
    }
}
