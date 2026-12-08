// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SettingsSearchEntry: Identifiable {
    let title: String
    let route: SettingsRoute
    var keywords: [String] = []
    var id: String {
        "\(route.section.rawValue).\(route.tab ?? "").\(route.anchor ?? "").\(route.itemID ?? "").\(title)"
    }

    var context: String {
        let section = route.section
        var parts = [section.sidebarTitle]
        if section != section.sidebarSection || (section.usesSidebarTabs && title != section.sidebarTitle) {
            parts.append(section.displayName)
        }
        if let tab = route.tab {
            let tabName = section == .styles && Self.barTabs.contains(tab)
                ? "Bar" : SettingsSearchIndex.tabTitle(tab)
            parts.append(tabName)
        }
        return parts.joined(separator: " › ")
    }

    private static let barTabs: Set<String> = ["lanes", "placement", "appearance", "behavior", "apps"]
}

enum SettingsSearchIndex {}

extension SettingsSearchIndex {
    static func results(for query: String) -> [SettingsSearchEntry] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let text = words.joined(separator: " ")
        return entries.compactMap { entry -> (rank: Int, entry: SettingsSearchEntry)? in
            let searchable = ([entry.title, entry.context] + entry.keywords).joined(separator: " ")
            guard words.allSatisfy({ searchable.localizedStandardContains($0) }) else { return nil }
            let title = entry.title
            let rank = if title.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                0
            } else if title.localizedStandardContains(text) {
                1
            } else if words.allSatisfy({ title.localizedStandardContains($0) }) {
                2
            } else {
                3
            }
            return (rank, entry)
        }
        .sorted { $0.rank < $1.rank }
        .map(\.entry)
    }

    static let entries: [SettingsSearchEntry] = SettingsSection.allCases.map { section in
        SettingsSearchEntry(
            title: section.displayName,
            route: SettingsRoute(section: section),
            keywords: aliases(for: section)
        )
    } + [
        SettingsSearchEntry(title: SettingsSection.overview.sidebarTitle, route: SettingsRoute(section: .overview)),
        SettingsSearchEntry(
            title: SettingsSection.commandPalette.sidebarTitle,
            route: SettingsRoute(section: .commandPalette)
        )
    ] + settings + styleSettings + advancedSettings + networkSettings

    static func setting(
        _ title: String,
        section: SettingsSection,
        tab: String? = nil,
        anchor: String? = nil,
        itemID: String? = nil,
        field: SettingsFieldID? = nil,
        requiresAllDisplays: Bool = false,
        aliases: [String] = []
    ) -> SettingsSearchEntry {
        SettingsSearchEntry(
            title: title,
            route: SettingsRoute(
                section: section, tab: tab, anchor: anchor, itemID: itemID, requiresAllDisplays: requiresAllDisplays
            ),
            keywords: aliases + (field.map { [$0.rawValue] } ?? [])
        )
    }

    private static let styleSettings: [SettingsSearchEntry] = [
        setting("Custom Bar", section: .styles, tab: "lanes"),
        setting("Bar Widgets", section: .styles, tab: "lanes"),
        setting("Position", section: .styles, tab: "placement"),
        setting("Notch Mode", section: .styles, tab: "placement"),
        setting("Bar Thickness", section: .styles, tab: "appearance"),
        setting("Background Opacity", section: .styles, tab: "appearance"),
        setting("Notification Badges", section: .styles, tab: "behavior"),
        setting("Auto-Hide", section: .styles, tab: "behavior"),
        setting(
            "Hide in Native Fullscreen", section: .styles, tab: "behavior", anchor: "hideInNativeFullscreen",
            requiresAllDisplays: true,
            aliases: ["full screen", "workspace bar", "workspaceBar.hideInNativeFullscreen"]
        ),
        setting("Excluded Apps", section: .styles, tab: "apps"),
        setting("Icon Overrides", section: .styles, tab: "apps"),
        setting("Show Dynamic Island", section: .styles, tab: "island", anchor: "placement"),
        setting("Island Widgets", section: .styles, tab: "island"),
        setting("Component Regions", section: .styles, tab: "island"),
        setting("Island Appearance", section: .styles, tab: "island", anchor: "appearance"),
        setting("Island Interaction", section: .styles, tab: "island", anchor: "interaction"),
        setting("Island Motion", section: .styles, tab: "island", anchor: "interaction"),
        setting("Style Profile", section: .styles),
        setting("Color Palette", section: .styles),
        setting("Wallpaper Colors", section: .styles),
        setting("Clock", section: .styles, itemID: "clock"),
        setting("Weather", section: .styles, itemID: "weather"),
        setting("World Clock", section: .styles, itemID: "world-clock"),
        setting("Volume", section: .styles, itemID: "volume"),
        setting("Drawer", section: .styles, tab: "drawers")
    ]

    private static let advancedSettings: [SettingsSearchEntry] = [
        setting("Settings File", section: .advanced, anchor: "Configuration Files"),
        setting("Shell Folder", section: .advanced, anchor: "Shell Development"),
        setting("IPC", section: .advanced, anchor: "Automation"),
        setting("Command-Line Tools", section: .advanced, anchor: "Command-Line Tools")
    ]

    private static let networkSettings: [SettingsSearchEntry] = [
        setting("Widget Network Access", section: .network, anchor: NetworkPermissionsPage.widgetsAnchor),
        setting("Programs", section: .network, anchor: NetworkPermissionsPage.programsAnchor),
        setting("Built-in Services", section: .network, anchor: NetworkPermissionsPage.servicesAnchor),
        setting("Lyrics", section: .network, anchor: NetworkPermissionsPage.servicesAnchor)
    ]

    static func tabTitle(_ tab: String) -> String {
        switch tab {
        case "app": "App & Motion"
        case "borders": "Window Borders"
        case "spacing": "Spacing"
        case "niri": "Niri"
        case "dwindle": "Dwindle"
        case "arrangement": "Arrangement"
        case "mouse": "Mouse & Focus"
        case "trackpad": "Trackpad"
        case "lanes": "Bar Widgets"
        case "island": "Dynamic Island"
        case "drawers": "Drawers"
        case "placement": "Placement"
        case "appearance": "Appearance"
        case "behavior": "Behavior"
        case "apps": "Apps"
        case "status": "macOS Status Item"
        case "statusMenu": "Status Menu"
        case "hidden": "Hidden Bar"
        default: tab.capitalized
        }
    }

    private static func aliases(for section: SettingsSection) -> [String] {
        switch section {
        case .general: ["startup", "login", "updates"]
        case .appearance: ["theme", "dark", "light", "animations", "corners", "borders", "glow"]
        case .styles: [
                "shell",
                "profile",
                "preset",
                "palette",
                "theme",
                "wallpaper",
                "custom bar",
                "workspace bar",
                "widgets",
                "widget",
                "clock",
                "calendar",
                "weather",
                "media",
                "volume",
                "drawer",
                "dynamic island",
                "focus ribbon",
                "components"
            ]
        case .menuBar: ["status bar", "hidden bar", "menu bar", "icons", "status menu", "controls"]
        case .network: [
                "permissions",
                "network",
                "internet",
                "privacy",
                "hosts",
                "servers",
                "consent",
                "trust",
                "providers",
                "programs",
                "weather",
                "lyrics",
                "organization",
                "mdm"
            ]
        case .layouts: ["spacing", "gaps", "margins", "niri", "dwindle", "columns", "tiling"]
        case .monitors: ["monitors", "displays", "screens", "routing"]
        case .appRules: ["app rules", "float", "tile", "bundle", "match"]
        case .windowSwitcher: ["alt-tab", "command-tab", "option-tab", "app switcher", "previews"]
        case .commandPalette: ["palette", "unified search", "top hits", "spotlight", "alfred"]
        case .hotkeys: ["hotkeys", "keyboard", "shortcuts", "hyper", "commands", "pause", "prefix", "mode key"]
        case .advanced: ["config", "luau", "ipc", "cli", "terminal"]
        default: [section.rawValue]
        }
    }
}
