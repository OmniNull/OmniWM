// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
@testable import OmniWM
import XCTest

final class AppThemingLifecycleTests: XCTestCase {
    private var sandbox: AppThemeSandbox!
    private var fake: AppThemeFakeEnvironment!

    override func setUpWithError() throws {
        sandbox = try AppThemeSandbox()
        fake = AppThemeFakeEnvironment()
    }

    override func tearDown() {
        sandbox.remove()
    }

    @MainActor
    private func makeController(
        systemIsDark: @escaping @MainActor () -> Bool = { true }
    ) -> WMController {
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: sandbox.root.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: sandbox.root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        let controller = WMController(settings: settings)
        controller.appThemeEngine = sandbox.engine(fake)
        controller.makeAppThemeService = { settings, engine, reloadsEnabledApps in
            AppThemeService(
                settings: settings,
                engine: engine,
                reloadsEnabledApps: reloadsEnabledApps,
                systemIsDark: systemIsDark,
                perform: { $0() },
                deliver: { MainActor.assumeIsolated($0) }
            )
        }
        return controller
    }

    @MainActor
    func testTheServiceExistsOnlyWhileAnAppIsOn() {
        let controller = makeController()
        XCTAssertNil(controller.appThemeService)
        controller.settings.appTheming.values.kitty.enabled = true
        let service = controller.appThemeService
        XCTAssertNotNil(service)
        controller.settings.appTheming.values.ghostty.enabled = true
        XCTAssertTrue(controller.appThemeService === service)
        controller.settings.appTheming.values.kitty.enabled = false
        XCTAssertTrue(controller.appThemeService === service)
        controller.settings.appTheming.values.ghostty.enabled = false
        XCTAssertNil(controller.appThemeService)
    }

    @MainActor
    func testWithEveryAppOffTheShellAndPaletteHooksCreateNothing() {
        let controller = makeController()
        controller.appThemeShellIsOff(theme: { .native })
        controller.appThemeShellIsOff(theme: { .native }, refresh: true)
        controller.appThemePaletteDidChange(.native)
        controller.workspaceBarManager.prepareShell(for: [], settings: controller.settings)
        XCTAssertNil(controller.appThemeService)
        XCTAssertNil(sandbox.read(".config/kitty/dark-theme.auto.conf"))
    }

    @MainActor
    func testAnAppTurnedOnIsWrittenAndReloadedRightAway() throws {
        let controller = makeController()
        controller.settings.appTheming.values.kitty.enabled = true
        XCTAssertNotNil(sandbox.read(".config/kitty/dark-theme.auto.conf"))
        let service = try XCTUnwrap(controller.appThemeService)
        XCTAssertEqual(service.results["kitty"]?.outcome, .updated)
        XCTAssertFalse(service.isRunning)
        XCTAssertNotNil(service.results["kitty"]?.reload)
    }

