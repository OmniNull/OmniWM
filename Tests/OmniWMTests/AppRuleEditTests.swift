// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class AppRuleEditTests: XCTestCase {
    let bundle = "com.example.Reader"

    func testNewRuleNeedsBothAnIdentifierAndAnActionAndStaysOneRow() throws {
        let fixture = SettingsControlFixture(prefix: "NewAppRule")
        defer { fixture.close() }
        fixture.settings.appRules = []
        let editor = AppRuleEdit()
        let draft = editor.binding(in: fixture.context())
        draft.wrappedValue.layoutAction = .float
        draft.wrappedValue.axRoleEnabled = true
        draft.wrappedValue.axRole = kAXWindowRole as String
        XCTAssertTrue(fixture.settings.appRules.isEmpty)
        XCTAssertNil(editor.selection)
        XCTAssertNil(fixture.undo.current)

        draft.wrappedValue.bundleId = bundle
        let expected = AppRule(id: editor.draft.id, bundleId: bundle, axRole: kAXWindowRole as String, layout: .float)
        XCTAssertEqual(fixture.settings.appRules, [expected])
        XCTAssertEqual(fixture.controller.windowRuleEngine.compiledUserRules.map(\.rule), [expected])
        XCTAssertEqual(editor.selection, .rule(expected.id))
        draft.wrappedValue.layoutAction = .tile
        var changed = expected
        changed.layout = .tile
        XCTAssertEqual(fixture.settings.appRules, [changed])
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [expected])
        fixture.undo.undo()
        XCTAssertTrue(fixture.settings.appRules.isEmpty)
        XCTAssertTrue(fixture.controller.windowRuleEngine.compiledUserRules.isEmpty)
        XCTAssertNil(fixture.undo.current)
    }

    func testTitleOnlyRuleAndInvalidPattern() {
        let fixture = SettingsControlFixture(prefix: "AppRulePattern")
        defer { fixture.close() }
        let original = fixture.settings.appRules
        let editor = AppRuleEdit()
        let draft = editor.binding(in: fixture.context())
        draft.wrappedValue.titleMatcherMode = .regex
        draft.wrappedValue.titleRegex = "^Documentation"
        XCTAssertEqual(fixture.settings.appRules, original)
        draft.wrappedValue.exemptFromInactiveDimming = true
        let rule = AppRule(
            id: editor.draft.id,
            bundleId: "",
            titleRegex: "^Documentation",
            exemptFromInactiveDimming: true
        )
        XCTAssertEqual(fixture.settings.appRules, original + [rule])
        let broken = "["
        draft.wrappedValue.titleRegex = broken
        XCTAssertEqual(editor.message, AppRuleDraftValidation.titleRegexError(for: broken))
        XCTAssertNotNil(editor.message)
        XCTAssertEqual(fixture.settings.appRules, original + [rule])
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, original)
    }

    func testTypingOnlyCommitsOnReturnOrLeavingTheFieldAndRejectsInvalidPatterns() throws {
        let fixture = SettingsControlFixture(prefix: "AppRuleTyping")
        defer { fixture.close() }
        let rule = AppRule(bundleId: bundle, titleRegex: "Guide", layout: .tile)
        fixture.settings.appRules = [rule]
        let editor = AppRuleEdit(rule: rule)
        let draft = editor.binding(in: fixture.context())
        let host = SettingsControlHost(AppRuleMatcherEditor(draft: draft, row: rule.id.uuidString))
        defer { host.close() }
        let field = try XCTUnwrap(host.numberFields.first)
        let first = "^Manual"
        try host.type(first, into: field)
        XCTAssertEqual(fixture.settings.appRules, [rule])
        let input = try XCTUnwrap(field.currentEditor() as? NSTextView)
        input.insertNewline(nil)
        host.view.layoutSubtreeIfNeeded()
        var expected = rule
        expected.titleRegex = first
        XCTAssertEqual(fixture.settings.appRules, [expected])
        let broken = "["
        try host.type(broken, into: field)
        host.finishTyping()
        XCTAssertEqual(fixture.settings.appRules, [expected])
        XCTAssertEqual(field.stringValue, broken)
        let last = "Reference$"
        try host.type(last, into: field)
        XCTAssertEqual(fixture.settings.appRules, [expected])
        host.finishTyping()
        expected.titleRegex = last
        XCTAssertEqual(fixture.settings.appRules, [expected])
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules.first?.titleRegex, first)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [rule])
    }

    func testScratchpadReplacesWorkspaceAndTileInOneStep() throws {
        let fixture = SettingsControlFixture(prefix: "AppRuleScratchpad")
        defer { fixture.close() }
        let workspace = try XCTUnwrap(fixture.settings.workspaces.configurations.first?.name)
        let slot = try XCTUnwrap(ScratchpadIndex.range.first)
        let rule = AppRule(
            bundleId: bundle,
            layout: .tile,
            assignToWorkspace: workspace,
            assignToWorkspaceForAllWindows: true
        )
        fixture.settings.appRules = [rule]
        let editor = AppRuleEdit(rule: rule)
        editor.update(AppRuleDestination.scratchpad(slot).applying(to: editor.draft), in: fixture.context())
        let expected = AppRule(id: rule.id, bundleId: bundle, layout: .float, scratchpad: slot)
        XCTAssertEqual(fixture.settings.appRules, [expected])
        XCTAssertNil(editor.draft.scratchpadError)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [rule])
        XCTAssertNil(fixture.undo.current)
    }

    func testEditingCannotOverwriteAReplacementOrResurrectADeletedRule() {
        let fixture = SettingsControlFixture(prefix: "AppRuleStale")
        defer { fixture.close() }
        let rule = AppRule(bundleId: bundle, layout: .tile)
        fixture.settings.appRules = [rule]
        let draft = AppRuleEdit(rule: rule).binding(in: fixture.context())
        draft.wrappedValue.layoutAction = .float
        let replacement = AppRule(id: rule.id, bundleId: bundle, layout: .float, borderPlacement: .above)
        fixture.settings.appRules = [replacement]
        draft.wrappedValue.bundleId = "com.example.Other"
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [replacement])
        fixture.settings.appRules = []
        draft.wrappedValue.layoutAction = .tile
        XCTAssertTrue(fixture.settings.appRules.isEmpty)
    }

    func testRuleOrderDeleteAndUndoPreserveTheEntireRow() {
        let fixture = SettingsControlFixture(prefix: "AppRuleOrder")
        defer { fixture.close() }
        let one = AppRule(bundleId: bundle, layout: .tile, minWidth: 720)
        let two = AppRule(bundleId: bundle, layout: .float, borderPlacement: .below)
        let original = [one, two]
        fixture.settings.appRules = original
        let context = fixture.context()
        context.moveRules(from: IndexSet(integer: original.startIndex), to: original.endIndex)
        XCTAssertEqual(fixture.settings.appRules, [two, one])
        context.removeRule(two.id)
        XCTAssertEqual(fixture.settings.appRules, [one])
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [two, one])
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, original)
    }

    func testScriptCollisionCannotWriteAndItemLinksPreferTheConfiguredRule() {
        let fixture = SettingsControlFixture(prefix: "AppRuleScript")
        defer { fixture.close() }
        let rule = AppRule(bundleId: bundle, layout: .tile)
        let script = ConfigScriptRule(
            rule: AppRule(id: rule.id, bundleId: bundle, layout: .float),
            source: "init.luau",
            line: 1
        )
        fixture.settings.appRules = [rule]
        let editor = AppRuleEdit(rule: script.rule, script: script)
        let item = rule.id.uuidString
        XCTAssertEqual(AppRuleSelection.target(item, rules: [rule], scripts: [script]), .rule(rule.id))
        XCTAssertEqual(AppRuleSelection.target(item, rules: [], scripts: [script]), .script(rule.id))
        XCTAssertEqual(editor.selection, .script(rule.id))
        editor.binding(in: fixture.context()).wrappedValue.borderPlacement = .above
        XCTAssertEqual(fixture.settings.appRules, [rule])
        XCTAssertEqual(editor.saved, script.rule)
        XCTAssertNil(fixture.undo.current)
    }

    func testSwitchingRulesFinishesTheOriginalTextFieldOnly() throws {
        let fixture = SettingsControlFixture(prefix: "SwitchAppRule")
        defer { fixture.close() }
        let first = AppRule(bundleId: bundle, titleSubstring: "Docs", layout: .tile)
        let second = AppRule(bundleId: bundle, titleSubstring: "Notes", layout: .float)
        let before = [first, second]
        fixture.settings.appRules = before
        func field(for rule: AppRule) -> some View {
            AppRuleMatcherEditor(
                draft: AppRuleEdit(rule: rule).binding(in: fixture.context()), row: rule.id.uuidString
            ).id(rule.id)
        }
        let host = SettingsControlHost(field(for: first))
        defer { host.close() }
        let newTitle = "Handbook"
        try host.type(newTitle, into: XCTUnwrap(host.numberFields.first))
        XCTAssertEqual(fixture.settings.appRules, before)
        host.view.rootView = AnyView(field(for: second))
        host.view.layoutSubtreeIfNeeded()
        var expected = first
        expected.titleSubstring = newTitle
        XCTAssertEqual(fixture.settings.appRules, [expected, second])
        XCTAssertEqual(host.numberFields.first?.stringValue, second.titleSubstring)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, before)
        XCTAssertNil(fixture.undo.current)
    }

    func testEmptyConditionDoesNotAddAnAppWideRule() {
        let fixture = SettingsControlFixture(prefix: "EmptyRuleCondition")
        defer { fixture.close() }
        let before = fixture.settings.appRules
        let draft = AppRuleEdit(new: AppRuleDraft(bundleId: bundle)).binding(in: fixture.context())
        draft.wrappedValue.titleMatcherMode = .regex
        draft.wrappedValue.layoutAction = .tile
        draft.wrappedValue.titleRegex = "["
        XCTAssertEqual(fixture.settings.appRules, before)
        XCTAssertNil(fixture.undo.current)
        let pattern = "Document.*"
        draft.wrappedValue.titleRegex = pattern
        let targeted = AppRule(id: draft.wrappedValue.id, bundleId: bundle, titleRegex: pattern, layout: .tile)
        XCTAssertEqual(fixture.settings.appRules, before + [targeted])
        draft.wrappedValue.layoutAction = .auto
        var inactive = targeted
        inactive.layout = nil
        XCTAssertEqual(fixture.settings.appRules, before + [inactive])
        XCTAssertFalse(fixture.controller.windowRuleEngine.compiledUserRules.contains { $0.rule.id == inactive.id })
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, before + [targeted])
    }

    func testPinnedLayoutCannotTileAScratchpadOrUndoOverANewDestination() throws {
        let fixture = SettingsControlFixture(prefix: "PinnedRuleDestination")
        defer { fixture.close() }
        let rule = AppRule(bundleId: bundle, layout: .tile)
        fixture.settings.appRules = [rule]
        let context = fixture.context()
        context.choose(.float, in: context.layoutOfRule(rule.id))
        let slot = try XCTUnwrap(ScratchpadIndex.range.first)
        let next = AppRule(id: rule.id, bundleId: bundle, layout: .float, scratchpad: slot)
        fixture.settings.appRules = [next]
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [next])
        context.choose(.tile, in: context.layoutOfRule(rule.id))
        XCTAssertEqual(fixture.settings.appRules, [next])
        XCTAssertNil(fixture.undo.current)
    }
}
