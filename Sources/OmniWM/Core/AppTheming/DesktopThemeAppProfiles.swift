// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import TOML

struct DesktopThemeSelection: Equatable, Sendable {
    let name: String
    let palette: AppThemePalette
    var dark: Bool
}

enum DesktopThemeApp: String, CaseIterable, Identifiable, Sendable {
    case chatGPT, appleTerminal, iTerm2, vsCode, cursor, antigravity, zed, obsidian, lattice, xcode, chrome

    var id: Self {
        self
    }

    var name: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .appleTerminal: "Apple Terminal"
        case .iTerm2: "iTerm2"
        case .vsCode: "VS Code"
        case .cursor: "Cursor"
        case .antigravity: "Antigravity IDE"
        case .zed: "Zed"
        case .obsidian: "Obsidian"
        case .lattice: "Lattice"
        case .xcode: "Xcode"
        case .chrome: "Google Chrome"
        }
    }

    var setting: WritableKeyPath<SettingsExport.AppTheming, AppThemingApp> {
        switch self {
        case .chatGPT: \.chatGPT
        case .appleTerminal: \.appleTerminal
        case .iTerm2: \.iTerm2
        case .vsCode: \.vsCode
        case .cursor: \.cursor
        case .antigravity: \.antigravity
        case .zed: \.zed
        case .obsidian: \.obsidian
        case .lattice: \.lattice
        case .xcode: \.xcode
        case .chrome: \.chrome
        }
    }

    var bundleID: String {
        switch self {
        case .chatGPT: "com.openai.codex"
        case .appleTerminal: "com.apple.Terminal"
        case .iTerm2: "com.googlecode.iterm2"
        case .vsCode: "com.microsoft.VSCode"
        case .cursor: "com.todesktop.230313mzl4w4u92"
        case .antigravity: "com.google.antigravity-ide"
        case .zed: "dev.zed.Zed"
        case .obsidian: "md.obsidian"
        // Native Lattice kept the classic app’s bundle ID, but uses a different data directory.
        case .lattice: "app.leo1oel.researchwriter"
        case .xcode: "com.apple.dt.Xcode"
        case .chrome: "com.google.Chrome"
        }
    }

    var editorSettingsPath: String? {
        let folder: String
        switch self {
        case .vsCode: folder = "Code"
        case .cursor: folder = "Cursor"
        case .antigravity: folder = "Antigravity IDE"
        default: return nil
        }
        return "~/Library/Application Support/\(folder)/User/settings.json"
    }

    var usesThemeFile: Bool {
        self != .chatGPT && self != .appleTerminal
    }
}

enum DesktopTerminalProfile {
    static let name = "OmniWM Desktop"
    static let iTermPath = "~/Library/Application Support/iTerm2/DynamicProfiles/OmniWM.json"

    static func iTermTarget(scheme: AppThemePalette.Scheme) throws -> AppThemeTarget {
        func components(_ color: AppThemeColor) -> [String: Any] {
            [
                "Color Space": "sRGB", "Red Component": Double(color.red) / 255,
                "Green Component": Double(color.green) / 255, "Blue Component": Double(color.blue) / 255
            ]
        }
        var profile: [String: Any] = [
            "Name": name,
            "Guid": "B249599D-65D9-41B3-B5DA-440381CD0CC7",
            "Use Separate Colors for Light and Dark Mode": false
        ]
        let roles: [String: ShellRole] = [
            "Background Color": .background,
            "Foreground Color": .foreground,
            "Cursor Color": .accent,
            "Cursor Text Color": .accentForeground,
            "Selection Color": .accentContainer,
            "Selected Text Color": .accentContainerForeground,
            "Bold Color": .foreground
        ]
        for (key, role) in roles { profile[key] = scheme.roles[role].map(components) }
        for (index, color) in scheme.ansi.enumerated() { profile["Ansi \(index) Color"] = components(color) }
        let json = try JSONSerialization.data(
            withJSONObject: ["Profiles": [profile]],
            options: [.prettyPrinted, .sortedKeys]
        )
        return AppThemeTarget(id: "desktop-iterm2", name: "iTerm2", outputs: [
            AppThemeOutput(path: iTermPath, template: .text(String(decoding: json, as: UTF8.self)))
        ], reload: nil)
    }

    static func appleColors(_ scheme: AppThemePalette.Scheme) -> [Int] {
        [ShellRole.background, .foreground, .foreground, .accent].flatMap { role in
            let color = scheme.roles[role] ?? .black
            return [color.red, color.green, color.blue].map { Int($0) * 257 }
        }
    }