    @MainActor
    func testTurningOnAReviewedFileTakesItOverWithABackup() throws {
        try sandbox.write("background #123456\n", to: ".config/kitty/dark-theme.auto.conf")
        let controller = makeController()
        let preview = controller.appThemePreview
        let changes = try preview.changes(for: preview.target(for: .kitty), onlyExisting: true)
        XCTAssertEqual(changes.count, 1)
        XCTAssertNil(controller.appThemeService)
        controller.turnOnAppTheme(.kitty, approving: changes)
        let service = try XCTUnwrap(controller.appThemeService)
        XCTAssertEqual(service.results["kitty"]?.outcome, .updated)
        let backup = try XCTUnwrap(service.lastBackup)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "background #123456\n")
        XCTAssertTrue(try XCTUnwrap(sandbox.read(".config/kitty/dark-theme.auto.conf")).contains("background "))
    }

    @MainActor
    func testTheServiceFollowsTheAppearanceOnlyWhileItExists() throws {
        let saved = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = saved }
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        let controller = makeController(systemIsDark: AppThemeService.liveSystemIsDark)
        controller.settings.appTheming.values.kitty.enabled = true
        let service = try XCTUnwrap(controller.appThemeService)
        XCTAssertFalse(service.isDark)
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        XCTAssertTrue(service.isDark)
        controller.settings.appTheming.values.kitty.enabled = false
        XCTAssertNil(controller.appThemeService)
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        XCTAssertTrue(service.isDark)
    }

    @MainActor
    func testCommandPaletteAndAppThemesTakeOnlyTheAccentFromTheBar() throws {
        let controller = makeController()
        let manager = controller.workspaceBarManager
        controller.settings.workspaceBar.enabled = false
        controller.settings.island.enabled = false
        manager.setup(controller: controller, settings: controller.settings)
        manager.commandPaletteResources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        controller.settings.workspaceBar.textColor = SettingsColor(red: 1, green: 1, blue: 1, alpha: 1)
        controller.settings.workspaceBar.accentColor = SettingsColor(red: 1, green: 0, blue: 0, alpha: 1)
        try sandbox.write("""
        return { profiles = { default = { workspaceBar = {
            textColor = { red = 1, green = 1, blue = 1, alpha = 1 },
            accentColor = { red = 1, green = 0, blue = 0, alpha = 1 },
        } } } }
        """, to: "shell/shell.luau")
        let profile = try XCTUnwrap(ShellConfig.load(shellDirectory: sandbox.path("shell")))
        XCTAssertNotNil(profile.barOverride?.textColor)
        let accent = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        for config in [ShellConfig(), profile] {
            manager.commandPaletteConfigCache = config
            manager.refreshCommandPaletteAppearance()
            for theme in [try XCTUnwrap(manager.commandPaletteTheme), manager.appTheme()] {
                for (colors, original) in [
                    (theme.light, ShellTheme.native.light), (theme.dark, ShellTheme.native.dark)
                ] {
                    XCTAssertEqual(colors[ShellRole.accent.rawValue], accent)
                    XCTAssertEqual(colors[ShellRole.foreground.rawValue], original[ShellRole.foreground.rawValue])
                }
            }
        }
    }

    @MainActor
    func testBarColorChangesRefreshTheCachedPaletteWithTheShellOff() throws {
        let controller = makeController()
        controller.settings.workspaceBar.enabled = false
        controller.settings.island.enabled = false
        controller.workspaceBarManager.setup(controller: controller, settings: controller.settings)
        controller.workspaceBarManager.commandPaletteConfigCache = ShellConfig()
        controller.settings.appTheming.values.kitty.enabled = true
        let service = try XCTUnwrap(controller.appThemeService)
        let before = try XCTUnwrap(service.palette)
        let accent = SettingsColor(red: 0, green: 0, blue: 0, alpha: 1)
        let foreground = SettingsColor(red: 1, green: 1, blue: 1, alpha: 1)
        controller.settings.workspaceBar.accentColor = accent
        controller.settings.workspaceBar.textColor = foreground
        controller.workspaceBarManager.refreshShellBarColors(controller.settings)
        let after = try XCTUnwrap(service.palette)
        XCTAssertNotEqual(after, before)
        for (scheme, original) in [(after.light, before.light), (after.dark, before.dark)] {
            XCTAssertEqual(scheme.roles[.accent], .black)
            XCTAssertEqual(scheme.roles[.foreground], original.roles[.foreground])
        }
        XCTAssertNil(controller.workspaceBarManager.shellHost)
    }

    @MainActor
    func testBarColorChangesPublishOnceForNativeAndCustomThemes() throws {
        let host = ShellWidgetHost(
            configDirectory: sandbox.root,
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            resourceStore: ShellResourceStore(directory: sandbox.root.appendingPathComponent("resources")),
            world: { ShellWorldData() }, vars: { [:] }, bars: { [:] }, onLayoutChange: {},
            onCommand: { _, _ in }, onMenu: { _ in }, onPreview: { _ in }, onDrag: { _ in },
            onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        let accent = SettingsColor(red: 0, green: 0, blue: 0, alpha: 1)
        let foreground = SettingsColor(red: 1, green: 1, blue: 1, alpha: 1)
        var delivered: [ShellTheme] = []
        host.onPaletteChange = { delivered.append($0) }
        for name in ["native", "custom"] {
            host.started = false
            host.setBarColors(accent: nil, foreground: nil)
            delivered = []
            host.config.themeName = name
            host.started = true
            host.setBarColors(accent: accent, foreground: foreground)
            host.setBarColors(accent: accent, foreground: foreground)
            XCTAssertEqual(delivered.count, 1)
            let palette = AppThemePalette(theme: try XCTUnwrap(delivered.first))
            let original = AppThemePalette(theme: host.config.theme)
            for (scheme, original) in [(palette.light, original.light), (palette.dark, original.dark)] {
                XCTAssertEqual(scheme.roles[.accent], .black)
                XCTAssertEqual(scheme.roles[.foreground], original.roles[.foreground])
            }
        }
        host.started = false
    }

    @MainActor
    func testAppThemingGeneratesAndFollowsWallpaperColorsWithTheBarAndIslandOff() async throws {
        let controller = makeController()
        let settings = controller.settings
        settings.workspaceBar.enabled = false
        settings.island.enabled = false
        let manager = controller.workspaceBarManager
        manager.setup(controller: controller, settings: settings)
        let shell = manager.shellConfiguration
        try FileManager.default.createDirectory(at: shell.shellDirectory, withIntermediateDirectories: true)
        var configurationChanged: (@MainActor () -> Void)?
        shell.makeObservation = { onChange in
            configurationChanged = onChange
            return ShellDirectoryObservation(onChange: {})
        }
        let wallpaper = Wallpaper()
        manager.makeWallpaperPalette = { destination, scheme, onFailure in
            ShellWallpaperPaletteWriter(
                destination: destination, scheme: scheme,
                source: { { .capture(aerial: false) } },
                image: { _, _ in ShellWallpaperPalette.ScreenImage(wallpaper.image) },
                perform: { $0() }, deliver: { MainActor.assumeIsolated($0) }, onFailure: onFailure
            )
        }

        settings.appTheming.values.kitty.enabled = true
        let service = try XCTUnwrap(controller.appThemeService)
        XCTAssertNil(manager.wallpaperPalette)
        let notifyConfigurationChange = try XCTUnwrap(configurationChanged)
        XCTAssertTrue(try ShellProfiles.selectTheme(ShellWallpaperPalette.themeName, in: shell.shellDirectory))
        notifyConfigurationChange()
        try await shell.refresh()
        try await shell.refresh()
        let writer = try XCTUnwrap(manager.wallpaperPalette)
        XCTAssertNil(manager.shellHost)
        XCTAssertTrue(writer.isRechecking)
        XCTAssertTrue(
            FileManager.default
                .fileExists(atPath: shell.shellDirectory.appendingPathComponent("themes/wallpaper.luau").path)
        )
        try await shell.refresh()
        let previous = try XCTUnwrap(sandbox.read(".config/kitty/dark-theme.auto.conf"))
        XCTAssertEqual(service.palette, AppThemePalette(theme: shell.config.theme))

        wallpaper.image = ShellWallpaperPaletteTests.image([(0x105FEA, 1)])
        writer.refreshIfChanged()
        try await shell.refresh()
        XCTAssertNotEqual(sandbox.read(".config/kitty/dark-theme.auto.conf"), previous)
        XCTAssertEqual(service.palette, AppThemePalette(theme: shell.config.theme))
        XCTAssertTrue(manager.wallpaperPalette === writer)
        XCTAssertNil(manager.commandPaletteResources)

        settings.appTheming.values.kitty.enabled = false
        XCTAssertNil(manager.wallpaperPalette)
        XCTAssertFalse(writer.isRechecking)
    }

    @MainActor
    private final class Wallpaper {
        var image = ShellWallpaperPaletteTests.image([(0xE20030, 1)])
    }
}
