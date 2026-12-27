// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SavedDesktopAppearance: Equatable, Sendable {
    private let colors: [String: SettingsLuauValue]
    private let wallpapers: DesktopThemeWallpapers
    private let currentWallpaper: URL?

    @MainActor
    init(theme: ShellTheme, wallpapers: DesktopThemeWallpapers, currentWallpaper: URL?) {
        let palette = AppThemePalette(theme: theme)
        var table: [String: SettingsLuauValue] = [
            "light": .record(
                palette.light.roles
                    .reduce(into: [:]) { $0[String(describing: $1.key)] = Self.hex($1.value) }
            ),
            "dark": .record(
                palette.dark.roles
                    .reduce(into: [:]) { $0[String(describing: $1.key)] = Self.hex($1.value) }
            )
        ]
        if let gradient = theme.borderGradient {
            func stops(dark: Bool) -> SettingsLuauValue {
                let resolved = BorderConfig.resolvedGradient(gradient, isDark: dark)
                return .list([resolved.start, resolved.end].map {
                    Self.hex(AppThemeColor(ShellRGBA(red: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha)))
                })
            }
            table["borderGradient"] = .record(["light": stops(dark: false), "dark": stops(dark: true)])
        }
        colors = table
        self.wallpapers = wallpapers
        self.currentWallpaper = currentWallpaper
    }

    func save(named title: String, in shell: URL) throws -> String {
        let name = title.split(whereSeparator: \.isWhitespace).joined(separator: "-").lowercased()
        guard ShellComponentCatalog.validName(name), ShellConfig.isDesktopPalette(name) else {
            throw ShellStyleInstaller.Failure("Enter a valid name for this theme.")
        }
        guard ShellStyleInstaller.paletteFolder(name, in: shell) == nil else {
            throw ShellStyleInstaller.Failure("A theme with that name already exists. Choose another name.")
        }
        let file = ShellStyleInstaller.paletteFile(name, in: shell)
        let themes = file.deletingLastPathComponent()
        try SettingsFileAccess.ensureDirectoryExists(at: themes)
        let assets = themes.appendingPathComponent(".appearance-\(UUID().uuidString)", isDirectory: true)
        var copied: [URL: String] = [:]
        var committed = false
        defer {
            if !committed, !copied.isEmpty { try? FileManager.default.removeItem(at: assets) }
        }

        func copy(_ url: URL) throws -> String {
            let source = url.resolvingSymlinksInPath().standardizedFileURL
            if let path = copied[source] { return path }
            guard source.isFileURL, try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ShellStyleInstaller.Failure("This wallpaper is unavailable as a local file.")
            }
            if copied.isEmpty { try SettingsFileAccess.ensureDirectoryExists(at: assets) }
            let target = assets.appendingPathComponent("asset-\(copied.count)")
                .appendingPathExtension(source.pathExtension)
            do {
                try FileManager.default.copyItem(at: source, to: target)
            } catch {
                if copied.isEmpty { try? FileManager.default.removeItem(at: assets) }
                throw error
            }
            let path = "\(assets.lastPathComponent)/\(target.lastPathComponent)"
            copied[source] = path
            return path
        }

        let data = try document(copy: copy)
        do {
            try SettingsFileAccess.createAtomically(data, at: file)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            throw ShellStyleInstaller.Failure("A theme with that name already exists. Choose another name.")
        }
        committed = true
        return name
    }

    private func document(copy: (URL) throws -> String) throws -> Data {
        var table = colors
        var motions: [String: SettingsLuauValue] = [:]
        for (dark, key) in [(false, "Light"), (true, "Dark")] {
            guard let url = wallpapers.url(isDark: dark) ?? currentWallpaper else { continue }
            table["wallpaper" + key] = .string(try copy(url))
            if let artist = wallpapers.artist(isDark: dark) {
                table["wallpaperArtist" + key] = .string(artist)
            }
            if let motion = wallpapers.motion(isDark: dark) {
                let region = motion.region
                motions[key.lowercased()] = .record([
                    "video": .string(try copy(motion.url)),
                    "region": .list([region.minX, region.minY, region.width, region.height].map { .number(Double($0)) })
                ])
            }
        }
        if !motions.isEmpty { table["wallpaperMotion"] = .record(motions) }

        return Data("return \(SettingsLuauValue.record(table).literal())\n".utf8)
    }

    private static func hex(_ color: AppThemeColor) -> SettingsLuauValue {
        let alpha = UInt8((color.alpha * 255).rounded())
        return .string(alpha == 255 ? color.hex : color.hex + String(format: "%02x", alpha))
    }
}
