// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

final class DesktopThemeAppTests: XCTestCase {
    func testXcodeLiveImportUsesAStableNameForEachPalette() throws {
        let light = AppThemePalette.Scheme(roles: [.background: .white], dark: false)
        let dark = AppThemePalette.Scheme(roles: [.background: .black], dark: true)
        let first = try DesktopXcodeTheme.liveImport(light)
        let repeated = try DesktopXcodeTheme.liveImport(light)
        XCTAssertEqual(first.name, repeated.name)
        XCTAssertEqual(first.data, repeated.data)
        XCTAssertNotEqual(try DesktopXcodeTheme.liveImport(dark).name, first.name)
        let plist = try PropertyListSerialization.propertyList(from: first.data, format: nil) as? [String: Any]
        XCTAssertEqual(plist?["DVTFontAndColorVersion"] as? Int, 1)
    }

    func testGeneratedDesktopThemeFilesFollowThePalette() throws {
        let light = try XCTUnwrap(AppThemeColor(hex: "#f0e2d4"))
        let dark = try XCTUnwrap(AppThemeColor(hex: "#1a2b3c"))
        let palette = AppThemePalette(light: [.background: light], dark: [.background: dark])
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        var engine = sandbox.engine(AppThemeFakeEnvironment())

        func render(_ target: AppThemeTarget, dark: Bool) throws -> Data {
            let output = try XCTUnwrap(target.outputs.first)
            let job = AppThemeJob(palette: palette, dark: dark, targets: [target])
            return try engine.render(output, job: job).after
        }

        let vault = sandbox.root.appendingPathComponent("Notes/.obsidian")
        engine.policy = sandbox.policy.restricted(to: vault)
        let obsidian = DesktopObsidianTheme.target(configDirectory: vault, palette: palette)
        let snippet = try String(decoding: render(obsidian, dark: true), as: UTF8.self)
        XCTAssertTrue(snippet.contains(".theme-light {\n  --background-primary: #f0e2d4;"))
        XCTAssertTrue(snippet.contains(".theme-dark {\n  --background-primary: #1a2b3c;"))

        let xcodeDirectory = sandbox.home.appendingPathComponent("Library/Developer/Xcode/UserData/FontAndColorThemes")
        engine.policy = sandbox.policy.restricted(to: xcodeDirectory)
        let xcode = try DesktopXcodeTheme.target(
            directory: xcodeDirectory,
            scheme: palette.dark,
            dark: true,
            modern: true
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: render(xcode, dark: true)) as? [String: Any])
        XCTAssertEqual(json["fileVersion"] as? Int, 1)
        let recipe = try XCTUnwrap(json["recipe"] as? [String: Any])
        XCTAssertEqual(recipe["colorScheme"] as? String, "dark")
        XCTAssertNotNil(recipe["background"])
        let legacy = try DesktopXcodeTheme.target(
            directory: xcodeDirectory, scheme: palette.light, dark: false, modern: false
        )
        let plist = try PropertyListSerialization.propertyList(from: render(legacy, dark: false), format: nil)
        XCTAssertNotNil((plist as? [String: Any])?["DVTSourceTextBackground"])

