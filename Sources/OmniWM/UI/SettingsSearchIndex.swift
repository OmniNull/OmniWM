// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SettingsSearchEntry: Identifiable {
    let title: String
    let route: SettingsRoute
    let keywords: [String]
    let keys: [String]
    let control: SettingsControlKey?
    let id: String
    let context: String
    fileprivate let terms: String

    init(
        title: String, route: SettingsRoute, keywords: [String] = [], keys: [String] = [],
        control: SettingsControlKey? = nil
    ) {
        self.title = title
        self.route = route
        self.keywords = keywords
        self.keys = keys
        self.control = control
        id = "\(route.section.rawValue).\(route.tab ?? "").\(route.anchor ?? "").\(route.itemID ?? "").\(title)"
        let page = route.pageTitle
        let tab = route.section == .appearance ? nil : route.tab.map(SettingsSearchIndex.tabTitle)
        context = [page, tab == page ? nil : tab].compactMap(\.self)
            .filter { $0 != title }.joined(separator: " › ")
        terms = ([title] + keywords).joined(separator: " ")
    }

    func isOnly(for layout: LayoutType?) -> Bool {
        route.section == .layouts && layout != nil && route.tab == layout?.rawValue
    }
}

enum SettingsSearchIndex {}

extension SettingsSearchIndex {
    private static let settings: [SettingsSearchEntry] = places + app

    private static let places: [SettingsSearchEntry] = [
        setting("Workspace name", section: .workspaces, words: ["Display Name", "emoji", "rename"]),
        setting("Home display of a workspace", section: .workspaces, words: ["Home Monitor", "lives", "assign"]),
        setting("Layout of a workspace", section: .workspaces, words: ["columns", "splits", "niri", "dwindle"]),
        setting("Add or delete a workspace", section: .workspaces, words: ["Delete Workspace", "new"]),
        setting("Set up displays", section: .monitors, words: ["Run Monitor Setup", "guide"]),
        setting(
            "Which display is first", section: .monitors, anchor: "Monitor Roles",
            words: ["Monitor Roles", "main", "second", "third", "ranking"]
        ),
        setting("Manage this display", section: .monitors, words: ["unmanaged", "ignore", "leave alone"]),
        setting(
            "Columns sideways or up and down", section: .monitors,
            words: ["Monitor Orientation", "Orientation Override", "vertical", "horizontal", "rotate"]
        )
    ]

    private static let app: [SettingsSearchEntry] = [
        SettingsSearchEntry(
            title: "Window Corners",
            route: SettingsRoute(section: .appearance, tab: "app", anchor: "Window Corners"),
            keywords: ["System-wide Window Corners", "radius"]
        ),
        setting(
            "Icons of other apps", section: .menuBar, anchor: "Hidden Bar",
            words: ["Hidden Bar", "Apps to Hide", "Hidden Icons Bar", "Rehide Delay", "Full Disk Access", "bartender"]
        ),
        setting(
            "What’s in OmniWM’s menu", section: .menuBar, anchor: "Status Menu", words: [
                "Status Menu",
                "controls",
                "entries"
            ]
        ),
        setting("Start at login", section: .general, anchor: "Start at Login", words: ["Startup", "Login Items"]),
        setting("Look for updates now", section: .general, anchor: "Check for Updates...", words: ["version"]),
        setting(
            "Settings file", section: .general, anchor: "Configuration Files",
            words: ["Reveal Settings File", "config", "luau", "edit"]
        ),
        setting(
            "Edit a widget", section: .general, anchor: "Shell Development", words: ["Shell Folder", "source", "luau"]
        ),
        setting(
            "omniwmctl", section: .general, anchor: "Command-Line Tools", words: ["Command-Line Tools", "cli", "PATH"]
        ),
        setting(
            "What widgets can reach", section: .network, anchor: NetworkPermissionsPage.widgetsAnchor,
            words: ["Widget Network Access", "servers", "hosts"]
        ),
        setting(
            "Programs that come with widgets", section: .network, anchor: NetworkPermissionsPage.programsAnchor,
            words: ["Programs", "providers"]
        ),
        setting("Opening links", section: .network, anchor: "Opening Links"),
        setting("Saved files", section: .diagnostics, anchor: "Saved Diagnostics", words: ["logs", "crash", "reports"]),
        setting(
            "Record a problem",
            section: .diagnostics,
            anchor: "Record a Problem",
            words: ["Start Recording", "bug"]
        ),
        setting(
            "Measure performance", section: .diagnostics, anchor: "Measure Performance",
            words: ["Start Performance Capture", "energy"]
        ),
        setting(
            "Test the macOS functions", section: .diagnostics, anchor: "Private-API Capability",
            words: ["Private-API Probe"]
        ),
        setting(
            "macOS gestures", section: .mouseTrackpad, tab: "trackpad", anchor: "macOS Gestures",
            words: ["Open Trackpad Settings"]
        ),
        setting(
            "What the palette finds",
            section: .commandPalette,
            anchor: "Searched Modes",
            words: ["Searched Modes"]
        ),
        setting(
            "What the palette learns", section: .commandPalette, anchor: "Clear Pick History",
            words: ["Clear Pick History", "Top Hits"]
        ),
        setting("Terminal back to its place", section: .quakeTerminal, anchor: "Reset to Default Position"),
        setting(
            "Your own launcher entries", section: .launcher, anchor: "Saved Entries",
            words: ["Saved Entries", "command", "script", "app"]
        ),
        setting(
            "Where the launcher looks", section: .launcher, anchor: "launcher-discovery",
            words: ["App Folders", "Extra CLI Folders", "Discovery", "PATH"]
        ),
        setting(
            "Another shell program", section: .launcher, anchor: "launcher-execution",
            words: ["Custom Shell Executable"]
        ),
        setting("Colors for Ghostty", section: .appTheming, anchor: "Ghostty Theme", words: ["Ghostty Theme"]),
        setting("Colors for kitty", section: .appTheming, anchor: "kitty Theme", words: ["kitty Theme"]),
        setting("Colors for Neovim", section: .appTheming, anchor: "Neovim Theme", words: ["Neovim Theme"]),
        setting(
            "Your own color templates", section: .appTheming, anchor: "Add Custom Template…",
            words: ["Add Custom Template", "Template Placeholders"]
        ),
        setting(
            "Allow the keyboard", section: .hotkeys, anchor: "Request Permission",
            words: ["Request Permission", "Input Monitoring"]
        ),
        setting(
            "Shortcuts back to the defaults",
            section: .hotkeys,
            anchor: "Reset to Defaults",
            words: ["Reset Hotkeys"]
        )
    ]
}

