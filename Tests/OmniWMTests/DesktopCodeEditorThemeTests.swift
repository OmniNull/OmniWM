// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class DesktopCodeEditorThemeTests: XCTestCase {
    func testPaletteSwitchPreservesJSONCommentsAndUnrelatedSettings() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let settingsPath = try XCTUnwrap(DesktopThemeApp.vsCode.editorSettingsPath)
        let path = String(settingsPath.dropFirst(2))
        let existing = #"""
        {
            // Keep my editor and theme preferences.
            "workbench.colorTheme": "Dark Modern",
            "editor.fontSize": 15,
            "example.url": "https://example.test/{file}",
            "workbench.colorCustomizations": {
                /* My theme-specific colors */
                "[Dark Modern]": { "minimap.background": "#333333" },
            },
            "editor.semanticTokenColorCustomizations": {
                "rules": { "namespace": "#cabbed" },
            },
        }
        """#
        let byteOrderMark = Data([0xEF, 0xBB, 0xBF])
        let file = sandbox.path(path)
        try sandbox.write("\u{FEFF}" + existing, to: path)

        func apply(dark: Bool) throws -> AppThemeResult.Outcome? {
            let palette = AppThemeFixtures.palette
            let target = try DesktopCodeEditorTheme.target(
                app: .vsCode, path: settingsPath, scheme: palette.scheme(dark: dark)
            )
            let job = AppThemeJob(palette: palette, dark: dark, targets: [target])
            return engine.run(job).results[target.id]?.outcome
        }

        XCTAssertEqual(try apply(dark: true), .updated)
        XCTAssertTrue(try Data(contentsOf: file).starts(with: byteOrderMark))
        let dark = try XCTUnwrap(sandbox.read(path))
        let darkSettings = try decode(dark)
        XCTAssertEqual(darkSettings["workbench.colorTheme"] as? String, "Dark Modern")
        let darkColors = try XCTUnwrap(darkSettings["workbench.colorCustomizations"] as? [String: Any])
        XCTAssertEqual(darkColors["editor.background"] as? String, "#11111b")
        XCTAssertEqual(darkColors["[Dark Modern]"] as? [String: String], ["minimap.background": "#333333"])
        XCTAssertEqual(try apply(dark: true), .unchanged)
        XCTAssertEqual(sandbox.read(path), dark)

        try sandbox.write(
            "\u{FEFF}" + dark.replacingOccurrences(of: #""editor.fontSize": 15"#, with: #""editor.fontSize": 18"#),
            to: path
        )
        XCTAssertEqual(try apply(dark: false), .updated)
        XCTAssertTrue(try Data(contentsOf: file).starts(with: byteOrderMark))
        let light = try XCTUnwrap(sandbox.read(path))
        let lightSettings = try decode(light)
        let lightColors = try XCTUnwrap(lightSettings["workbench.colorCustomizations"] as? [String: Any])
        XCTAssertEqual(lightColors["editor.background"] as? String, "#eff1f5")
        let darkSyntax = try XCTUnwrap(darkSettings["editor.tokenColorCustomizations"] as? [String: String])
        let lightSyntax = try XCTUnwrap(lightSettings["editor.tokenColorCustomizations"] as? [String: String])
        XCTAssertNotEqual(lightSyntax["keywords"], darkSyntax["keywords"])
        let semantic = try XCTUnwrap(lightSettings["editor.semanticTokenColorCustomizations"] as? [String: Any])
        XCTAssertEqual((semantic["rules"] as? [String: String])?["namespace"], "#cabbed")
        XCTAssertTrue(light.contains("// Keep my editor and theme preferences."))
        XCTAssertTrue(light.contains("/* My theme-specific colors */"))
        XCTAssertTrue(light.contains(#""editor.fontSize": 18"#))
        XCTAssertTrue(light.contains(#""example.url": "https://example.test/{file}""#))
    }

    func testEditorsShareThePaletteAndUseSeparateSettingsFiles() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let palette = AppThemeFixtures.palette
        let root = "Library/Application Support/"
        let paths: [(DesktopThemeApp, String)] = [
            (.vsCode, root + "Code/User/settings.json"),
            (.cursor, root + "Cursor/User/settings.json"),
            (.antigravity, root + "Antigravity IDE/User/settings.json")
        ]
        let targets = try paths.map { app, path in
            let settingsPath = try XCTUnwrap(app.editorSettingsPath)
            XCTAssertEqual(settingsPath, "~/" + path)
            try sandbox.write("{\"editor.fontSize\": \(path.count)}", to: path)
            return try DesktopCodeEditorTheme.target(app: app, path: settingsPath, scheme: palette.dark)
        }
        XCTAssertEqual(Set(targets.map(\.id)).count, paths.count)
        let job = AppThemeJob(palette: palette, dark: true, targets: targets)
        let report = engine.run(job)
        for (target, entry) in zip(targets, paths) {
            let path = entry.1
            XCTAssertEqual(report.results[target.id]?.outcome, .updated)
            let source = try XCTUnwrap(sandbox.read(path))
            let settings = try decode(source)
            let colors = try XCTUnwrap(settings["workbench.colorCustomizations"] as? [String: String])
            XCTAssertEqual(colors["editor.background"], "#11111b")
            XCTAssertEqual(settings["editor.fontSize"] as? Int, path.count)
        }
    }

    func testExistingColorsRequireReviewAndBackupBeforeReplacement() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let settingsPath = try XCTUnwrap(DesktopThemeApp.vsCode.editorSettingsPath)
        let path = String(settingsPath.dropFirst(2))
        let existing = ##"{"workbench.colorCustomizations":{"editor.background":"#123456"}}"##
        try sandbox.write(existing, to: path)
        let palette = AppThemeFixtures.palette
        let target = try DesktopCodeEditorTheme.target(app: .vsCode, path: settingsPath, scheme: palette.dark)
        var job = AppThemeJob(palette: palette, dark: true, targets: [target])
        XCTAssertEqual(engine.run(job).results[target.id]?.outcome, .conflict)
        XCTAssertEqual(sandbox.read(path), existing)

        let url = try engine.policy.destination(for: settingsPath)
        job.takeOver[url.path] = AppThemeFileWriter.digest(existing)
        let reviewed = try engine.render(XCTUnwrap(target.outputs.first), job: job)
        job.reviewedOutputs[url.path] = AppThemeFileWriter.digest(reviewed.after)
        let shifted = try DesktopCodeEditorTheme.target(app: .vsCode, path: settingsPath, scheme: palette.light)
        let changedOutput = AppThemeJob(
            palette: palette, dark: false, targets: [shifted], takeOver: job.takeOver,
            reviewedOutputs: job.reviewedOutputs
        )
        XCTAssertEqual(engine.run(changedOutput).results[target.id]?.outcome, .conflict)
        XCTAssertEqual(sandbox.read(path), existing)
        let report = engine.run(job)
        XCTAssertEqual(report.results[target.id]?.outcome, .updated)
        let backup = try XCTUnwrap(report.backups.first)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), existing)
    }

    func testMalformedAndAmbiguousSettingsAreRejected() throws {
        let update = ##"{"workbench.colorCustomizations":{"editor.background":"#123456"}}"##
        for invalid in [
            #"{"workbench.colorCustomizations": ["#,
            ##"{"workbench.colorCustomizations":{"editor.background":"#111111","editor.background":"#222222"}}"##
        ] {
            XCTAssertThrowsError(try AppThemeJSONSettings(existing: invalid, changes: update, path: "settings.json"))
        }
    }

    private func decode(_ source: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(source.utf8), options: .json5Allowed) as? [String: Any])
    }
}
