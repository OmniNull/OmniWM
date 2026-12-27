// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfig {
    private static let themeKeys: Set = [
        "light",
        "dark",
        "workspaceBar",
        "wallpaperLight",
        "wallpaperDark",
        "wallpaperMotion",
        "wallpaperArtist",
        "wallpaperArtistLight",
        "wallpaperArtistDark",
        "borderGradient"
    ]

    static func isDesktopPalette(_ name: String) -> Bool {
        isName(name) && name != "native" && name != ShellWallpaperPalette.themeName
    }

    func previewPalette(named name: String) -> Self {
        var preview = self
        preview.themeName = name
        preview.theme = .native
        preview.themeWallpapers = DesktopThemeWallpapers()
        var problems: [String] = []
        var inputs = SourceFiles()
        _ = Self.loadTheme(into: &preview, inputs: &inputs, &problems)
        return preview
    }

    static func loadTheme(
        into config: inout ShellConfig, inputs: inout SourceFiles,
        _ problems: inout [String]
    ) -> [String: SettingsLuauValue]? {
        guard config.themeName != "native" else { return nil }
        let path = "themes/\(config.themeName).luau"
        let themeURL = isName(config.themeName) ? config.file(path) { inputs.exists($0) } ?? ShellDefaults
            .bundledFile(path) : nil
        if themeURL == nil, config.themeName == ShellWallpaperPalette.themeName {
            return nil
        }
        guard let themeURL else {
            report("shell.luau: no theme named \(config.themeName)", &problems)
            config.themeName = "native"
            config.desktopThemeName = nil
            return nil
        }
        let owner = themeURL.deletingLastPathComponent().deletingLastPathComponent()
        let root = owner.standardizedFileURL.path == config.directories.first?.standardizedFileURL.path ? nil : owner
        guard let theme = decode(themeURL, packageRoot: root, files: &inputs, &problems) else {
            config.themeName = "native"
            config.desktopThemeName = nil
            return nil
        }
        unknownKeys(in: theme, known: themeKeys, of: "Theme \(config.themeName)", &problems)
        config.theme = ShellTheme(values: theme, name: config.themeName, problems: &problems)
        if isDesktopPalette(config.themeName) {
            config.themeWallpapers = DesktopThemeWallpapers(
                theme: theme, source: themeURL, overrides: config.wallpaperOverrides[config.themeName],
                problems: &problems
            )
        }
        return theme
    }
}
