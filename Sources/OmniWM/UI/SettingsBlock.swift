// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum SettingsTint: Sendable {
    case blue, mint, orange, yellow, purple, pink, coral
}

enum SettingsBlock: Hashable, Sendable {
    case control(SettingsControlKey)
    case border
    case movement
    case focusFollowsMouse
    case startAtLogin
    case shortcut(String)
    case appRule(UUID)
}

extension SettingsBlock: RawRepresentable {
    private static let single: [String: Self] = [
        "border": .border, "movement": .movement, "focusFollowsMouse": .focusFollowsMouse, "startAtLogin": .startAtLogin
    ]

    init?(rawValue: String) {
        if let block = Self.single[rawValue] {
            self = block
            return
        }
        guard let separator = rawValue.firstIndex(of: ":") else { return nil }
        let id = String(rawValue[rawValue.index(after: separator)...])
        switch rawValue[..<separator] {
        case "control":
            guard let key = SettingsControlKey(rawValue: id) else { return nil }
            self = .control(key)
        case "shortcut":
            self = .shortcut(id)
        case "appRule":
            guard let id = UUID(uuidString: id) else { return nil }
            self = .appRule(id)
        default: return nil
        }
    }

    var rawValue: String {
        switch self {
        case let .control(key): "control:" + key.rawValue
        case .border: "border"
        case .movement: "movement"
        case .focusFollowsMouse: "focusFollowsMouse"
        case .startAtLogin: "startAtLogin"
        case let .shortcut(id): "shortcut:" + id
        case let .appRule(id): "appRule:" + id.uuidString
        }
    }
}

extension SettingsBlock {
    init(for key: SettingsControlKey) {
        self = switch key {
        case .borderOn,
             .borderWidth,
             .borderStyle,
             .borderColor,
             .borderGradient: .border
        case .animations,
             .feel: .movement
        case .mouseFocus: .focusFollowsMouse
        default: .control(key)
        }
    }

    static func first(layout: LayoutType) -> [SettingsPin] {
        let splits = layout == .dwindle
        return [
            SettingsPin(.control(splits ? .splitOneWindow : .oneWindow), size: .wide),
            SettingsPin(.control(.space), size: .small),
            SettingsPin(.focusFollowsMouse, size: .icon), SettingsPin(.startAtLogin, size: .icon),
            SettingsPin(.control(.dimOn), size: .icon), SettingsPin(.control(.glowOn), size: .icon),
            SettingsPin(.border, size: .wide), SettingsPin(.movement, size: .small),
            SettingsPin(.shortcut("focus.right")), SettingsPin(.shortcut("move.right")),
            SettingsPin(.control(.margins), size: .wide),
            SettingsPin(.control(splits ? .splitRatio : .visibleColumns), size: .small),
            SettingsPin(.control(splits ? .smartSplit : .peek)),
            SettingsPin(.control(splits ? .splitResizeStep : .resizeStep))
        ]
    }

    static func suggested(layout: LayoutType) -> [Self] {
        let own: [SettingsControlKey] = layout == .dwindle
            ? [.splitWidth, .stableRoot, .slideWorkspaces, .overviewZoom]
            : [.newColumn, .centering, .loop, .widthPresets, .slideWorkspaces, .overviewZoom]
        return first(layout: layout).map(\.block) + own.map(Self.control)
            + [.shortcut("toggleFocusedWindowFloating")]
    }

    @MainActor
    static func all(in settings: SettingsStore) -> [Self] {
        let layout = settings.workspaces.usualLayout
        let controls = SettingsControlKey.allCases.filter { ($0.layout ?? layout) == layout }
            + SettingsControlKey.allCases.filter { ($0.layout ?? layout) != layout }
        return controls.filter { Self(for: $0) == .control($0) }.map(Self.control)
            + [.border, .movement, .focusFollowsMouse]
            + settings.hotkeyBindings.map { .shortcut($0.id) } + settings.appRules.map { .appRule($0.id) }
            + [.startAtLogin]
    }

    @MainActor
    func exists(in settings: SettingsStore) -> Bool {
        switch self {
        case let .shortcut(id): settings.hotkeyBindings.contains { $0.id == id }
        case let .appRule(id): settings.appRules.contains { $0.id == id }
        default: true
        }
    }

    var topic: SettingsTopic {
        switch self {
        case let .control(key): key.topic
        case .border: .border
        case .movement: .movement
        case .focusFollowsMouse,
             .shortcut: .input
        case .appRule: .apps
        case .startAtLogin: .app
        }
    }

