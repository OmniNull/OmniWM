// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    private func context(_ editor: ShellDesktopEditor) -> SettingsControlContext {
        SettingsControlContext(settings: editor.settings, controller: editor.controller, undo: SettingsUndo())
    }

    private func calculatedFixture() async throws -> (fixture: Fixture, original: Data) {
        let fixture = try await drawerFixture()
        let original = Data("""
        local function yes() return true end -- keeps my own rule
        local size = 40
        return {
            profile = "celestial",
            profiles = {
                celestial = {
                    workspaceBar = { height = size + 2, transparentBackground = not yes() },
                    drawer = {
                        tools = { edge = "right", widgets = { "clock", "weather" }, hover = yes() },
                    },
                    widgets = { clock = { date = yes() } },
                },
            },
        }
        """.utf8)
        try original.write(to: fixture.shell.appendingPathComponent("shell.luau"))
        try await fixture.configuration.refresh()
        await fixture.editor.follow()
        fixture.configuration.writer = ShellIslandConfigWriter(
            shellDirectory: fixture.shell, confirm: { _ in true }, reloadReady: {}
        )
        return (fixture, original)
    }

    func testUndoOfASingleControlPutsItsFormulaBack() async throws {
        let (fixture, original) = try await calculatedFixture()
        let editor = fixture.editor, context = context(editor)
        let hover = { editor.drawerField("hover", of: "tools", \.hover) }
        let date = { editor.option("date", ShellComponentOption(kind: .boolean, title: "Date"), of: "clock") }
        XCTAssertEqual(hover().value, true)
        XCTAssertEqual(date().value, .bool(true))
        context.choose(false, in: hover())
        await editor.flush()
        XCTAssertEqual(hover().value, false)
        context.choose(.bool(false), in: date())
        await editor.flush()
        XCTAssertEqual(date().value, .bool(false))
        XCTAssertNotEqual(try source(fixture), original)
        context.undo.undo()
        context.undo.undo()
        await editor.flush()
        XCTAssertNil(editor.problem)
        XCTAssertEqual(try source(fixture), original)
        XCTAssertNil(context.undo.current)
    }

    func testUndoOfADragPutsTheFormulaBackThatWasThereBeforeIt() async throws {
        let (fixture, original) = try await calculatedFixture()
        let editor = fixture.editor, context = context(editor)
        let height = {
            editor.field(
                read: { editor.pending(editor.barTarget("height")) ?? editor.barOverride?.settings.height ?? 0 },
                write: { editor.set($0, key: "height") }
            )
        }
        let start = height().value
        context.begin(height())
        for step in 1 ... 3 {
            context.change(height()) { height().write(start + Double(step)) }
            await editor.flush()
        }
        context.undo.end()
        XCTAssertEqual(height().value, start + 3)
        context.undo.undo()
        await editor.flush()
        XCTAssertEqual(height().value, start)
        XCTAssertEqual(try source(fixture), original)
        XCTAssertNil(context.undo.current)
    }

    func testReturningToTheStartingHeightStillLetsUndoRestoreItsFormula() async throws {
        let (fixture, original) = try await calculatedFixture()
        let editor = fixture.editor, context = context(editor)
        editor.controller.workspaceBarManager.sharedDesktopEditor = editor
        let key = SettingsControlKey.barThickness
        guard case let .number(field, range, _) = context.control(key).value(of: key) else {
            return XCTFail("Expected a bar thickness slider")
        }
        context.begin(field)
        for height in [field.value + range.step, field.value] {
            context.change(field) { field.write(height) }
            await editor.flush()
        }
        context.undo.end()
        XCTAssertEqual(field.read(), field.value)
        XCTAssertNotEqual(try source(fixture), original)
        XCTAssertNotNil(context.undo.current)
        context.undo.undo()
        await editor.flush()
        XCTAssertEqual(try source(fixture), original)
        XCTAssertNil(context.undo.current)
    }

    func testOneChoiceThatWritesTwoValuesIsOneExactStepBack() async throws {
        let (fixture, original) = try await calculatedFixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let keys = ["transparentBackground", "solidBlackBackground"]
        let shown = {
            let saved = editor.barOverride?.settings
            return zip(keys, [saved?.transparentBackground, saved?.solidBlackBackground])
                .map { editor.pending(editor.barTarget($0), as: Bool.self) ?? $1 }
        }
        let before = shown()
        undo.perform("Background", capture: { editor.recorded(shown) }, {
            editor.set(true, key: keys[0])
            editor.set(true, key: keys[1])
        })
        await editor.flush()
        XCTAssertEqual(shown(), [true, true])
        undo.undo()
        await editor.flush()
        XCTAssertEqual(shown(), before)
        XCTAssertEqual(try source(fixture), original)
    }

    func testAConflictCannotRestoreOnlyHalfTheBackgroundChoice() async throws {
        let (fixture, _) = try await calculatedFixture()
        let editor = fixture.editor, style = editor.selectedStyle
        let step = ShellUndoStep()
        try await editor.saves.write(step) {
            try await fixture.configuration.set(true, key: "transparentBackground", profile: style)
            try await fixture.configuration.set(true, key: "solidBlackBackground", profile: style)
        }
        try await fixture.configuration.set(false, key: "showLabels", profile: style)
        let beforeUndo = try source(fixture)
        do {
            try await editor.saves.takeBack(step)
            XCTFail("Replacing a formula requires the matching file")
        } catch is SettingsLuauError {}
        XCTAssertEqual(try source(fixture), beforeUndo)
    }

    func testUndoOfADisplayDragKeepsAnInterveningEditToTheSameList() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, context = context(editor)
        editor.controller.workspaceBarManager.sharedDesktopEditor = editor
        let monitor = try XCTUnwrap(editor.monitors.first)
        let key = SettingsControlKey.barThickness
        let own = context.targeting(.connected(monitor)).control(key)
        guard case let .number(height, range, _) = own.value(of: key) else {
            return XCTFail("Expected a bar thickness slider")
        }
        own.begin(height)
        own.choose(height.value + range.step, in: height)
        await editor.flush()
        try await fixture.configuration.updateMonitor(monitor, profile: editor.selectedStyle) { $0.showLabels = false }
        await editor.reload()
        own.choose(height.read() + range.step, in: height)
        await editor.flush()
        own.undo.end()
        XCTAssertNotNil(own.undo.current)
        XCTAssertEqual(editor.monitorSettings(for: monitor).showLabels, false)
        own.undo.undo()
        await editor.flush()
        XCTAssertEqual(editor.monitorSettings(for: monitor).showLabels, false)
    }

    func testUndoFollowsQuickChangesOneByOne() async throws {
        let (fixture, original) = try await calculatedFixture()
        let editor = fixture.editor, context = context(editor)
        let hover = { editor.drawerField("hover", of: "tools", \.hover) }
        for value in [false, true, false] { context.choose(value, in: hover()) }
        await editor.flush()
        for expected in [true, false, true] {
            context.undo.undo()
            await editor.flush()
            XCTAssertEqual(hover().value, expected)
        }
        XCTAssertNil(editor.problem)
        XCTAssertNil(context.undo.current)
        XCTAssertEqual(try source(fixture), original)
    }

    func testUndoKeepsANewerEditOfTheFile() async throws {
        let (fixture, _) = try await calculatedFixture()
        let editor = fixture.editor, context = context(editor)
        context.choose(37, in: editor.drawerField("reach", of: "tools") { Double($0.reach) })
        await editor.flush()
        let path = ShellProfiles.key("widgets", of: editor.selectedStyle) + ["weather", "label"]
        _ = try ShellProfiles.setNodes([(path, .string("Mine"))], in: fixture.shell)
        context.undo.undo()
        await editor.flush()
        let profile = try document(fixture)["profiles"]?[editor.selectedStyle]
        XCTAssertEqual(profile?["widgets"]?["weather"]?["label"], .string("Mine"))
        XCTAssertNil(profile?["drawer"]?["tools"]?["reach"])
    }
}