extension SettingsSearchIndex {
    @MainActor
    static func commands(_ bindings: [HotkeyBinding]) -> [SettingsSearchEntry] {
        bindings.map { binding in
            let keys = binding.binding.isUnassigned ? [] : SettingsKeycaps.symbols(for: binding.binding)
            return SettingsSearchEntry(
                title: binding.command.displayName, route: SettingsRoute(section: .hotkeys, itemID: binding.id),
                keywords: ["shortcut", binding.category.localizedDisplayName, keys.joined()], keys: keys
            )
        }
    }

    static func results(
        for query: String, commands: [SettingsSearchEntry] = [], unusedLayout: LayoutType? = nil
    ) -> [SettingsSearchEntry] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let phrase = words.joined(separator: " ")
        var buckets = Array(repeating: [SettingsSearchEntry](), count: 10)
        for source in [entries, commands] {
            for entry in source {
                guard let rank = rank(entry, words: words, phrase: phrase) else { continue }
                buckets[rank * 2 + (entry.isOnly(for: unusedLayout) ? 1 : 0)].append(entry)
            }
        }
        return buckets.flatMap { $0 }
    }

    private static func rank(_ entry: borrowing SettingsSearchEntry, words: [String], phrase: String) -> Int? {
        var needsContext = false
        for word in words where !entry.terms.localizedStandardContains(word) {
            guard entry.context.localizedStandardContains(word) else { return nil }
            needsContext = true
        }
        if needsContext { return 4 }
        if entry.title.localizedCaseInsensitiveCompare(phrase) == .orderedSame { return 0 }
        if entry.keywords.contains(where: { $0.localizedCaseInsensitiveCompare(phrase) == .orderedSame }) { return 1 }
        return entry.title.localizedStandardContains(phrase) ? 2 : 3
    }

    static let entries: [SettingsSearchEntry] = SettingsTopic.allCases.flatMap(\.pages).map { page in
        SettingsSearchEntry(
            title: page.title,
            route: page.route,
            keywords: [page.section.displayName] + aliases(for: page)
        )
    } + controls + settings + styleSettings

    private static let controls: [SettingsSearchEntry] = SettingsControlKey.allCases.map { key in
        let info = key.info
        let layouts = key.isForWindows ? key.tab.map { [$0] } ?? ["niri", "dwindle"] : []
        return SettingsSearchEntry(
            title: key.searchTitle, route: key.route(),
            keywords: info.anchors.filter { !SettingsControlKey.edges.contains($0) } + info.words
                + [info.title, info.short].compactMap(\.self) + layouts,
            control: key
        )
    } + SettingsControlKey.edges.map { edge in
        setting(edge + " margin", section: .layouts, anchor: edge, words: [edge, "edge", "spacing", "outer gap"])
    } + ["Undo", "Redo"].map { name in
        setting(name, section: .layouts, tab: "niri", anchor: name, words: ["niri", "history"])
    }

    private static func setting(
        _ title: String,
        section: SettingsSection,
        tab: String? = nil,
        anchor: String? = nil,
        itemID: String? = nil,
        words: [String] = []
    ) -> SettingsSearchEntry {
        SettingsSearchEntry(
            title: title, route: SettingsRoute(section: section, tab: tab, anchor: anchor, itemID: itemID),
            keywords: words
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

    static func tabTitle(_ tab: String) -> String {
        switch tab {
        case "app": "App & Motion"
        case "niri": "Columns"
        case "dwindle": "Splits"
        case "lanes": "Bar Widgets"
        case "island": "Dynamic Island"
        case "drawers": "Drawers"
        case "placement": "Placement"
        case "appearance": "Appearance"
        case "behavior": "Behavior"
        case "apps": "Apps"
        default: tab.capitalized
        }
    }

    private static func aliases(for page: SettingsTopic.Page) -> [String] {
        switch page.section {
        case .general: ["startup", "login", "updates", "config", "luau", "ipc", "cli", "advanced"]
        case .appearance where page.tab == "borders": ["borders", "glow", "dim", "dark", "light"]
        case .appearance: ["animations", "motion", "feel", "corners", "tab rails"]
        case .styles: [
                "shell", "profile", "preset", "palette", "theme", "wallpaper", "custom bar", "workspace bar",
                "widgets", "widget", "clock", "calendar", "weather", "media", "volume", "drawer", "dynamic island",
                "focus ribbon", "components"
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
        default: [page.section.rawValue]
        }
    }
}