        engine.policy = sandbox.policy
        let chrome = try DesktopChromeTheme.target(scheme: palette.dark)
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: render(chrome, dark: true)) as? [String: Any])
        XCTAssertEqual(manifest["manifest_version"] as? Int, 3)
        let theme = try XCTUnwrap(manifest["theme"] as? [String: [String: [Int]]])
        XCTAssertEqual(theme["colors"]?["toolbar"], [26, 43, 60])
        XCTAssertNil(manifest["permissions"])
    }

    func testVaultThemeCannotWriteThroughAnExternalSnippetsSymlink() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let config = sandbox.root.appendingPathComponent("Notes/.obsidian")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let snippets = config.appendingPathComponent("snippets")
        try FileManager.default.createSymbolicLink(at: snippets, withDestinationURL: sandbox.home)
        let policy = sandbox.policy.restricted(to: config)
        XCTAssertThrowsError(try policy.destination(for: snippets.appendingPathComponent("OmniWM Desktop.css").path))
    }

    func testZedWritesBothThemeVariantsWithoutChangingUserSettings() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let settingsPath = ".config/zed/settings.json"
        let settings = """
        {
          // Keep my editor settings and theme selection.
          "theme": "One Dark",
          "buffer_font_size": 16,
        }
        """
        try sandbox.write(settings, to: settingsPath)
        let palette = AppThemeFixtures.palette
        let (target, engine) = try DesktopZedTheme.plan(
            palette: palette, engine: sandbox.engine(AppThemeFakeEnvironment())
        )
        let output = sandbox.path(".config/zed/themes/omniwm.json")
        XCTAssertEqual(target.outputs.map(\.path), [output.path])
        XCTAssertNil(target.reload)

        let first = AppThemeJob(palette: palette, dark: false, targets: [target])
        XCTAssertEqual(engine.run(first).results[target.id]?.outcome, .updated)
        let second = AppThemeJob(palette: palette, dark: true, targets: [target])
        XCTAssertEqual(engine.run(second).results[target.id]?.outcome, .unchanged)

        let family = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any])
        XCTAssertEqual(family["$schema"] as? String, "https://zed.dev/schema/themes/v0.2.0.json")
        XCTAssertEqual(family["name"] as? String, "OmniWM Desktop")
        let themes = try XCTUnwrap(family["themes"] as? [[String: Any]])
        XCTAssertEqual(themes.compactMap { $0["name"] as? String }, ["OmniWM Desktop Light", "OmniWM Desktop Dark"])
        XCTAssertEqual(themes.compactMap { $0["appearance"] as? String }, ["light", "dark"])
        for (theme, scheme) in zip(themes, [palette.light, palette.dark]) {
            let style = try XCTUnwrap(theme["style"] as? [String: Any])
            XCTAssertEqual(style["editor.background"] as? String, scheme.roles[.background]?.hex)
            XCTAssertEqual(style["text.accent"] as? String, scheme.roles[.accent]?.hex)
            XCTAssertEqual(style["terminal.ansi.red"] as? String, scheme.ansi[1].hex)
            XCTAssertEqual(style["terminal.ansi.bright_white"] as? String, scheme.ansi[15].hex)
            let syntax = try XCTUnwrap(style["syntax"] as? [String: [String: String]])
            XCTAssertEqual(syntax["keyword"]?["color"], scheme.base16["base0E"]?.hex)
        }
        XCTAssertEqual(sandbox.read(settingsPath), settings)
    }

    func testZedPreservesAnExistingThemeUntilApproved() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let relativePath = ".config/zed/themes/omniwm.json"
        let existing = #"{"name":"Personal theme","author":"User","themes":[]}"#
        try sandbox.write(existing, to: relativePath)
        let palette = AppThemeFixtures.palette
        let (target, engine) = try DesktopZedTheme.plan(
            palette: palette, engine: sandbox.engine(AppThemeFakeEnvironment())
        )
        var job = AppThemeJob(palette: palette, dark: true, targets: [target])

        XCTAssertEqual(engine.run(job).results[target.id]?.outcome, .conflict)
        XCTAssertEqual(sandbox.read(relativePath), existing)

        job.takeOver[sandbox.path(relativePath).path] = AppThemeFileWriter.digest(existing)
        let report = engine.run(job)
        XCTAssertEqual(report.results[target.id]?.outcome, .updated)
        let backup = try XCTUnwrap(report.backups.first)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), existing)
    }

    func testZedThemeCannotOverwriteSettingsThroughASymlink() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let settings = ".config/zed/settings.json"
        let original = #"{"theme":"One Light"}"#
        try sandbox.write(original, to: settings)
        let output = sandbox.path(".config/zed/themes/omniwm.json")
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: output, withDestinationURL: sandbox.path(settings))

        let palette = AppThemeFixtures.palette
        let (target, engine) = try DesktopZedTheme.plan(
            palette: palette, engine: sandbox.engine(AppThemeFakeEnvironment())
        )
        let job = AppThemeJob(palette: palette, dark: true, targets: [target])
        XCTAssertEqual(engine.run(job).results[target.id]?.outcome, .failed)
        XCTAssertEqual(sandbox.read(settings), original)
    }

    @MainActor
    func testLiveChatGPTImportsEachVariantOnceAndRetriesUnconfirmedUpdates() async throws {
        let window = DesktopThemeApps.ChatGPTWindowSession(.current)
        var imports: [String] = []
        try await window.apply(dark: true, digest: "nord") { imports.append("nord dark") }
        do {
            try await window.apply(dark: false, digest: "nord") { throw CancellationError() }
            XCTFail("An interrupted import must remain retryable")
        } catch is CancellationError {}
        XCTAssertNil(window.applied[false])
        try await window.apply(dark: false, digest: "nord") { imports.append("nord light") }
        try await window.apply(dark: true, digest: "nord") { XCTFail("Dark already loaded") }
        try await window.apply(dark: true, digest: "everforest") { imports.append("everforest dark") }
        XCTAssertEqual(imports, ["nord dark", "nord light", "everforest dark"])
        XCTAssertEqual(window.applied, [false: "nord", true: "everforest"])
    }

    @MainActor
    func testChatGPTThemePicksAndAppearanceChangesStayQuietAfterManualImport() async throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let suite = "OmniWMTests.ChatGPT.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var imports: [Bool] = []
        var access = DesktopThemeApps.ChatGPTAccess()
        access.defaults = defaults
        access.bundleURL = { sandbox.root.appendingPathComponent("ChatGPT.app") }
        access.runningWindow = { _ in (.current, true) }
        access.importTheme = { _, dark, text in
            XCTAssertTrue(text.hasPrefix(ChatGPTDesktopTheme.sharePrefix))
            imports.append(dark)
        }
        let apps = DesktopThemeApps(chatGPT: access)
        defer { apps.clear() }
        let theme = ShellConfig().previewPalette(named: "nord").theme
        var settings = SettingsExport.defaults().appTheming
        settings.chatGPT.enabled = true
        let palette = AppThemePalette(theme: theme, terminalColors: settings.terminalColors)
        let seed = try DesktopChatGPTConfig.plan(
            .init(name: "First", palette: palette, dark: true), stored: .init(desktop: nil), expectedManagedDigest: nil
        )
        let content = try seed.edits.map { edit in
            try "\(edit.keyPath) = " + String(decoding: JSONEncoder().encode(edit.value), as: UTF8.self)
        }.joined(separator: "\n")
        try sandbox.write(content, to: ".codex/config.toml")
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        func update(_ name: String, dark: Bool) {
            apps.update(name: name, theme: theme, dark: dark, settings: settings, engine: engine)
        }
        func waitForSave() async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !apps.canApplyToOpenChatGPT, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(apps.canApplyToOpenChatGPT, apps.status[.chatGPT] ?? "No status")
        }

        update("First", dark: true)
        try await waitForSave()
        apps.apply(.chatGPT) // Reselect the existing desktop theme.
        try await waitForSave()
        XCTAssertTrue(imports.isEmpty)
        apps.applyToOpenChatGPT()
        try await waitForSave()
        XCTAssertEqual(imports, [true])
        update("First", dark: false)
        try await waitForSave()
        update("Second", dark: false)
        try await waitForSave()
        apps.apply(.chatGPT, replaceChatGPTColors: true) // Adopt the current managed palette.
        try await waitForSave()
        XCTAssertEqual(imports, [true])
        apps.applyToOpenChatGPT()
        try await waitForSave()
        XCTAssertEqual(imports, [true, false])
    }

    func testChatGPTLoadStatusDistinguishesAConfigWriteFromANewAppSession() {
        let saved = Date(timeIntervalSince1970: 200)
        let earlier = saved.addingTimeInterval(-10)
        let later = saved.addingTimeInterval(10)
        XCTAssertEqual(ChatGPTThemeLoadState(running: false, launched: nil, saved: saved), .readyAtLaunch)
        XCTAssertEqual(ChatGPTThemeLoadState(running: true, launched: earlier, saved: nil), .matchesSavedSettings)
        XCTAssertEqual(ChatGPTThemeLoadState(running: true, launched: earlier, saved: saved), .needsRelaunch)
        XCTAssertEqual(ChatGPTThemeLoadState(running: true, launched: nil, saved: saved), .needsRelaunch)
        XCTAssertEqual(ChatGPTThemeLoadState(running: true, launched: later, saved: saved), .launchedAfterSave)
    }

    @MainActor
    func testChatGPTRelaunchWaitsForTerminationAndHonorsAnUnfinishedQuit() async throws {
        var reopened = 0
        for accepted in [false, true] {
            do {
                try await ChatGPTThemeRelaunch.afterQuit(
                    timeout: .zero, requestQuit: { accepted }, hasTerminated: { false }
                ) { reopened += 1 }
                XCTFail("An unfinished quit must not reopen the app")
            } catch ChatGPTThemeRelaunch.Failure.didNotQuit {}
        }
        XCTAssertEqual(reopened, 0)
        try await ChatGPTThemeRelaunch.afterQuit(requestQuit: { true }, hasTerminated: { true }) { reopened += 1 }
        XCTAssertEqual(reopened, 1)
    }

    func testAppControlsDefaultOffAndRoundTrip() throws {
        var settings = SettingsExport.defaults()
        XCTAssertFalse(settings.appTheming.liveXcode)
        XCTAssertFalse(settings.appTheming.liveChrome)
        for app in DesktopThemeApp.allCases {
            XCTAssertFalse(settings.appTheming[keyPath: app.setting].enabled)
            settings.appTheming[keyPath: app.setting].enabled = true
        }
        settings.appTheming.obsidianVault = "/Users/example/Notes Vault"
        settings.appTheming.liveXcode = true
        settings.appTheming.liveChrome = true
        let restored = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(settings))
        XCTAssertEqual(restored.appTheming, settings.appTheming)
    }

    func testChatGPTImportedVariantKeepsItsFormattingAndCodeTheme() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        try sandbox.write("""
        [desktop]
        appearanceDarkCodeThemeId = "github"
        [desktop.appearanceDarkChromeTheme]
        contrast = 71
        opaqueWindows = true
        [desktop.appearanceDarkChromeTheme.fonts]
        ui = "Inter"
        code = "Monaco"
        [desktop.appearanceDarkChromeTheme.semanticColors]
        customAppColor = "#292929"
        """, to: "config.toml")
        let config = try ChatGPTDesktopTheme.appearance(in: sandbox.home)
        let text = try ChatGPTDesktopTheme.share(scheme: AppThemeFixtures.palette.dark, dark: true, stored: config)
        XCTAssertTrue(text.hasPrefix("codex-theme-v1:"))
        let data = Data(text.dropFirst(ChatGPTDesktopTheme.sharePrefix.count).utf8)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let theme = try XCTUnwrap(object["theme"] as? [String: Any])
        XCTAssertEqual(object["variant"] as? String, "dark")
        XCTAssertEqual(object["codeThemeId"] as? String, "github")
        XCTAssertEqual(theme["fonts"] as? [String: String], ["ui": "Inter", "code": "Monaco"])
        XCTAssertEqual(theme["contrast"] as? Int, 71)
        XCTAssertEqual(theme["opaqueWindows"] as? Bool, true)
        XCTAssertEqual(theme["accent"] as? String, AppThemeFixtures.dark[.accent]?.hex)
        XCTAssertEqual(theme["ink"] as? String, AppThemeFixtures.dark[.foreground]?.hex)
        XCTAssertEqual(theme["surface"] as? String, AppThemeFixtures.dark[.background]?.hex)
        let semantic = try XCTUnwrap(theme["semanticColors"] as? [String: String])
        XCTAssertEqual(semantic["customAppColor"], "#292929")
        XCTAssertEqual(semantic["diffAdded"], AppThemeFixtures.dark[.green]?.hex)
    }

    func testOwnedSemanticEditsConflictWhileUnrelatedSemanticColorsArePreserved() {
        func digest(_ dark: Bool, name: String, value: String) -> String {
            var desktop = ChatGPTDesktopTheme.StoredDesktop()
            let theme: [String: TOMLNode] = ["semanticColors": .table([name: .string(value)])]
            if dark { desktop.appearanceDarkChromeTheme = theme } else { desktop.appearanceLightChromeTheme = theme }
            return ChatGPTDesktopTheme.managedDigest(.init(desktop: desktop))
        }
        for dark in [false, true] {
            for name in ["diffAdded", "diffRemoved", "skill"] {
                XCTAssertNotEqual(
                    digest(dark, name: name, value: "#111111"),
                    digest(dark, name: name, value: "#222222")
                )
            }
            XCTAssertEqual(
                digest(dark, name: "customAppColor", value: "#111111"),
                digest(dark, name: "customAppColor", value: "#222222")
            )
        }
    }

    func testNativePresetImportRoundTripsItsCodeAndColorsAndPreservesFormatting() throws {
        let existing: [String: TOMLNode] = [
            "contrast": .integer(71), "opaqueWindows": .boolean(true),
            "fonts": .table(["ui": .string("Inter"), "code": .string("Monaco")]),
            "semanticColors": .table(["customAppColor": .string("#292929"), "skill": .string("#000000")])
        ]
        for (name, dark) in [("Catppuccin", false), ("Gavino", true)] {
            let preset = try XCTUnwrap(ChatGPTDesktopTheme.preset(name, dark: dark))
            var prior = ChatGPTDesktopTheme.StoredDesktop()
            if dark {
                prior.appearanceDarkChromeTheme = existing
                prior.appearanceDarkCodeThemeId = "github"
            } else {
                prior.appearanceLightChromeTheme = existing
                prior.appearanceLightCodeThemeId = "github"
            }
            let share = try ChatGPTDesktopTheme.share(
                scheme: AppThemeFixtures.palette.scheme(dark: dark), dark: dark, stored: .init(desktop: prior),
                preset: preset
            )
            XCTAssertTrue(share.hasPrefix(ChatGPTDesktopTheme.sharePrefix))
            let bytes = Data(share.dropFirst(ChatGPTDesktopTheme.sharePrefix.count).utf8)
            let payload = try JSONDecoder().decode([String: TOMLNode].self, from: bytes)
            XCTAssertEqual(payload["variant"], .string(dark ? "dark" : "light"))
            guard case let .string(id)? = payload["codeThemeId"], case let .table(chrome)? = payload["theme"],
                  case let .table(semantic)? = chrome["semanticColors"]
            else {
                return XCTFail("Missing native theme data")
            }
            var saved = ChatGPTDesktopTheme.StoredDesktop()
            if dark {
                saved.appearanceDarkCodeThemeId = id
                saved.appearanceDarkChromeTheme = chrome
            } else {
                saved.appearanceLightCodeThemeId = id
                saved.appearanceLightChromeTheme = chrome
            }
            XCTAssertTrue(ChatGPTDesktopTheme.Variant(.init(desktop: saved), dark: dark).confirmsPreset(preset))
            XCTAssertEqual(chrome["fonts"], existing["fonts"])
            XCTAssertEqual(chrome["contrast"], existing["contrast"])
            XCTAssertEqual(chrome["opaqueWindows"], existing["opaqueWindows"])
            XCTAssertEqual(semantic["customAppColor"], .string("#292929"))
        }
    }

    func testNativePresetImportWithoutStoredChromeSuppliesValidDefaults() throws {
        let preset = try XCTUnwrap(ChatGPTDesktopTheme.preset("Nord", dark: true))
        let share = try ChatGPTDesktopTheme.share(scheme: AppThemeFixtures.palette.dark, dark: true, preset: preset)
        let bytes = Data(share.dropFirst(ChatGPTDesktopTheme.sharePrefix.count).utf8)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let chrome = try XCTUnwrap(payload["theme"] as? [String: Any])
        let fonts = try XCTUnwrap(chrome["fonts"] as? [String: Any])
        XCTAssertEqual(payload["codeThemeId"] as? String, "nord")
        XCTAssertEqual(chrome["contrast"] as? Int, 60)
        XCTAssertEqual(chrome["opaqueWindows"] as? Bool, false)
        XCTAssertTrue(fonts["ui"] is NSNull)
        XCTAssertTrue(fonts["code"] is NSNull)
        XCTAssertEqual(chrome["surface"] as? String, "#2e3440")
    }

    func testPreviouslySelectedNordIsRecognizedWithoutACacheAndCustomColorsStillRequireAChange() throws {
        let preset = try XCTUnwrap(ChatGPTDesktopTheme.preset("Nord", dark: true))
        func variant(_ chrome: [String: TOMLNode]?, id: String = "nord") -> ChatGPTDesktopTheme.Variant {
            var desktop = ChatGPTDesktopTheme.StoredDesktop()
            desktop.appearanceDarkCodeThemeId = id
            desktop.appearanceDarkChromeTheme = chrome
            return ChatGPTDesktopTheme.Variant(.init(desktop: desktop), dark: true)
        }
        var chrome: [String: TOMLNode] = [
            "accent": .string("#88C0D0"), "accentSource": .string("custom"),
            "surface": .string("#2e3440"), "ink": .string("#d8dee9"),
            "semanticColors": .table([
                "diffAdded": .string("#a3be8c"), "diffRemoved": .string("#bf616a"), "skill": .string("#ad7bf9")
            ])
        ]
        XCTAssertTrue(variant(nil).confirmsPreset(preset))
        XCTAssertTrue(variant(chrome).confirmsPreset(preset))
        XCTAssertFalse(variant([:]).confirmsPreset(preset))
        XCTAssertFalse(variant(chrome, id: "dracula").confirmsPreset(preset))
        chrome["surface"] = .string("#112233")
        XCTAssertFalse(variant(chrome).confirmsPreset(preset))
        chrome["surface"] = .string("#2e3440")
        chrome["semanticColors"] = .table([
            "diffAdded": .string("#a3be8c"), "diffRemoved": .string("#bf616a"), "skill": .string("#112233")
        ])
        XCTAssertFalse(variant(chrome).confirmsPreset(preset))
    }

    func testChatGPTNativePresetAvailabilityIsPerVariant() {
        for (name, id) in [
            ("Catppuccin", "catppuccin"), ("Everforest", "everforest"),
            ("Gruvbox", "gruvbox"), ("Rosé Pine", "rose-pine")
        ] {
            for dark in [false, true] {
                XCTAssertEqual(ChatGPTDesktopTheme.preset(name, dark: dark)?.id, id)
            }
        }
        XCTAssertEqual(ChatGPTDesktopTheme.preset("rose-pine", dark: false)?.label, "Rose Pine")
        for (name, id) in [
            ("Nord", "nord"), ("Gavino", "nord"), ("Dracula", "dracula"), ("Tokyo Night", "tokyo-night")
        ] {
            XCTAssertEqual(ChatGPTDesktopTheme.preset(name, dark: true)?.id, id)
            XCTAssertNil(ChatGPTDesktopTheme.preset(name, dark: false))
        }
        XCTAssertNil(ChatGPTDesktopTheme.preset("kanagawa", dark: true))
    }

    func testItermProfileIsStableAndManualEditsArePreserved() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        func job(_ dark: Bool) throws -> AppThemeJob {
            let palette = AppThemeFixtures.palette
            return try AppThemeJob(
                palette: palette, dark: dark,
                targets: [DesktopTerminalProfile.iTermTarget(scheme: palette.scheme(dark: dark))]
            )
        }
        let dark = try job(true)
        let key = try XCTUnwrap(dark.targets.first?.id)
        XCTAssertEqual(engine.run(dark).results[key]?.outcome, .updated)
        let url = try sandbox.policy.destination(for: DesktopTerminalProfile.iTermPath)
        func profile() throws -> [String: Any] {
            let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            return try XCTUnwrap((json["Profiles"] as? [[String: Any]])?.first)
        }
        let first = try profile()
        XCTAssertEqual(first["Name"] as? String, DesktopTerminalProfile.name)
        XCTAssertNotNil(first["Ansi 15 Color"])
        XCTAssertEqual(try engine.run(job(false)).results[key]?.outcome, .updated)
        XCTAssertEqual(try profile()["Guid"] as? String, first["Guid"] as? String)
        try Data("user edit".utf8).write(to: url)
        XCTAssertEqual(engine.run(dark).results[key]?.outcome, .conflict)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "user edit")
    }

    func testAppleTerminalScriptTargetsOnlyTheDesignatedProfile() {
        let colors = DesktopTerminalProfile.appleColors(AppThemeFixtures.palette.dark)
        XCTAssertEqual(Array(colors.prefix(3)), [17 * 257, 17 * 257, 27 * 257])
        XCTAssertEqual(colors.count, 12)
        let script = DesktopTerminalProfile.appleScript(colors: colors, previous: colors)
        XCTAssertTrue(script.contains("if name of current settings of terminalTab is \"OmniWM Desktop\""))
        XCTAssertTrue(script.contains("currentColors is not expected"))
        XCTAssertFalse(script.contains("set default settings"))
        XCTAssertFalse(script.contains("set startup settings"))
    }
}
