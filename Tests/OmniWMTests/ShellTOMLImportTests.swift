// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class ShellTOMLImportTests: XCTestCase {
    private var shellDirectory: URL!

    override func setUpWithError() throws {
        shellDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShellTOMLImportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shellDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: shellDirectory)
    }

    func testReleasedStyleFilesConvertToTheirReviewedLuau() throws {
        let resources = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/TOMLImport")
        for style in ["nocturne", "lake"] {
            let toml = try Data(contentsOf: resources.appendingPathComponent("\(style)-shell.toml"))
            let reviewed = try ShellLuauDocument.load(at: resources.appendingPathComponent("\(style)-shell.luau"))

            let converted = try ShellTOMLImport.convert(toml, shellDirectory: shellDirectory)

            XCTAssertEqual(try ShellLuauDocument(converted.source).value, reviewed.value, style)
        }
    }

    func testUserFileKeepsProfilesLanesWidgetOptionsBarAndWeather() throws {
        let profile = "default"
        let leading = ["omniwm", "workspaces"]
        let trailing = ["volume", "clock"]
        let priority = ["clock", "omniwm"]
        let height = 36
        let step = 5
        let city = "Toronto"
        let toml = """
        profile = "\(profile)"

        [weather]
        city = "\(city)"

        [profiles.\(profile)]
        leading = [\(leading.map { "\"\($0)\"" }.joined(separator: ", "))]
        center = []
        trailing = [\(trailing.map { "\"\($0)\"" }.joined(separator: ", "))]
        priority = [\(priority.map { "\"\($0)\"" }.joined(separator: ", "))]

        [profiles.\(profile).widgets.volume]
        step = \(step)

        [profiles.\(profile).workspaceBar]
        height = \(height)
        """

        _ = ShellDefaults.sync(into: shellDirectory)
        let converted = try ShellTOMLImport.convert(Data(toml.utf8), shellDirectory: shellDirectory)
        try converted.source.write(to: shellDirectory.appendingPathComponent("shell.luau"))
        var problems: [String] = []
        let config = try XCTUnwrap(ShellConfig.load(shellDirectory: shellDirectory, problems: &problems))

        XCTAssertEqual(problems, [])
        XCTAssertEqual(converted.report, TOMLImportReport())
        XCTAssertEqual(config.profile, profile)
        XCTAssertEqual(config.leading, leading)
        XCTAssertEqual(config.center, [])
        XCTAssertEqual(config.trailing, trailing)
        XCTAssertEqual(config.priority, priority)
        XCTAssertTrue(config.barLayoutCustomized)
        XCTAssertEqual(config.barOverride?.settings.height, Double(height))
        XCTAssertNotNil(config.widgetSettings["volume"])
        guard case let .city(name)? = config.weather?.place else { return XCTFail("Expected the weather city") }
        XCTAssertEqual(name, city)
    }

    func testReportsWhatTheLoaderRejectsAndTOMLOnlyPackages() throws {
        let unknownKey = "notASetting"
        let missingTheme = "no-such-palette"
        let otherProfile = "uninstalled"
        let missingWidget = "no-such-widget"
        let bundledWidget = "clock"
        let toml = """
        \(unknownKey) = true

        [profiles.default]
        theme = "\(missingTheme)"
        leading = ["\(missingWidget)", "\(bundledWidget)"]
        trailing = ["\(missingWidget)"]

        [profiles.\(otherProfile)]
        theme = "\(missingTheme)"
        """
        let style = "old-style"
        let oldTheme = "old-theme"
        let widget = "old-widget"
        try write("style.toml", in: style)
        try write("\(oldTheme).toml", in: "themes")
        try write("\(ShellWallpaperPalette.themeName).toml", in: "themes")
        try write("converted.toml", in: "themes")
        try write("converted.luau", in: "themes")
        try write("component.toml", in: "widgets/\(widget)")
        try write("component.toml", in: "widgets/converted")
        try write(ShellComponentCatalog.manifestName, in: "widgets/converted")

        let report = try ShellTOMLImport.convert(Data(toml.utf8), shellDirectory: shellDirectory).report

        XCTAssertTrue(report.unresolved.contains { $0.contains(unknownKey) })
        XCTAssertTrue(report.unresolved.contains { $0.contains(missingTheme) && !$0.hasPrefix("Profile ") })
        XCTAssertTrue(report.unresolved.contains { $0.hasPrefix("Profile \(otherProfile): ") })
        XCTAssertFalse(report.unresolved.contains { $0.contains("no profile folder") && !$0.hasPrefix("Profile ") })
        for name in [style, oldTheme, widget, missingWidget] {
            XCTAssertEqual(report.unresolved.filter { $0.contains(name) }.count, 1, name)
        }
        XCTAssertFalse(report.unresolved.contains { $0.contains("widget \(bundledWidget) ") })
        for name in [ShellWallpaperPalette.themeName, "converted"] {
            XCTAssertFalse(report.unresolved.contains { $0.contains(" \(name) ") }, name)
        }
    }

    func testMalformedTOMLNamesItsLine() {
        XCTAssertThrowsError(try ShellTOMLImport.convert(Data("profile = ".utf8), shellDirectory: shellDirectory)) {
            XCTAssertTrue($0.localizedDescription.localizedCaseInsensitiveContains("line"), "\($0)")
        }
    }

    private func write(_ file: String, in folder: String) throws {
        let directory = shellDirectory.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent(file))
    }
}