    var icon: String {
        switch self {
        case let .control(key): key.info.icon
        case .focusFollowsMouse: "cursorarrow.motionlines"
        case .startAtLogin: "power"
        default: topic.icon
        }
    }

    var tint: SettingsTint {
        switch self {
        case let .control(key): key.tint
        case .focusFollowsMouse: .purple
        default: topic.tint
        }
    }

    var sizes: [SettingsPin.Size] {
        switch self {
        case .control(.margins): [.mini, .wide, .large]
        case .control(.launcherShell),
             .control(.launcherTerminal),
             .control(.terminalColors): [.mini, .small, .wide]
        case .control(.weatherService),
             .control(.lyricsService): [.icon, .mini, .small, .wide]
        default: isSwitch ? [.icon, .mini, .small, .wide, .large] : [.mini, .small, .wide, .large]
        }
    }

    func allowed(_ size: SettingsPin.Size) -> SettingsPin.Size {
        sizes.contains(size) ? size : sizes[0]
    }

    var bestSize: SettingsPin.Size {
        switch self {
        case .control(.margins): .wide
        case .border,
             .movement,
             .control(.space),
             .control(.oneWindow),
             .control(.splitOneWindow),
             .control(.visibleColumns),
             .control(.newColumn),
             .control(.centering),
             .control(.floatingColor),
             .control(.inactiveBorderColor),
             .control(.glowColor),
             .control(.overviewBackdrop),
             .control(.overviewNormal),
             .control(.overviewHovered),
             .control(.overviewSelected): .small
        default: .mini
        }
    }

    private var isSwitch: Bool {
        switch self {
        case .border,
             .movement,
             .focusFollowsMouse,
             .startAtLogin: true
        case let .control(key): SettingsControlKey.switches.contains(key)
        case .shortcut,
             .appRule: false
        }
    }

    @MainActor
    func title(in settings: SettingsStore, apps: SettingsApps) -> String {
        switch self {
        case let .control(key): key.shortTitle
        case .border: "Focus border"
        case .movement: "Movement"
        case .focusFollowsMouse: "Focus follows the mouse"
        case .startAtLogin: "Starts at login"
        case let .shortcut(id): settings.hotkeyBindings.first { $0.id == id }?.command.displayName ?? "Shortcut"
        case let .appRule(id): settings.appRules.first { $0.id == id }.map(apps.name) ?? "App rule"
        }
    }

    @MainActor
    func words(in settings: SettingsStore) -> [String] {
        switch self {
        case let .control(key): [key.title] + key.info.anchors + key.info.words
        case .border: ["color", "gradient", "outline", "width"]
        case .movement: ["animation", "motion", "speed", "feel"]
        case .focusFollowsMouse: ["pointer", "hover"]
        case .startAtLogin: ["startup", "launch"]
        case .shortcut: ["shortcut", "key", "hotkey"]
        case let .appRule(id): ["app rule", settings.appRules.first { $0.id == id }?.displayLabel ?? ""]
        }
    }

    func route(on display: OutputId?) -> SettingsRoute {
        switch self {
        case let .control(key):
            key.route(on: display)
        case .focusFollowsMouse:
            SettingsRoute(section: .mouseTrackpad, tab: "mouse", anchor: "Focus Follows Mouse")
        case .startAtLogin:
            SettingsRoute(section: .general, anchor: "Startup")
        case let .shortcut(id):
            SettingsRoute(section: .hotkeys, itemID: id)
        case let .appRule(id):
            SettingsRoute(section: .appRules, itemID: id.uuidString)
        case .border,
             .movement:
            topic.pages[0].route
        }
    }
}

extension SettingsTopic {
    var icon: String {
        switch self {
        case .windows: "macwindow.on.rectangle"
        case .border: "rectangle"
        case .movement: "waveform.path"
        case .bar: "menubar.rectangle"
        case .workspaces: "square.on.square"
        case .input: "keyboard"
        case .apps: "app.dashed"
        case .tools: "wrench.and.screwdriver"
        case .app: "rectangle.3.group"
        }
    }

    var tint: SettingsTint {
        switch self {
        case .windows,
             .app: .blue
        case .workspaces: .mint
        case .border: .pink
        case .movement,
             .tools: .purple
        case .bar: .yellow
        case .input,
             .apps: .orange
        }
    }
}
