// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum DesktopLatticeTheme {
    private static let directory = "Library/Application Support/app.leo1oel.lattice"
    static let settingsPath = "~/" + directory + "/settings.json"
    static let themesPath = "~/" + directory + "/themes/"

    enum Failure: LocalizedError {
        case unsupportedVersion

        var errorDescription: String? {
            String(localized: "Automatic theme updates require native Lattice 0.33.0 or later.")
        }
    }

    static func supportsLiveReload(in bundle: URL) -> Bool {
        guard let app = Bundle(url: bundle),
              let executable = app.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
              let version = app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return false }
        return supportsLiveReload(executable: executable, version: version)
    }

    static func supportsLiveReload(executable: String, version: String) -> Bool {
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        guard executable == "lattice-gpui", components.count == 3,
              components.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return false }
        return version.compare("0.33.0", options: .numeric) != .orderedAscending
    }

    static func plan(palette: AppThemePalette, engine: AppThemeEngine) throws -> (AppThemeTarget, AppThemeEngine) {
        let root = AppThemeOutputPolicy.resolve(engine.policy.home).appendingPathComponent(directory, isDirectory: true)
        var scopedEngine = engine
        scopedEngine.policy = engine.policy.restricted(to: root)
        var theme: [String: Any] = [
            "schema": 1, "name": "OmniWM Desktop", "version": "1.0.0", "author": "OmniWM",
            "variants": [variant("light", scheme: palette.light), variant("dark", scheme: palette.dark)]
        ]
        // Lattice rereads a theme only when the selected ID changes. A palette-derived ID
        // remains correct even if Lattice's watcher skips intermediate selections.
        let digest = AppThemeFileWriter.digest(try JSONSerialization.data(withJSONObject: theme, options: .sortedKeys))
        let id = "dev.omniwm.desktop.p" + digest
        theme["id"] = id
        let themeText = String(decoding: try JSONSerialization.data(
            withJSONObject: theme, options: [.prettyPrinted, .sortedKeys]
        ), as: UTF8.self) + "\n"
        let selection = "{\"appearance\":{\"theme\":\"\(id)\"}}"
        let themePath = root.appendingPathComponent("themes/\(id).json").path
        let target = AppThemeTarget(id: "desktop-lattice", name: "Lattice", outputs: [
            AppThemeOutput(path: themePath, template: .text(themeText)),
            AppThemeOutput(
                path: root.appendingPathComponent("settings.json").path, template: .text(selection),
                jsonSettings: .versionedJSON(maxVersion: 1), referencedOutputs: [themePath]
            )
        ], reload: nil)
        return (target, scopedEngine)
    }

    private static let colors: [String: ShellRole] = [
        "window": .background, "chrome": .surface, "panel": .surface, "raised": .elevatedSurface,
        "input": .elevatedSurface, "editor": .background, "pdf-ground": .surface,
        "text": .foreground, "text-secondary": .secondaryForeground, "line": .border, "line-strong": .border,
        "accent": .accent, "focus": .focus, "selection": .accent, "danger": .error,
        "success": .success, "warning": .warning, "info": .secondaryAccent, "annotation": .tertiaryAccent
    ]

    private static let syntax = [
        "attribute": "base0A", "bracket": "base05", "citation": "base0C", "comment": "base03",
        "comment-doc": "base03", "constant": "base09", "function": "base0D", "keyword": "base0E",
        "number": "base09", "operator": "base0C", "property": "base08", "reference": "base0D",
        "string": "base0B", "type": "base0A", "variable": "base05", "variable-special": "base0F"
    ]

    private static func variant(_ appearance: String, scheme: AppThemePalette.Scheme) -> [String: Any] {
        let names = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"]
        let terminal = Dictionary(uniqueKeysWithValues: zip(
            names + names.map { "bright-" + $0 },
            scheme.ansi.map(\.hex)
        ))
        return [
            "id": appearance, "name": "OmniWM Desktop " + appearance.capitalized, "appearance": appearance,
            "colors": colors.compactMapValues { scheme.roles[$0]?.hex },
            "syntax": syntax.compactMapValues { scheme.base16[$0]?.hex },
            "terminal": terminal
        ]
    }
}
