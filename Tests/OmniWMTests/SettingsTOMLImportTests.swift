// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class SettingsTOMLImportTests: XCTestCase {
    func testTaggedDefaultsPreserveKnownBindingsAndIDsAndFillNewDefaults() throws {
        let fixture = try fixture(named: "v0.8.0-defaults")
        let result = try convert(fixture.data)
        let defaults = SettingsExport.defaults()

        let hotkeys = try hotkeys(in: fixture.fields)
        XCTAssertFalse(hotkeys.isEmpty)
        let actual = Dictionary(uniqueKeysWithValues: result.export.hotkeyBindings.map { ($0.id, $0.binding) })
        for (id, binding) in hotkeys {
            let importedID = id == "centerColumn" ? "alignColumn.center" : id
            XCTAssertEqual(actual[importedID], binding, id)
        }
        XCTAssertNil(actual["centerColumn"])
        try assertRowIDsPreserved(result.export, fixture.fields)

        let gaps = try fields(fixture.fields["gaps"], "gaps")
        XCTAssertEqual(result.export.gaps.size, try number(gaps["size"], "gaps.size"))
        XCTAssertEqual(result.export.statusBar.enabled, defaults.statusBar.enabled)
        XCTAssertEqual(result.export.focus.clickFocusWithoutScrolling, defaults.focus.clickFocusWithoutScrolling)
        XCTAssertEqual(result.export.workspaceBar.fullWidthIgnoresDock, defaults.workspaceBar.fullWidthIgnoresDock)
        XCTAssertEqual(result.export.gestures.windowMoveSensitivity, defaults.gestures.windowMoveSensitivity)
        XCTAssertTrue(result.report.unknown.isEmpty, result.report.unknown.joined(separator: "\n"))
        XCTAssertTrue(result.report.unresolved.isEmpty)
    }

    func testFinalTOMLDefaultsPreserveAuthoredSettingsAndFillNewDefaults() throws {
        let fixture = try fixture(named: "final-toml-defaults")
        let result = try SettingsTOMLImport.convert(fixture.data, monitorProvider: { [] })
        let imported = try SettingsLuauDocument(result.source).export
        let actual = try SettingsLuauValue.fields(of: imported)
        let defaults = try SettingsLuauValue.fields(of: .defaults())
        var authored = fixture.fields
        authored.removeValue(forKey: "schemaVersion")
        let retired = Self.removeRetiredTableFields(from: &authored)

        XCTAssertTrue(result.report.unknown.isEmpty, result.report.unknown.joined(separator: "\n"))
        XCTAssertFalse(retired.isEmpty, "Expected the final TOML writer to include settings that were later retired.")
        XCTAssertEqual(result.report.retired.count, retired.count, result.report.retired.joined(separator: "\n"))
        assertReport(result.report.retired, includes: retired.map { "\($0) " })

        var projectionReport = TOMLImportReport()
        let expected = try XCTUnwrap(TOMLImport.luauValue(.table(authored), at: "", report: &projectionReport))
        try assertPreservedHotkeyRows(expected["hotkeys"], in: actual["hotkeys"])
        assertImportedValue(expected, in: actual, defaultingTo: defaults, at: "")
    }

    func testLegacyFixturesPreserveCustomSettingsAndRenameHotkeys() throws {
        for name in ["v0.6.2-custom", "v0.6.3-custom", "v0.6.4-custom"] {
            let fixture = try fixture(named: name)
            let result = try convert(fixture.data)
            let export = result.export
            let source = fixture.fields

            try assertRowIDsPreserved(export, source)
            let gaps = try fields(source["gaps"], "gaps")
            let general = try fields(source["general"], "general")
            let rules = try rows(source["appRules"], "appRules")
            let originalRule = try XCTUnwrap(rules.first)
            let rule = try XCTUnwrap(export.appRules.first)
            XCTAssertEqual(export.gaps.size, try number(gaps["size"], "gaps.size"), name)
            XCTAssertEqual(export.defaultLayoutType.rawValue, try string(general["defaultLayoutType"]), name)
            XCTAssertEqual(rule.bundleId, try string(originalRule["bundleId"]), name)
            XCTAssertEqual(rule.titleRegex, try string(originalRule["titleRegex"]), name)
            XCTAssertEqual(rule.assignToWorkspace, try string(originalRule["assignToWorkspace"]), name)
            XCTAssertEqual(rule.minWidth, try number(originalRule["minWidth"], "appRules.minWidth"), name)
            XCTAssertEqual(rule.minHeight, try number(originalRule["minHeight"], "appRules.minHeight"), name)
            try assertLegacyHotkeysPreserved(export, source, report: result.report)
            assertReport(result.report.unknown, includes: ["general.futureSetting", "futureExtension"])
            let hotkeyRows = try rows(source["hotkeys"], "hotkeys")
            if let index = hotkeyRows.firstIndex(where: { $0["futureHotkeySetting"] != nil }) {
                assertReport(result.report.unknown, includes: ["hotkeys[\(index)].futureHotkeySetting"])
            }
            XCTAssertTrue(result.report.unresolved.isEmpty, name)
        }
    }

    func testCanaryReshapesAndReportsNestedRetirementsAndUnknownKeys() throws {
        let fixture = try fixture(named: "schema-5-canary")
        let result = try convert(fixture.data)
        let source = fixture.fields
        let export = result.export

        try assertCanarySettingsPreserved(export, source)
        assertReport(result.report.changed, includes: [
            "niri.defaultContainerPrimarySpan", "gestures.windowGestureSensitivity"
        ])
        let displayRows = try rows(source["monitorNiriOverrides"], "monitorNiriOverrides")
        let monitorIndex = try XCTUnwrap(displayRows.firstIndex { $0["edgePeek"] != nil })
        let theming = try fields(source["appTheming"], "appTheming")
        let themes = try rows(theming["custom"], "appTheming.custom")
        let themeIndex = try XCTUnwrap(themes.firstIndex { $0["reload"] == .string("herdr") })
        let tablePaths = Self.retiredTableFields.flatMap { section, keys in
            keys.map { TOMLImport.path($0, in: section) }
        }
        assertReport(result.report.retired, includes: tablePaths + [
            "monitorNiriOverrides[\(monitorIndex)].edgePeek",
            "appTheming.custom[\(themeIndex)].reload"
        ])
        let ruleRows = try rows(source["appRules"], "appRules")
        let ruleIndex = try XCTUnwrap(ruleRows.firstIndex { $0["future.rule.option"] != nil })
        let unknownPaths = [#"gaps.outer."future.layout""#, #"appRules[\#(ruleIndex)]."future.rule.option""#]
        XCTAssertEqual(result.report.unknown.count, unknownPaths.count)
        assertReport(result.report.unknown, includes: unknownPaths)
        XCTAssertTrue(result.report.unresolved.isEmpty)
    }

    func testVersionTwoKeepsMonitorRoutingRowsInOneArrangement() throws {
        let previousRoutingSchema = 2
        let original = ["Laptop", "External"].enumerated().map { row, name in
            MonitorRoutingSettings(monitorName: name, gridColumn: 0, gridRow: row)
        }
        let section = "monitorRoutingOverrides"
        let extraKey = #""future.routing""#
        let sections = original.map { display in
            """
            [[\(section)]]
            monitorName = "\(display.monitorName)"
            gridColumn = \(display.gridColumn)
            gridRow = \(display.gridRow)
            \(extraKey) = true
            """
        }
        let input = """
        schemaVersion = \(previousRoutingSchema)
        [routing]
        mode = "\(MonitorRoutingMode.custom.rawValue)"
        \(sections.joined(separator: "\n"))
        """
        let result = try convert(Data(input.utf8))
        XCTAssertEqual(result.export.routing.mode, .custom)
        XCTAssertEqual(result.export.routing.arrangements.map(\.monitors), [original])
        assertReport(result.report.changed, includes: [section, "routing.arrangements"])
        assertReport(result.report.unknown, includes: original.indices.map { "\(section)[\($0)].\(extraKey)" })
    }

    func testUnknownKeysKeepTheirTOMLIndexAfterDroppingAnUnsupportedDate() throws {
        let list = "appRules"
        let extraKey = #""future.rule""#
        let authoredRows = ["2026-12-01", "{ bundleId = \"com.example.app\", \(extraKey) = true }"]
        let input = withCurrentSchema("\(list) = [\(authoredRows.joined(separator: ", "))]")
        let result = try convert(input)
        let rowIndex = try XCTUnwrap(authoredRows.firstIndex { $0.contains(extraKey) })
        let dateIndex = try XCTUnwrap(authoredRows.firstIndex { !$0.contains(extraKey) })
        assertReport(result.report.unknown, includes: ["\(list)[\(dateIndex)]", "\(list)[\(rowIndex)].\(extraKey)"])
    }

    func testRejectsMalformedTOMLWithSourceLocation() {
        let malformedHeader = "[gaps"
        XCTAssertThrowsError(try convert(Data(malformedHeader.utf8))) { error in
            XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains("line"), "\(error)")
        }
    }

    func testRejectsSchemaNewerThanTheTaggedFixture() throws {
        let source = try fixture(named: "v0.8.0-defaults").fields
        let key = "schemaVersion"
        guard case let .integer(schema)? = source[key] else {
            return XCTFail("The tagged fixture must declare its schema version")
        }
        let newerSchema = schema + 1
        XCTAssertThrowsError(try convert(Data("\(key) = \(newerSchema)".utf8))) { error in
            XCTAssertTrue(error.localizedDescription.contains(String(newerSchema)), "\(error)")
            XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains("schema"), "\(error)")
        }
    }

    func testRejectsAnInvalidKnownValueWithItsPath() {
        let path = "gaps.size"
        let input = withCurrentSchema("\(path) = \"wide\"")
        XCTAssertThrowsError(try convert(input)) { error in
            XCTAssertTrue(error.localizedDescription.contains(path), "\(error)")
        }
    }

    func testRejectsSettingsThatFailInputValidation() {
        let invalidButton = OverviewInputSettingsValidation.mouseButtons.upperBound + 1
        let input = withCurrentSchema("overview.mouseButton = \(invalidButton)")
        let validationError = OverviewInputSettingsError.unsupportedButton.localizedDescription
        XCTAssertThrowsError(try convert(input)) { error in
            XCTAssertTrue(error.localizedDescription.contains(validationError), "\(error)")
        }
    }

    private func assertCanarySettingsPreserved(
        _ export: SettingsExport,
        _ source: [String: TOMLNode]
    ) throws {
        let niri = try fields(source["niri"], "niri")
        let span = try number(niri["defaultContainerPrimarySpan"], "niri.defaultContainerPrimarySpan")
        XCTAssertEqual(export.niri.defaultContainerPrimarySpan, .custom(span))
        XCTAssertEqual(export.niri.edgePeekPercent, try number(niri["edgePeekPercent"], "niri.edgePeekPercent"))

        let gestures = try fields(source["gestures"], "gestures")
        let sensitivity = try number(gestures["windowGestureSensitivity"], "gestures.windowGestureSensitivity")
        XCTAssertEqual(export.gestures.windowGestureSensitivity, sensitivity)
        XCTAssertEqual(export.gestures.windowMoveSensitivity, SettingsExport.Gestures.defaults().windowMoveSensitivity)

        let display = try XCTUnwrap(export.monitorNiriSettings.first)
        let monitorRows = try rows(source["monitorNiriOverrides"], "monitorNiriOverrides")
        let originalDisplay = try XCTUnwrap(monitorRows.first)
        XCTAssertEqual(display.id.uuidString, try string(originalDisplay["id"]))
        XCTAssertEqual(display.monitorName, try string(originalDisplay["monitorName"]))
        let monitorPeek = try number(originalDisplay["edgePeekPercent"], "monitorNiriOverrides.edgePeekPercent")
        XCTAssertEqual(display.edgePeekPercent, NiriSettings.validatedEdgePeekPercent(monitorPeek))

        let appearance = try fields(source["appearance"], "appearance")
        XCTAssertEqual(appearance["tabRailAppIcons"], .boolean(export.tabRailAppIcons))

        let custom = try XCTUnwrap(export.appTheming.custom.first)
        let appTheming = try fields(source["appTheming"], "appTheming")
        let themes = try rows(appTheming["custom"], "appTheming.custom")
        let originalTheme = try XCTUnwrap(themes.first)
        XCTAssertEqual(custom.id, try string(originalTheme["id"]))
        XCTAssertEqual(custom.name, try string(originalTheme["name"]))
        XCTAssertEqual(custom.template, try string(originalTheme["template"]))
        XCTAssertEqual(custom.output, try string(originalTheme["output"]))
        XCTAssertEqual(originalTheme["enabled"], .boolean(custom.enabled))
        XCTAssertEqual(custom.reload, AppThemeCustomReload.none)
    }

    private func assertLegacyHotkeysPreserved(
        _ export: SettingsExport,
        _ source: [String: TOMLNode],
        report: TOMLImportReport
    ) throws {
        let original = try hotkeys(in: source)
        let converted = Dictionary(uniqueKeysWithValues: export.hotkeyBindings.map { ($0.id, $0.binding) })
        let mappings = [
            ("assignFocusedWindowToScratchpad", "assignFocusedWindowToScratchpad.1"),
            ("toggleScratchpadWindow", "toggleScratchpad.1"),
            ("setContainerPrimarySpan.decrease10Percent", "resizeContainerPrimarySpan.shrink"),
            ("setWindowPrimarySpan.decrease10Percent", "resizeWindowPrimarySpan.shrink")
        ]
        for (old, new) in mappings {
            let expected = try XCTUnwrap(original[old] ?? original[new], old)
            XCTAssertEqual(converted[new], expected, new)
            XCTAssertNil(converted[old], old)
            if original[old] != nil {
                assertReport(report.changed, includes: [old, new])
            }
        }
        let retired = ["consumeOrExpelWindowLeft", "consumeOrExpelWindowRight"].filter { original[$0] != nil }
        assertReport(report.retired, includes: retired)
        for id in retired {
            XCTAssertNil(converted[id])
        }
        let resizeID = "setWindowPrimarySpan.decrease10Percent"
        XCTAssertTrue(try XCTUnwrap(original[resizeID], resizeID).isUnassigned)
        XCTAssertEqual(converted["alignColumn.center"], try XCTUnwrap(original["centerColumn"]))
        XCTAssertNil(converted["centerColumn"])
        let unchanged = "swapSplit"
        XCTAssertEqual(converted[unchanged], try XCTUnwrap(original[unchanged], unchanged))
    }

    private func assertRowIDsPreserved(_ export: SettingsExport, _ source: [String: TOMLNode]) throws {
        let workspaces = try rows(source["workspaces"], "workspaces")
        XCTAssertEqual(
            export.workspaceConfigurations.map { $0.id.uuidString },
            try workspaces.map { try string($0["id"]).uppercased() }
        )
        let rules = try rows(source["appRules"], "appRules")
        XCTAssertEqual(export.appRules.map { $0.id.uuidString }, try rules.map { try string($0["id"]).uppercased() })
    }

    private func assertReport(
        _ entries: [String],
        includes paths: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for path in paths {
            XCTAssertTrue(
                entries.contains { $0.contains(path) },
                "Missing \(path) in \(entries)",
                file: file,
                line: line
            )
        }
    }

    private func convert(_ data: Data) throws -> (export: SettingsExport, report: TOMLImportReport) {
        let result = try SettingsTOMLImport.convert(data, monitorProvider: { [] })
        return try (SettingsLuauDocument(result.source).export, result.report)
    }

    private func withCurrentSchema(_ fields: String) -> Data {
        Data("schemaVersion = \(SettingsTOMLMigration.currentSchemaVersion)\n\(fields)".utf8)
    }

    private func fixture(named name: String) throws -> (data: Data, fields: [String: TOMLNode]) {
        let directory = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/Settings")
        let data = try Data(contentsOf: directory.appendingPathComponent("\(name).toml"))
        return try (data, TOMLImport.table(data))
    }

    private func hotkeys(in source: [String: TOMLNode]) throws -> [String: HotkeyTrigger] {
        let entries = try rows(source["hotkeys"], "hotkeys").map { row in
            let id = try string(row["id"])
            let spelling = try string(row["binding"])
            let binding = try XCTUnwrap(HotkeyTrigger.fromHumanReadable(spelling), id)
            return (id, binding)
        }
        return Dictionary(uniqueKeysWithValues: entries)
    }

    private func fields(_ node: TOMLNode?, _ path: String) throws -> [String: TOMLNode] {
        guard case let .table(fields)? = node else {
            XCTFail("Expected a TOML table at \(path)")
            throw CocoaError(.fileReadCorruptFile)
        }
        return fields
    }

    private func rows(_ node: TOMLNode?, _ path: String) throws -> [[String: TOMLNode]] {
        guard case let .array(rows)? = node else {
            XCTFail("Expected a TOML array at \(path)")
            throw CocoaError(.fileReadCorruptFile)
        }
        return try rows.enumerated().map { try fields($0.element, "\(path)[\($0.offset)]") }
    }

    private func string(_ node: TOMLNode?) throws -> String {
        guard case let .string(value)? = node else {
            XCTFail("Expected a TOML string, got \(String(describing: node))")
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }
}