    // Only fixed AppleScript source and 16-bit channel values reach Terminal.
    static func appleScript(colors: [Int], previous: [Int]?) -> String {
        func colorList(_ values: [Int]) -> String {
            stride(from: 0, to: values.count, by: 3).map { start in
                "{" + values[start ..< min(start + 3, values.count)].map(String.init).joined(separator: ",") + "}"
            }.joined(separator: ",")
        }
        let expected = previous.map { "{" + colorList($0) + "}" } ?? "{}"
        return """
        if application id "com.apple.Terminal" is not running then return "closed"
        tell application id "com.apple.Terminal"
            if not (exists settings set "\(name)") then return "missing"
            set owned to settings set "\(name)"
            set wanted to {\(colorList(colors))}
            set expected to \(expected)
            set currentColors to {background color of owned, normal text color of owned, bold text color of owned, cursor color of owned}
            if expected is not {} and currentColors is not expected and currentColors is not wanted then return "changed"
            set background color of owned to item 1 of wanted
            set normal text color of owned to item 2 of wanted
            set bold text color of owned to item 3 of wanted
            set cursor color of owned to item 4 of wanted
            repeat with terminalWindow in windows
                repeat with terminalTab in tabs of terminalWindow
                    if name of current settings of terminalTab is "\(name)" then set current settings of terminalTab to owned
                end repeat
            end repeat
            return "applied"
        end tell
        """
    }
}

enum ChatGPTDesktopTheme {
    static let sharePrefix = "codex-theme-v1:"

    struct NativePreset {
        let id: String
        let label: String
        let colors: ChromeColors
    }

    struct ChromeColors: Equatable {
        let accent: String
        let accentSource: String
        let surface: String
        let ink: String
        let diffAdded: String
        let diffRemoved: String
        let skill: String

        // Keep the same ordering as the managed digests recorded by earlier versions.
        var digestValues: [String] {
            [accent, accentSource, surface, ink, diffAdded, diffRemoved, skill]
        }

        static func palette(_ scheme: AppThemePalette.Scheme, dark: Bool) -> Self {
            func color(_ role: ShellRole, _ fallback: AppThemeColor = .white) -> String {
                (scheme.roles[role] ?? fallback).hex
            }
            return Self(
                accent: color(.accent),
                accentSource: "custom",
                surface: color(.background, dark ? .black : .white),
                ink: color(.foreground, dark ? .white : .black),
                diffAdded: color(.green),
                diffRemoved: color(.red),
                skill: color(.accent)
            )
        }
    }

    static func preset(_ name: String, dark: Bool) -> NativePreset? {
        let themeName = name.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .replacingOccurrences(of: " ", with: "-").lowercased()
        let id = themeName == "gavino" && dark ? "nord" : themeName
        // ChatGPT's built-in Codex themes (26.1120) supply these chrome colors
        // and inherit the variant's skill color. The code theme ID alone also permits custom chrome.
        func native(
            _ label: String, _ accent: String, _ surface: String, _ ink: String, diff: (added: String, removed: String)
        ) -> NativePreset {
            NativePreset(id: id, label: label, colors: ChromeColors(
                accent: accent, accentSource: "custom", surface: surface, ink: ink,
                diffAdded: diff.added, diffRemoved: diff.removed, skill: dark ? "#ad7bf9" : "#924ff7"
            ))
        }
        return dark ? darkPreset(id, make: native) : lightPreset(id, make: native)
    }

    private typealias PresetBuilder = (
        _ label: String, _ accent: String, _ surface: String, _ ink: String,
        _ diff: (added: String, removed: String)
    ) -> NativePreset

    private static func lightPreset(_ id: String, make: PresetBuilder) -> NativePreset? {
        switch id {
        case "catppuccin": return make("Catppuccin", "#8839ef", "#eff1f5", "#4c4f69", ("#40a02b", "#d20f39"))
        case "everforest": return make("Everforest", "#93b259", "#fdf6e3", "#5c6a72", ("#8da101", "#f85552"))
        case "gruvbox": return make("Gruvbox", "#458588", "#fbf1c7", "#3c3836", ("#3c3836", "#cc241d"))
        case "rose-pine": return make("Rose Pine", "#d7827e", "#faf4ed", "#575279", ("#56949f", "#797593"))
        default: return nil
        }
    }

    private static func darkPreset(_ id: String, make: PresetBuilder) -> NativePreset? {
        switch id {
        case "catppuccin": return make("Catppuccin", "#cba6f7", "#1e1e2e", "#cdd6f4", ("#a6e3a1", "#f38ba8"))
        case "everforest": return make("Everforest", "#a7c080", "#2d353b", "#d3c6aa", ("#a7c080", "#e67e80"))
        case "gruvbox": return make("Gruvbox", "#458588", "#282828", "#ebdbb2", ("#ebdbb2", "#cc241d"))
        case "rose-pine": return make("Rose Pine", "#ea9a97", "#232136", "#e0def4", ("#9ccfd8", "#908caa"))
        case "nord": return make("Nord", "#88c0d0", "#2e3440", "#d8dee9", ("#a3be8c", "#bf616a"))
        case "dracula": return make("Dracula", "#ff79c6", "#282a36", "#f8f8f2", ("#50fa7b", "#ff5555"))
        case "tokyo-night": return make("Tokyo Night", "#3d59a1", "#1a1b26", "#a9b1d6", ("#449dab", "#914c54"))
        default: return nil
        }
    }

