// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class DesktopLatticeThemeTests: XCTestCase {
    private let settingsPath = String(DesktopLatticeTheme.settingsPath.dropFirst(2))

    func testSwitchingPalettesSelectsNewThemeWithoutChangingOtherSettings() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let initial = #"{"version":1,"themePreference":"dark","appearance":{"accent":"teal","theme":""},"future":[1,true]}"#
        try sandbox.write(initial, to: settingsPath)

        let paletteA = AppThemeFixtures.palette
        let paletteB = AppThemeFixtures.shifted("#234567")
        let (a, scoped) = try DesktopLatticeTheme.plan(palette: paletteA, engine: engine)
        let (b, _) = try DesktopLatticeTheme.plan(palette: paletteB, engine: engine)
        let aFile = try XCTUnwrap(a.outputs.first).path
        let bFile = try XCTUnwrap(b.outputs.first).path
        XCTAssertNotEqual(aFile, bFile)
        var job = AppThemeJob(palette: paletteA, dark: false, targets: [a])
        let conflict = scoped.run(job).results[a.id]
        XCTAssertEqual(conflict?.outcome, .conflict)
        XCTAssertEqual(conflict?.conflictPaths, [DesktopLatticeTheme.settingsPath])
        XCTAssertEqual(sandbox.read(settingsPath), initial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: aFile))

        job.takeOver[sandbox.path(settingsPath).path] = AppThemeFileWriter.digest(initial)
        let approved = scoped.run(job)
        XCTAssertEqual(approved.results[a.id]?.outcome, .updated)
        let backup = try XCTUnwrap(approved.backups.first)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), initial)

        let aJSON = try decode(String(contentsOfFile: aFile, encoding: .utf8))
        let aID = try XCTUnwrap(aJSON["id"] as? String)
        XCTAssertTrue(aFile.hasSuffix("/\(aID).json"))
        XCTAssertEqual(aJSON["schema"] as? Int, 1)
        let variants = try XCTUnwrap(aJSON["variants"] as? [[String: Any]])
        XCTAssertEqual(variants.compactMap { $0["appearance"] as? String }, ["light", "dark"])
        XCTAssertEqual(variants.compactMap { ($0["colors"] as? [String: String])?["editor"] }, ["#eff1f5", "#11111b"])
        XCTAssertNotNil((variants[0]["syntax"] as? [String: String])?["citation"])
        XCTAssertEqual((variants[1]["terminal"] as? [String: String])?.count, 16)
        XCTAssertEqual(
            sandbox.read(settingsPath),
            initial.replacingOccurrences(of: #""theme":"""#, with: "\"theme\":\"\(aID)\"")
        )

        let newAppearance = AppThemeJob(palette: paletteA, dark: true, targets: [a])
        XCTAssertEqual(scoped.run(newAppearance).results[a.id]?.outcome, .unchanged)
        let second = AppThemeJob(palette: paletteB, dark: true, targets: [b])
        XCTAssertEqual(scoped.run(second).results[b.id]?.outcome, .updated)
        let bJSON = try decode(String(contentsOfFile: bFile, encoding: .utf8))
        let bID = try XCTUnwrap(bJSON["id"] as? String)
        XCTAssertEqual(try selectedTheme(in: sandbox), bID)
        XCTAssertEqual(scoped.run(newAppearance).results[a.id]?.outcome, .updated)
        XCTAssertEqual(try selectedTheme(in: sandbox), aID)
    }

    func testReviewIsNeededAgainIfTheSelectionChangesOrTheApprovedFileIsStale() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let palette = AppThemeFixtures.palette
        let (target, scoped) = try DesktopLatticeTheme.plan(palette: palette, engine: engine)
        var job = AppThemeJob(palette: palette, dark: false, targets: [target])
        XCTAssertEqual(scoped.run(job).results[target.id]?.outcome, .updated)
        let custom = #"{"appearance":{"theme":"app.lattice.nord"}}"#
        try sandbox.write(custom, to: settingsPath)
        XCTAssertEqual(scoped.run(job).results[target.id]?.outcome, .conflict)
        job.takeOver[sandbox.path(settingsPath).path] = AppThemeFileWriter.digest(custom)
        let edited = #"{"appearance":{"theme":"app.lattice.nord","accent":"teal"}}"#
        try sandbox.write(edited, to: settingsPath)
        let stale = scoped.run(job)
        XCTAssertEqual(stale.results[target.id]?.outcome, .conflict)
        XCTAssertEqual(stale.reviewAgain, [target.id])
        XCTAssertEqual(sandbox.read(settingsPath), edited)
    }

    func testExistingSettingsWithoutThemeStillRequireReviewAndUnsafeSettingsAreNotWritten() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let palette = AppThemeFixtures.palette
        let (target, scoped) = try DesktopLatticeTheme.plan(palette: palette, engine: engine)
        let theme = try XCTUnwrap(target.outputs.first).path
        let job = AppThemeJob(palette: palette, dark: false, targets: [target])
        try sandbox.write(#"{"appearance":{"accent":"teal"}}"#, to: settingsPath)
        XCTAssertEqual(scoped.run(job).results[target.id]?.outcome, .conflict)
        for invalid in [
            #"{"version":2}"#, #"{"version":true}"#, #"{"appearance":false}"#,
            #"{"appearance":{"theme":"","theme":""}}"#,
            #"{"other":[1,]}"#, #"{"appearance": /* comment */ {}}"#
        ] {
            try sandbox.write(invalid, to: settingsPath)
            XCTAssertEqual(scoped.run(job).results[target.id]?.outcome, .failed, invalid)
            XCTAssertEqual(sandbox.read(settingsPath), invalid)
            XCTAssertFalse(FileManager.default.fileExists(atPath: theme))
        }
    }

    func testSettingsSymlinkIsNotFollowed() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let palette = AppThemeFixtures.palette
        let unrelated = ".config/unrelated.json"
        try sandbox.write("{}", to: unrelated)
        let selection = sandbox.path(settingsPath)
        try FileManager.default.createDirectory(
            at: selection.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: selection, withDestinationURL: sandbox.path(unrelated))
        let (target, scoped) = try DesktopLatticeTheme.plan(palette: palette, engine: engine)
        let job = AppThemeJob(palette: palette, dark: false, targets: [target])
        XCTAssertEqual(scoped.run(job).results[target.id]?.outcome, .failed)
        XCTAssertEqual(sandbox.read(unrelated), "{}")
    }

    func testRollbackKeepsThemeFileWhenAConcurrentSaveRetainsItsSelection() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let palette = AppThemeFixtures.palette
        let (target, scoped) = try DesktopLatticeTheme.plan(palette: palette, engine: engine)
        let themeFile = try XCTUnwrap(target.outputs.first).path
        let settings = try XCTUnwrap(target.outputs.last).path
        let directory = URL(fileURLWithPath: settings).deletingLastPathComponent()
        let lastOutput = directory.appendingPathComponent("last.json")
        let independent = directory.appendingPathComponent("independent.json")
        let outputs = [AppThemeOutput(path: independent.path, template: .text("{}"))]
            + target.outputs
            + [AppThemeOutput(path: lastOutput.path, template: .text("{}"))]
        let extendedTarget = AppThemeTarget(id: target.id, name: target.name, outputs: outputs, reload: nil)
        var writer = scoped
        writer.willReplace = { url in
            guard url == lastOutput else { return }
            let settingsURL = URL(fileURLWithPath: settings)
            if let data = try? Data(contentsOf: settingsURL),
               var current = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            {
                current["unrelated"] = "concurrent edit"
                try? JSONSerialization.data(withJSONObject: current).write(to: settingsURL, options: .atomic)
            }
            try? Data("external output".utf8).write(to: url)
        }
        let job = AppThemeJob(palette: palette, dark: false, targets: [extendedTarget])
        XCTAssertEqual(writer.run(job).results[target.id]?.outcome, .conflict)
        let selected = try selectedTheme(in: sandbox)
        XCTAssertTrue(themeFile.hasSuffix("/\(selected).json"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: themeFile))
        XCTAssertFalse(FileManager.default.fileExists(atPath: independent.path))
        XCTAssertEqual(try decode(XCTUnwrap(sandbox.read(settingsPath)))["unrelated"] as? String, "concurrent edit")
    }

    func testThemeWriteDoesNotFollowAParentReplacedAfterValidation() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let palette = AppThemeFixtures.palette
        let engine = sandbox.engine(AppThemeFakeEnvironment())
        let (target, scoped) = try DesktopLatticeTheme.plan(palette: palette, engine: engine)
        let output = URL(fileURLWithPath: try XCTUnwrap(target.outputs.first).path)
        let themes = output.deletingLastPathComponent()
        let moved = themes.deletingLastPathComponent().appendingPathComponent("previous-themes")
        let outside = sandbox.path("outside-lattice")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        var writer = scoped
        writer.replacementCheckpoint = { url, checkpoint in
            guard url.path == output.path, checkpoint == .beforeRename else { return }
            do {
                try FileManager.default.moveItem(at: themes, to: moved)
                try FileManager.default.createSymbolicLink(at: themes, withDestinationURL: outside)
            } catch { XCTFail("Could not replace the test directory: \(error)") }
        }
        let report = writer.run(AppThemeJob(palette: palette, dark: false, targets: [target]))
        XCTAssertEqual(report.results[target.id]?.outcome, .conflict)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
    }

    func testUsesTheNativeBundleIdentifierRatherThanTheDataFolderName() {
        XCTAssertEqual(DesktopThemeApp.lattice.bundleID, "app.leo1oel.researchwriter")
        XCTAssertEqual(
            DesktopLatticeTheme.settingsPath,
            "~/Library/Application Support/app.leo1oel.lattice/settings.json"
        )
    }

    func testEnabledSettingRoundTripsAndVersionCheckRequiresNativeLattice() throws {
        var old = try JSONDecoder().decode(SettingsExport.AppTheming.self, from: Data("{}".utf8))
        XCTAssertFalse(old.lattice.enabled)
        old[keyPath: DesktopThemeApp.lattice.setting].enabled = true
        let encoded = try JSONEncoder().encode(old)
        XCTAssertTrue(try JSONDecoder().decode(SettingsExport.AppTheming.self, from: encoded).lattice.enabled)
        XCTAssertFalse(DesktopLatticeTheme.supportsLiveReload(executable: "lattice", version: "0.33.0"))
        XCTAssertFalse(DesktopLatticeTheme.supportsLiveReload(executable: "lattice-gpui", version: "0.32.9"))
        XCTAssertTrue(DesktopLatticeTheme.supportsLiveReload(executable: "lattice-gpui", version: "0.33.0"))
        XCTAssertTrue(DesktopLatticeTheme.supportsLiveReload(executable: "lattice-gpui", version: "1.0.0"))
    }

    private func selectedTheme(in sandbox: AppThemeSandbox) throws -> String {
        let settings = try decode(XCTUnwrap(sandbox.read(settingsPath)))
        return try XCTUnwrap((settings["appearance"] as? [String: Any])?["theme"] as? String)
    }

    private func decode(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }
}