extension SettingsTOMLImportTests {
    private func number(_ node: TOMLNode?, _ path: String) throws -> Double {
        switch node {
        case let .float(value)?: return value
        case let .integer(value)?: return Double(value)
        default:
            XCTFail("Expected a TOML number at \(path)")
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private static let retiredTableFields = [
        ("appearance", ["mode"]),
        ("gestures", [
            "mouseMoveModifierKey", "mouseResizeModifierKey", "resizePreviewStyle",
            "adoptNativeResize", "adoptNativeMoveAcrossDisplays"
        ]),
        ("niri", ["macOSFusion", "macOSFusionModifier", "naturalWindowDrag", "naturalWindowDragModifier", "edgePeek"]),
        ("commandPalette", ["modifier"]),
        ("appTheming", ["herdr"])
    ]

    private static func removeRetiredTableFields(from authored: inout [String: TOMLNode]) -> [String] {
        var retired: [String] = []
        for (section, keys) in retiredTableFields {
            guard case var .table(fields)? = authored[section] else { continue }
            for key in keys where fields.removeValue(forKey: key) != nil {
                retired.append(TOMLImport.path(key, in: section))
            }
            authored[section] = .table(fields)
        }
        return retired
    }

    private func assertPreservedHotkeyRows(_ expected: SettingsLuauValue?, in actual: SettingsLuauValue?) throws {
        guard case let .list(expectedRows)? = expected, case let .list(actualRows)? = actual else {
            return XCTFail("Expected lists of hotkey rows.")
        }
        let byID = Dictionary(grouping: actualRows) { $0["id"] }
        for var row in expectedRows {
            if row["id"] == .string("centerColumn") {
                row.set(.string("alignColumn.center"), at: ["id"][...])
            }
            let id = try XCTUnwrap(row["id"])
            let matches = byID[id] ?? []
            XCTAssertEqual(matches.count, 1, id.literal())
            assertImportedValue(row, in: matches.first, at: "hotkeys[\(id.literal())]")
        }
    }

    private func assertImportedValue(
        _ expected: SettingsLuauValue, in actual: SettingsLuauValue?, defaultingTo defaults: SettingsLuauValue? = nil,
        at path: String
    ) {
        switch (expected, actual) {
        case let (.record(expectedFields), .record(actualFields)?):
            let defaultFields: [String: SettingsLuauValue] =
                if case let .record(fields)? = defaults { fields } else { [:] }
            let keys = Set(expectedFields.keys).union(defaultFields.keys).sorted()
            for key in keys where !path.isEmpty || key != "hotkeys" {
                guard let value = expectedFields[key] ?? defaultFields[key] else { continue }
                assertImportedValue(
                    value, in: actualFields[key], defaultingTo: defaultFields[key], at: TOMLImport.path(key, in: path)
                )
            }
        case let (.list(expectedRows), .list(actualRows)?):
            XCTAssertEqual(actualRows.count, expectedRows.count, path)
            for (index, rows) in zip(expectedRows, actualRows).enumerated() {
                assertImportedValue(rows.0, in: rows.1, at: "\(path)[\(index)]")
            }
        case let (.number(expectedNumber), .integer(actualNumber)?):
            XCTAssertEqual(Int64(exactly: expectedNumber), actualNumber, path)
        case let (.integer(expectedNumber), .number(actualNumber)?):
            XCTAssertEqual(Int64(exactly: actualNumber), expectedNumber, path)
        default:
            XCTAssertEqual(actual, expected, path)
        }
    }
}