    struct StoredDesktop: Decodable {
        var appearanceTheme: String?
        var appearanceLightChromeTheme: [String: TOMLNode]?
        var appearanceDarkChromeTheme: [String: TOMLNode]?
        var appearanceLightCodeThemeId: String?
        var appearanceDarkCodeThemeId: String?
    }

    struct Stored: Decodable {
        var desktop: StoredDesktop?
    }

    enum ReadFailure: LocalizedError {
        case appearance
        var errorDescription: String? {
            String(localized: "ChatGPT’s saved appearance could not be read. Its existing settings were preserved.")
        }
    }

    // Decode only appearance settings. ChatGPT’s configuration service owns writes.
    static func appearance(in home: URL) throws -> Stored? {
        let url = home.appendingPathComponent("config.toml")
        do {
            guard let bytes = try AppThemeFileWriter.read(url) else { return nil }
            return try TOMLDecoder().decode(Stored.self, from: bytes)
        } catch { throw ReadFailure.appearance }
    }

    struct Variant: Equatable {
        let codeID: String
        let colors: ChromeColors
        let usesPresetDefaults: Bool

        init(_ settings: Stored?, dark: Bool) {
            let desktop = settings?.desktop
            codeID = (dark ? desktop?.appearanceDarkCodeThemeId : desktop?.appearanceLightCodeThemeId) ?? ""
            let theme = dark ? desktop?.appearanceDarkChromeTheme : desktop?.appearanceLightChromeTheme
            usesPresetDefaults = theme == nil
            let semantic: [String: TOMLNode]
            if case let .table(values) = theme?["semanticColors"] { semantic = values } else { semantic = [:] }
            func value(_ node: TOMLNode?) -> String {
                if case let .string(text) = node { return text.lowercased() }
                return ""
            }
            colors = ChromeColors(
                accent: value(theme?["accent"]), accentSource: value(theme?["accentSource"]),
                surface: value(theme?["surface"]), ink: value(theme?["ink"]),
                diffAdded: value(semantic["diffAdded"]), diffRemoved: value(semantic["diffRemoved"]),
                skill: value(semantic["skill"])
            )
        }

        var digest: String {
            AppThemeFileWriter.digest(([codeID] + colors.digestValues).joined(separator: "|"))
        }

        func confirmsPreset(_ preset: NativePreset) -> Bool {
            codeID == preset.id && (usesPresetDefaults || colors == preset.colors)
        }

        func confirmsImport(_ scheme: AppThemePalette.Scheme, dark: Bool) -> Bool {
            colors == .palette(scheme, dark: dark)
        }
    }

    static func managedDigest(_ settings: Stored?) -> String {
        AppThemeFileWriter.digest(Variant(settings, dark: false).digest + Variant(settings, dark: true).digest)
    }

    static func importText(
        for selection: DesktopThemeSelection, dark: Bool, in home: URL, expectedManagedDigest: String
    ) throws -> String {
        guard let stored = try appearance(in: home) else { throw ReadFailure.appearance }
        let plan = try DesktopChatGPTConfig.plan(
            selection,
            stored: stored,
            expectedManagedDigest: expectedManagedDigest
        )
        guard plan.edits.isEmpty else { throw DesktopChatGPTConfig.Failure.conflict }
        return try share(
            scheme: selection.palette.scheme(dark: dark), dark: dark, stored: stored,
            preset: preset(selection.name, dark: dark)
        )
    }

    static func share(
        scheme: AppThemePalette.Scheme, dark: Bool, stored: Stored? = nil, preset: NativePreset? = nil
    ) throws -> String {
        let desktop = stored?.desktop
        let original = dark ? desktop?.appearanceDarkChromeTheme : desktop?.appearanceLightChromeTheme
        let codeTheme = dark ? desktop?.appearanceDarkCodeThemeId : desktop?.appearanceLightCodeThemeId
        var theme: [String: Any] = [:]
        if let original {
            theme = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any] ?? [:]
        }
        let colors = preset?.colors ?? .palette(scheme, dark: dark)
        theme["accent"] = colors.accent
        theme["accentSource"] = colors.accentSource
        theme["surface"] = colors.surface
        theme["ink"] = colors.ink
        theme["contrast"] = theme["contrast"] ?? (dark ? 60 : 45)
        theme["opaqueWindows"] = theme["opaqueWindows"] ?? false
        var fonts = theme["fonts"] as? [String: Any] ?? [:]
        fonts["code"] = fonts["code"] ?? NSNull()
        fonts["ui"] = fonts["ui"] ?? NSNull()
        theme["fonts"] = fonts
        var semantic = theme["semanticColors"] as? [String: Any] ?? [:]
        semantic["diffAdded"] = colors.diffAdded
        semantic["diffRemoved"] = colors.diffRemoved
        semantic["skill"] = colors.skill
        theme["semanticColors"] = semantic
        let payload: [String: Any] = [
            "variant": dark ? "dark" : "light",
            "codeThemeId": preset?.id ?? codeTheme ?? "codex",
            "theme": theme
        ]
        return sharePrefix + String(
            decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
            as: UTF8.self
        )
    }
}
