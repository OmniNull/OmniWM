// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ImageIO
@testable import OmniWM
import XCTest

@MainActor
final class DesktopThemeTests: XCTestCase {
    func testSavingTheOriginalDesktopBeforeApplyingAnotherTheme() throws {
        let shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: shell) }
        try SettingsFileAccess.ensureDirectoryExists(at: shell)
        let original = ShellConfig.resolve(shellDirectory: shell)
        XCTAssertEqual(original.themeName, "native")
        XCTAssertNil(original.desktopThemeName)

        let wallpaper = shell.appendingPathComponent("original.png")
        let originalBytes = Data("original wallpaper".utf8)
        try originalBytes.write(to: wallpaper)
        let snapshot = SavedDesktopAppearance(theme: original.theme, wallpapers: .init(), currentWallpaper: wallpaper)
        XCTAssertEqual(try snapshot.save(named: "My Appearance", in: shell), "my-appearance")
        XCTAssertThrowsError(try snapshot.save(named: "My Appearance", in: shell))
        XCTAssertThrowsError(try snapshot.save(named: "../bad", in: shell))
        try FileManager.default.removeItem(at: wallpaper)

        XCTAssertTrue(try ShellProfiles.selectTheme("winter", desktop: true, in: shell))
        XCTAssertTrue(try ShellProfiles.selectTheme("my-appearance", desktop: true, in: shell))
        let restored = try XCTUnwrap(DesktopThemeCoordinator.Selection(ShellConfig.resolve(shellDirectory: shell)))
        XCTAssertEqual(restored.name, "my-appearance")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(restored.wallpapers.light)), originalBytes)
        XCTAssertEqual(restored.wallpapers.light, restored.wallpapers.dark)
        let colors = AppThemePalette(theme: restored.theme)
        let originalColors = AppThemePalette(theme: original.theme)
        XCTAssertEqual(colors.light.roles[.accent], originalColors.light.roles[.accent])
        XCTAssertEqual(colors.dark.roles[.background], originalColors.dark.roles[.background])
    }

    func testSavedNamedThemeKeepsBothWallpaperVariantsAndCredits() throws {
        let shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: shell) }
        let nord = ShellConfig().previewPalette(named: "nord")
        let snapshot = SavedDesktopAppearance(
            theme: nord.theme,
            wallpapers: nord.themeWallpapers,
            currentWallpaper: nil
        )
        let name = try snapshot.save(named: "Saved Nord", in: shell)
        let saved = ShellConfig.resolve(shellDirectory: shell).previewPalette(named: name)

        for dark in [false, true] {
            let from = try XCTUnwrap(nord.themeWallpapers.url(isDark: dark))
            let to = try XCTUnwrap(saved.themeWallpapers.url(isDark: dark))
            XCTAssertNotEqual(from, to)
            XCTAssertEqual(try Data(contentsOf: from), try Data(contentsOf: to))
            let artist = try XCTUnwrap(nord.themeWallpapers.artist(isDark: dark))
            XCTAssertEqual(saved.themeWallpapers.artist(isDark: dark), artist)
        }
        XCTAssertNotEqual(saved.themeWallpapers.light, saved.themeWallpapers.dark)
    }

    func testBundledAndOptionalStyleThemesDefineBorderGradientsForBothAppearances() throws {
        let sources = try ShellStyleFixture.themes()
        XCTAssertTrue(sources.contains { $0.profile == ShellDefaults.profile })
        XCTAssertTrue(sources.contains { $0.profile != ShellDefaults.profile })
        for (profile, file) in sources {
            let name = file.deletingPathExtension().lastPathComponent
            let context = "\(profile)/themes/\(file.lastPathComponent)"
            guard case let .record(table) = try ShellLuauDocument.load(at: file).value else {
                XCTFail("Expected a theme table in \(file.lastPathComponent)")
                continue
            }
            guard case let .record(stops)? = table["borderGradient"] else {
                XCTFail("Missing border gradient for \(context)")
                continue
            }
            XCTAssertNotNil(stops["light"], context)
            XCTAssertNotNil(stops["dark"], context)
            var problems: [String] = []
            let theme = ShellTheme(values: table, name: name, problems: &problems)
            XCTAssertEqual(problems, [], context)
            let gradient = try XCTUnwrap(theme.borderGradient, context)
            let day = BorderConfig.resolvedGradient(gradient, isDark: false)
            let night = BorderConfig.resolvedGradient(gradient, isDark: true)
            XCTAssertNotEqual(day.start, day.end, context)
            XCTAssertNotEqual(night.start, night.end, context)
            XCTAssertNotEqual(day, night, context)
        }
    }

    func testBundledWallpaperPairsAreDecodableAndOtherThemesHaveNoImages() throws {
        let shell = try XCTUnwrap(ShellDefaults.bundled)
        let urls = try FileManager.default.contentsOfDirectory(
            at: shell.appendingPathComponent("themes"), includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "luau" }
        let names = Set(urls.map { $0.deletingPathExtension().lastPathComponent })
        XCTAssertEqual(names, [
            "amoled", "catppuccin", "cozy", "dracula", "everforest", "flexoki", "gavino", "gruvbox", "kanagawa",
            "monolith", "nord", "ristretto", "rose-pine", "solarized", "tokyo-night", "winter"
        ])
        let withWallpapers: Set<String> = [
            "catppuccin", "dracula", "everforest", "flexoki", "gruvbox", "kanagawa",
            "monolith", "nord", "ristretto", "rose-pine", "solarized", "tokyo-night"
        ]
        for name in names {
            let config = ShellConfig().previewPalette(named: name)
            guard withWallpapers.contains(name) else {
                XCTAssertNil(config.themeWallpapers.light, name)
                XCTAssertNil(config.themeWallpapers.dark, name)
                continue
            }
            let day = try XCTUnwrap(config.themeWallpapers.light)
            let night = try XCTUnwrap(config.themeWallpapers.dark)
            XCTAssertNotEqual(day, night)
            for (url, isDark) in [(day, false), (night, true)] {
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), url.path)
                let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertGreaterThanOrEqual(bitmap.width, 3600, url.path)
                XCTAssertGreaterThanOrEqual(bitmap.height, 2364, url.path)
                if name == "ristretto" {
                    XCTAssertNil(config.themeWallpapers.artist(isDark: isDark))
                } else {
                    XCTAssertNotNil(config.themeWallpapers.artist(isDark: isDark), url.path)
                }
                XCTAssertGreaterThan(bitmap.width, bitmap.height)
            }
        }
    }

    func testAdaptiveThemesResolveBothAppearancesFromOnePickerEntry() throws {
        let shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shell) }
        for (name, light, dark) in [
            ("amoled", "#000000", "#000000"),
            ("cozy", "#f8efdf", "#1c1512"),
            ("flexoki", "#fffcf0", "#100f0f"),
            ("ristretto", "#fdf6ee", "#2c2525"),
            ("solarized", "#fdf6e3", "#002b36"),
            ("winter", "#f4f8fa", "#101b29")
        ] {
            let entries = ShellProfiles.themes(of: ShellConfig.resolve(shellDirectory: shell))
            XCTAssertEqual(entries.filter { $0 == name }, [name])
            XCTAssertTrue(try ShellProfiles.selectTheme(name, desktop: true, in: shell))
            let selected = try XCTUnwrap(DesktopThemeCoordinator.Selection(ShellConfig.resolve(shellDirectory: shell)))
            XCTAssertEqual(selected.name, name)
            let palette = AppThemePalette(theme: selected.theme)
            for (isDark, background) in [(false, light), (true, dark)] {
                XCTAssertEqual(palette.scheme(dark: isDark).roles[.background]?.hex.lowercased(), background)
                if ["flexoki", "ristretto", "solarized"].contains(name) {
                    let image = try XCTUnwrap(selected.wallpapers.url(isDark: isDark))
                    XCTAssertEqual(
                        image.deletingPathExtension().lastPathComponent,
                        name + (isDark ? "-dark" : "-light")
                    )
                }
            }
        }
    }

    func testSelectionPersistsAndLegacyPaletteReleasesOwnership() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(try ShellProfiles.selectTheme("nord", in: directory))
        XCTAssertNil(DesktopThemeCoordinator.Selection(ShellConfig.resolve(shellDirectory: directory)))
        XCTAssertTrue(try ShellProfiles.selectTheme("nord", desktop: true, in: directory))
        XCTAssertEqual(DesktopThemeCoordinator.Selection(ShellConfig.resolve(shellDirectory: directory))?.name, "nord")
        XCTAssertFalse(try ShellProfiles.selectTheme("nord", desktop: true, in: directory))
        let night = directory.appendingPathComponent("my night.jpg")
        _ = try ShellProfiles.setNodes([
            (ShellProfiles.key("themeWallpapers", of: "default") + ["nord", "dark"], .string(night.path))
        ], in: directory)
        let config = ShellConfig.resolve(shellDirectory: directory)
        XCTAssertEqual(config.themeWallpapers.dark, night)
        XCTAssertEqual(config.themeWallpapers.light?.lastPathComponent, "nord-light.jpg")
        XCTAssertEqual(
            config.previewPalette(named: "gruvbox").themeWallpapers.dark?.lastPathComponent,
            "gruvbox-dune-45-dark.jpg"
        )
        XCTAssertTrue(try ShellProfiles.selectTheme("wallpaper", in: directory))
        XCTAssertNil(DesktopThemeCoordinator.Selection(ShellConfig.resolve(shellDirectory: directory)))
        XCTAssertNil(ShellConfig.resolve(shellDirectory: directory).themeWallpapers.light)
    }

    func testLegacyPaletteSelectionClearsAnInactiveDesktopTheme() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(try ShellProfiles.selectTheme("nord", desktop: true, in: directory))
        let key = ShellProfiles.key("theme", of: "default")
        XCTAssertTrue(try ShellProfiles.setNodes([(key, .string("catppuccin"))], in: directory))
        XCTAssertTrue(try ShellProfiles.selectTheme("nord", in: directory))
        XCTAssertNil(DesktopThemeCoordinator.Selection(ShellConfig.resolve(shellDirectory: directory)))
    }

    func testRegularPaletteSelectionSupersedesAQueuedDesktopPick() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = ShellConfigurationCoordinator(shellDirectory: directory)
        let pending = try XCTUnwrap(coordinator.reserveThemeSelection())
        _ = try await coordinator.selectTheme("wallpaper")
        let applied = try await coordinator.selectTheme("nord", desktop: true, selection: pending)
        XCTAssertFalse(applied)
        let config = ShellConfig.resolve(shellDirectory: directory)
        XCTAssertEqual(config.themeName, "wallpaper")
        XCTAssertNil(config.desktopThemeName)
    }

    func testStyleCanSupplyArtworkButOnlyUserSettingsActivateDesktop() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let style = directory.appendingPathComponent("default")
        let themes = style.appendingPathComponent("themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try #"return { theme = "custom", desktopTheme = "custom" }"#.write(
            to: style.appendingPathComponent("shell.luau"), atomically: true, encoding: .utf8
        )
        let palette = themes.appendingPathComponent("custom.luau")
        try ##"return { dark = { accent = "#123456" } }"##.write(to: palette, atomically: true, encoding: .utf8)
        var config = ShellConfig.resolve(shellDirectory: directory)
        XCTAssertEqual(config.themeName, "custom")
        XCTAssertNil(config.desktopThemeName)
        XCTAssertNil(config.themeWallpapers.dark)
        try #"return { wallpaperLight = "day.jpg", wallpaperDark = "../outside.jpg" }"#.write(
            to: palette, atomically: true, encoding: .utf8
        )
        var problems: [String] = []
        config = try XCTUnwrap(ShellConfig.load(shellDirectory: directory, problems: &problems))
        XCTAssertEqual(config.themeWallpapers.light?.lastPathComponent, "day.jpg")
        XCTAssertNil(config.themeWallpapers.dark)
        XCTAssertTrue(problems.contains { $0.contains("wallpaperDark") })
    }

    func testWallpaperCreditsFollowImagesThroughOverridesAndReset() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let themes = directory.appendingPathComponent("default/themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let palette = themes.appendingPathComponent("fjord.luau")
        try """
        return {
            wallpaperLight = "fjord-day.jpg",
            wallpaperDark = "fjord-night.jpg",
            wallpaperArtist = "  Shared Studio  ",
            wallpaperArtistDark = "Night Artist",
        }
        """.write(to: palette, atomically: true, encoding: .utf8)
        _ = try ShellProfiles.selectTheme("fjord", desktop: true, in: directory)
        func wallpapers() throws -> DesktopThemeWallpapers {
            var problems: [String] = []
            let config = try XCTUnwrap(ShellConfig.load(shellDirectory: directory, problems: &problems))
            XCTAssertEqual(problems, [])
            return config.previewPalette(named: "fjord").themeWallpapers
        }
        var pair = try wallpapers()
        XCTAssertEqual(pair.artist(isDark: false), "Shared Studio")
        XCTAssertEqual(pair.artist(isDark: true), "Night Artist")
        let keys = ShellProfiles.key("themeWallpapers", of: "default") + ["fjord"]
        let replacement = SettingsLuauValue.string(directory.appendingPathComponent("my-wallpaper.jpg").path)
        _ = try ShellProfiles.setNodes([(keys + ["dark"], replacement)], in: directory)
        pair = try wallpapers()
        XCTAssertEqual(pair.artist(isDark: false), "Shared Studio")
        XCTAssertNil(pair.artist(isDark: true))
        _ = try ShellProfiles.setNodes([(keys + ["light"], replacement)], in: directory)
        XCTAssertNil(try wallpapers().artist(isDark: false))
        _ = try ShellProfiles.setNodes([(keys + ["dark"], nil)], in: directory)
        XCTAssertEqual(try wallpapers().artist(isDark: true), "Night Artist")
    }

    func testMissingWallpaperAndInvalidMetadataLeaveCreditBlank() {
        var problems: [String] = []
        let pair = DesktopThemeWallpapers(
            theme: [
                "wallpaperLight": .string("day.jpg"),
                "wallpaperArtistLight": .string(" \n "),
                "wallpaperArtistDark": .string("Night Artist")
            ],
            source: URL(fileURLWithPath: "/themes/fjord.luau"), overrides: nil, problems: &problems
        )
        XCTAssertNil(pair.artist(isDark: false))
        XCTAssertNil(pair.artist(isDark: true))
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(problems.first?.contains("wallpaperArtistLight") == true)
    }

    func testWallpaperMotionUsesLocalVideoAndSkipsCustomizedWallpaper() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let themes = directory.appendingPathComponent("themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try """
        return {
            wallpaperLight = "day.jpg",
            wallpaperDark = "night.jpg",
            wallpaperMotion = {
                light = { video = "day.mp4", region = { 0.25, 0.125, 0.5, 0.25 } },
                dark = { video = "night.mp4", region = { 0.125, 0.25, 0.25, 0.5 } },
            },
        }
        """.write(to: themes.appendingPathComponent("custom.luau"), atomically: true, encoding: .utf8)
        XCTAssertTrue(try ShellProfiles.selectTheme("custom", desktop: true, in: directory))
        let wallpaper = ShellConfig.resolve(shellDirectory: directory).themeWallpapers
        for (isDark, name, expected) in [
            (false, "day.mp4", CGRect(x: 50, y: 125, width: 100, height: 50)),
            (true, "night.mp4", CGRect(x: 25, y: 50, width: 50, height: 100))
        ] {
            let motion = try XCTUnwrap(wallpaper.motion(isDark: isDark))
            XCTAssertEqual(motion.url.lastPathComponent, name)
            XCTAssertEqual(motion.frame(in: CGRect(x: 0, y: 0, width: 200, height: 200)), expected)
        }
        let keys = ShellProfiles.key("themeWallpapers", of: "default") + ["custom", "dark"]
        let path = SettingsLuauValue.string(directory.appendingPathComponent("my-wallpaper.jpg").path)
        _ = try ShellProfiles.setNodes([(keys, path)], in: directory)
        let customized = ShellConfig.resolve(shellDirectory: directory).themeWallpapers
        XCTAssertNil(customized.motion(isDark: true))
        XCTAssertEqual(customized.motion(isDark: false), wallpaper.motion(isDark: false))
    }

    func testTwoDisplaysAutoWakeReconnectRetryAndRelease() {
        let day = URL(fileURLWithPath: "/day.jpg")
        let night = URL(fileURLWithPath: "/night.jpg")
        var state = DesktopThemeCoordinator.DisplayWallpapers()
        var current: [UInt32: URL] = [:]
        var writes: [UInt32] = []
        var fail: UInt32?
        func apply(_ url: URL?, _ displays: [UInt32], wake: Bool = false) {
            writes = []
            state.apply(url, to: displays, id: { $0 }, checkCurrent: wake, current: { current[$0] }) { screen, image in
                writes.append(screen)
                if screen == fail { throw CocoaError(.fileWriteUnknown) }
                current[screen] = image
            }
        }
        apply(day, [1, 2])
        XCTAssertEqual(writes, [1, 2])
        apply(day, [1, 2])
        XCTAssertEqual(writes, [])
        fail = 1
        apply(night, [1, 2])
        XCTAssertEqual(current, [1: day, 2: night])
        fail = nil
        apply(night, [1, 2], wake: true)
        XCTAssertEqual(writes, [1])
        apply(night, [1])
        apply(night, [1, 2], wake: true)
        XCTAssertEqual(writes, [2])
        current[1] = day
        apply(night, [1, 2], wake: true)
        XCTAssertEqual(writes, [1])
        apply(nil, [1, 2])
        XCTAssertEqual(writes, [])
        apply(day, [1, 2])
        XCTAssertEqual(current, [1: day, 2: day])
    }

    func testRapidPickerSavesPublishOnlyTheLatestPersistedSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writes = DesktopThemeCoordinator.SelectionWrites()
        var requestsDuringSave: [String] = []
        var saveNames: [String] = []
        var published: [String] = []
        var failures = 0
        var failFirstSave = false
        func publishIfIdle() {
            guard writes.isIdle else { return }
            let config = ShellConfig.resolve(shellDirectory: directory)
            published.append(DesktopThemeCoordinator.Selection(config)?.name ?? "released")
        }
        @discardableResult
        func choose(_ name: String) -> Task<Void, Never> {
            writes.submit(name, save: { name in
                saveNames.append(name)
                let queued = requestsDuringSave
                requestsDuringSave = []
                for next in queued { choose(next) }
                if failFirstSave {
                    failFirstSave = false
                    throw CocoaError(.fileWriteUnknown)
                }
                _ = try ShellProfiles.selectTheme(name, desktop: true, in: directory)
                publishIfIdle() // Shell's onSave fires before the asynchronous edit returns.
            }, settled: { settledName, error in
                if error != nil { failures += 1 }
                XCTAssertEqual(settledName, saveNames.last)
                publishIfIdle()
            })
        }

        requestsDuringSave = ["dracula", "wallpaper"]
        await choose("nord").value
        XCTAssertEqual(saveNames, ["nord", "wallpaper"])
        XCTAssertEqual(published, ["released"])

        requestsDuringSave = ["gruvbox"]
        failFirstSave = true
        await choose("gruvbox").value
        XCTAssertEqual(Array(saveNames.suffix(2)), ["gruvbox", "gruvbox"])
        XCTAssertEqual(published, ["released", "gruvbox"])
        XCTAssertEqual(failures, 0)

        requestsDuringSave = ["missing-palette"]
        await choose("dracula").value
        XCTAssertEqual(published, ["released", "gruvbox", "dracula"])
        XCTAssertEqual(failures, 1)

        _ = try ShellProfiles.selectTheme("nord", in: directory)
        publishIfIdle()
        XCTAssertEqual(published.last, "released")
    }
}
