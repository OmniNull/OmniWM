// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

enum SettingsTopic: CaseIterable {
    case windows, border, movement, bar, workspaces, input, apps, tools, app

    enum Page: String, Identifiable {
        case windows = "Windows"
        case border = "Border"
        case movement = "Movement"
        case workspaces = "Workspaces"
        case displays = "Displays"
        case shortcuts = "Shortcuts"
        case mouse = "Mouse"
        case trackpad = "Trackpad"
        case rules = "App Rules"
        case colors = "App Colors"
        case overview = "Overview"
        case switcher = "Window Switcher"
        case palette = "Palette"
        case launcher = "Launcher"
        case terminal = "Quake Terminal"
        case styles = "Styles & Widgets"
        case menuBar = "Menu Bar"
        case general = "General"
        case permissions = "Permissions"
        case troubleshooting = "Troubleshooting"

        var title: String {
            rawValue
        }

        var section: SettingsSection {
            switch self {
            case .windows: .layouts
            case .border,
                 .movement: .appearance
            case .workspaces: .workspaces
            case .displays: .monitors
            case .shortcuts: .hotkeys
            case .mouse,
                 .trackpad: .mouseTrackpad
            case .rules: .appRules
            case .colors: .appTheming
            case .overview: .overview
            case .switcher: .windowSwitcher
            case .palette: .commandPalette
            case .launcher: .launcher
            case .terminal: .quakeTerminal
            case .styles: .styles
            case .menuBar: .menuBar
            case .general: .general
            case .permissions: .network
            case .troubleshooting: .diagnostics
            }
        }

        var tab: String? {
            switch self {
            case .border: "borders"
            case .movement: "app"
            case .mouse: "mouse"
            case .trackpad: "trackpad"
            default: nil
            }
        }

        var id: Self {
            self
        }

        var route: SettingsRoute {
            SettingsRoute(section: section, tab: tab)
        }

        func contains(_ route: SettingsRoute) -> Bool {
            route.section == section && (tab == nil || (route.tab ?? section.defaultTab) == tab)
        }
    }

    var title: String {
        switch self {
        case .windows: "Windows"
        case .border: "Border"
        case .movement: "Movement"
        case .bar: "Bar"
        case .workspaces: "Workspaces and Displays"
        case .input: "Keys and Mouse"
        case .apps: "Apps"
        case .tools: "Tools"
        case .app: "OmniWM"
        }
    }

    var pages: [Page] {
        switch self {
        case .windows: [.windows]
        case .border: [.border]
        case .movement: [.movement]
        case .bar: [.styles, .menuBar]
        case .workspaces: [.workspaces, .displays]
        case .input: [.shortcuts, .mouse, .trackpad]
        case .apps: [.rules, .colors]
        case .tools: [.overview, .switcher, .palette, .launcher, .terminal]
        case .app: [.general, .permissions, .troubleshooting]
        }
    }

    static func containing(_ route: SettingsRoute) -> SettingsTopic {
        allCases.first { topic in topic.pages.contains { $0.contains(route) } } ?? .app
    }
}

extension SettingsRoute {
    var pageTitle: String {
        let topic = SettingsTopic.containing(self)
        return topic.pages.first { $0.contains(self) }?.title ?? topic.title
    }
}

extension SettingsSection {
    var defaultTab: String? {
        switch self {
        case .appearance: "app"
        case .mouseTrackpad: "trackpad"
        default: nil
        }
    }
}
