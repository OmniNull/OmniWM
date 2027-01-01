// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class AppRuleFormulaEditTests: XCTestCase {
    func testDecliningAFormulaEditKeepsTheOriginalRuleEditable() throws {
        let root = TestTemporaryDirectory.makeProcessScoped(prefix: "RuleFormula")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let storage = SettingsFilePersistence(directory: root, startWatching: false, deferSaves: false)
        let rule = AppRule(bundleId: "org.example.Reader", layout: .tile)
        let source = """
        local layout = 'tile'
        return {appRules = {{id = '\(rule.id)', bundleId = '\(rule.bundleId)', layout = layout}}}
        """
        try Data(source.utf8).write(to: storage.fileURL)
        let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: root))
        storage.confirmation.canPresent = { true }
        let controller = WMController(
            settings: settings, clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics"),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        defer { controller.layoutRefreshController.resetState() }
        let context = SettingsControlContext(settings: settings, controller: controller, undo: SettingsUndo())
        XCTAssertEqual(settings.appRules, [rule])
        let editor = AppRuleEdit(rule: rule)
        let draft = editor.binding(in: context)
        draft.wrappedValue.layoutAction = .float
        let first = try XCTUnwrap(storage.confirmation.question)
        storage.confirmation.answer(first.id, replace: false)
        XCTAssertEqual(settings.appRules, [rule])
        XCTAssertEqual(editor.saved, rule)
        XCTAssertEqual(editor.draft.layoutAction, .tile)
        XCTAssertNil(context.undo.current)

        draft.wrappedValue.layoutAction = .float
        let second = try XCTUnwrap(storage.confirmation.question)
        storage.confirmation.answer(second.id, replace: true)
        var expected = rule
        expected.layout = .float
        XCTAssertEqual(settings.appRules, [expected])
    }

    func testCanRepairTwoInvalidSettingsInOneSavedRule() throws {
        let fixture = SettingsControlFixture(prefix: "RuleRepairs")
        defer { fixture.close() }
        let invalid = AppRule(
            bundleId: "org.example.Reader", titleRegex: "[", layout: .float,
            scratchpad: ScratchpadIndex.range.upperBound + 1
        )
        var export = SettingsExport.defaults()
        export.appRules = [invalid]
        let loaded = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(export))
        fixture.settings.appRules = loaded.appRules
        XCTAssertEqual(fixture.settings.appRules, [invalid])
        let editor = AppRuleEdit(rule: invalid)
        let draft = editor.binding(in: fixture.context())
        var expected = invalid
        expected.scratchpad = ScratchpadIndex.range.lowerBound
        draft.wrappedValue.scratchpad = ScratchpadIndex.range.lowerBound
        XCTAssertNotNil(editor.message)
        XCTAssertEqual(fixture.settings.appRules, [invalid])
        XCTAssertNil(fixture.undo.current)
        let pattern = "^Report"
        expected.titleRegex = pattern
        draft.wrappedValue.titleRegex = pattern
        XCTAssertNil(editor.message)
        XCTAssertEqual(fixture.settings.appRules, [expected])
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [invalid])
    }
}
