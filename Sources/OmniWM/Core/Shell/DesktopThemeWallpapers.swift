// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct DesktopThemeWallpapers: Equatable, Sendable {
    struct Motion: Equatable, Sendable {
        let url: URL
        // Normalized image coordinates, measured from the top left.
        let region: CGRect

        func frame(in image: CGRect) -> CGRect {
            CGRect(
                x: image.minX + region.minX * image.width,
                y: image.maxY - region.maxY * image.height,
                width: region.width * image.width,
                height: region.height * image.height
            )
        }
    }

    var light: URL?
    var dark: URL?
    private var lightArtist: String?
    private var darkArtist: String?
    private var lightMotion: Motion?
    private var darkMotion: Motion?

    init(light: URL? = nil, dark: URL? = nil) {
        self.light = light
        self.dark = dark
    }

    init(theme: [String: SettingsLuauValue], source: URL, overrides: Self?, problems: inout [String]) {
        func artist(_ key: String) -> String? {
            guard let node = theme[key] else { return nil }
            if case let .string(raw) = node {
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { return name }
            }
            ShellConfig.report("\(source.lastPathComponent): \(key) must be a nonempty artist name", &problems)
            return nil
        }

        let sharedArtist = artist("wallpaperArtist")
        let dayArtist = artist("wallpaperArtistLight") ?? sharedArtist
        let nightArtist = artist("wallpaperArtistDark") ?? sharedArtist
        light = overrides?.light ?? Self.localFile(
            theme["wallpaperLight"],
            key: "wallpaperLight",
            source: source,
            problems: &problems
        )
        dark = overrides?.dark ?? Self.localFile(
            theme["wallpaperDark"],
            key: "wallpaperDark",
            source: source,
            problems: &problems
        )
        lightArtist = light != nil && overrides?.light == nil ? dayArtist : nil
        darkArtist = dark != nil && overrides?.dark == nil ? nightArtist : nil

        applyMotion(theme["wallpaperMotion"], source: source, overrides: overrides, problems: &problems)
    }

    private static func localFile(
        _ node: SettingsLuauValue?, key: String, source: URL, problems: inout [String]
    ) -> URL? {
        let directory = source.deletingLastPathComponent().resolvingSymlinksInPath()
        guard let node else { return nil }
        if case let .string(path) = node, !path.isEmpty, !(path as NSString).isAbsolutePath {
            let url = directory.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            if url.path.hasPrefix(directory.standardizedFileURL.path + "/") {
                return url
            }
        }
        ShellConfig.report(
            "\(source.lastPathComponent): \(key) must be a local path inside the themes folder",
            &problems
        )
        return nil
    }

    private mutating func applyMotion(
        _ motion: SettingsLuauValue?, source: URL, overrides: Self?, problems: inout [String]
    ) {
        if let node = motion {
            let context = "\(source.lastPathComponent): wallpaperMotion"
            if case let .record(entries) = node {
                ShellConfig.unknownKeys(in: entries, known: ["light", "dark"], of: context, &problems)
                func motion(_ appearance: String) -> Motion? {
                    guard let node = entries[appearance] else { return nil }
                    if case let .record(entry) = node,
                       let url = Self.localFile(
                           entry["video"], key: "wallpaperMotion.\(appearance).video", source: source,
                           problems: &problems
                       ),
                       case let .list(values)? = entry["region"], values.count == 4,
                       let x = ShellConfig.number(values[0]), let y = ShellConfig.number(values[1]),
                       let width = ShellConfig.number(values[2]), let height = ShellConfig.number(values[3]),
                       x >= 0, y >= 0, width > 0, height > 0, x + width <= 1, y + height <= 1
                    {
                        ShellConfig.unknownKeys(
                            in: entry,
                            known: ["video", "region"],
                            of: "\(context).\(appearance)",
                            &problems
                        )
                        return Motion(url: url, region: CGRect(x: x, y: y, width: width, height: height))
                    }
                    ShellConfig.report(
                        "\(context).\(appearance) needs a local video and a normalized image region",
                        &problems
                    )
                    return nil
                }
                if light != nil, overrides?.light == nil { lightMotion = motion("light") }
                if dark != nil, overrides?.dark == nil { darkMotion = motion("dark") }
            } else {
                ShellConfig.report("\(context) must be a table", &problems)
            }
        }
    }

    func url(isDark: Bool) -> URL? {
        isDark ? dark : light
    }

    func artist(isDark: Bool) -> String? {
        isDark ? darkArtist : lightArtist
    }

    func motion(isDark: Bool) -> Motion? {
        isDark ? darkMotion : lightMotion
    }

    static func overrides(_ node: SettingsLuauValue?, problems: inout [String]) -> [String: Self] {
        guard let node else { return [:] }
        guard case let .record(themes) = node else {
            ShellConfig.report("themeWallpapers must be a table", &problems)
            return [:]
        }
        var overrides: [String: Self] = [:]
        for (name, node) in themes {
            guard ShellConfig.isDesktopPalette(name), case let .record(entries) = node else {
                ShellConfig.report("themeWallpapers.\(name) must describe a named palette", &problems)
                continue
            }
            var pair = Self()
            for (key, node) in entries {
                guard ["light", "dark"].contains(key), case let .string(path) = node,
                      (path as NSString).isAbsolutePath
                else {
                    ShellConfig.report(
                        "themeWallpapers.\(name).\(key) must be a light or dark image's absolute path",
                        &problems
                    )
                    continue
                }
                let url = URL(fileURLWithPath: path)
                if key == "light" { pair.light = url } else { pair.dark = url }
            }
            overrides[name] = pair
        }
        return overrides
    }
}
