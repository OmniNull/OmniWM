// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testUndoLeavesAnotherWidgetAloneEvenWhenItsEditArrivesDuringTheSave() async throws {
        let fixture = try await fixture()
        let editor = BarEditor(desktop: fixture.editor)
        let widget = "clock", other = "weather", key = "date"
        let original = fixture.editor.values(for: widget)[key]
        let value = ShellComponentValue.bool(original != .bool(true))
        try await fixture.configuration.setWidgetValue(value, widget: widget, key: key)
        await fixture.editor.reload()
        let shell = fixture.shell, profile = editor.style
        let path = ShellProfiles.key("widgets", of: profile) + [other, "label"]
        let outside = SettingsLuauValue.string("Another change")
        fixture.configuration.onSave = { _ in
            do { _ = try ShellProfiles.setNodes([(path, outside)], in: shell) }
            catch { XCTFail(error.localizedDescription) }
        }
        editor.resetOptions(of: widget)
        await editor.flush()
        fixture.configuration.onSave = nil
        XCTAssertEqual(try document(fixture)["profiles"]?[profile]?["widgets"]?[other]?["label"], outside)
        XCTAssertNotNil(editor.undo.name)
        XCTAssertEqual(fixture.editor.values(for: widget)[key], original)
        editor.undo.undo()
        await editor.flush()
        XCTAssertEqual(fixture.editor.values(for: widget)[key], value)
        XCTAssertEqual(try document(fixture)["profiles"]?[profile]?["widgets"]?[other]?["label"], outside)
    }

    func testUndoChecksTheFileWhenTheEditorStillShowsAnOldValue() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor, undo = SettingsUndo()
        await editor.reset("workspaceBar", name: "Reset", undo: undo) { editor.barOverride }
        let path = ShellProfiles.key("workspaceBar", of: editor.selectedStyle) + ["height"]
        let external = try SettingsLuauValue.encoding(editor.settings.workspaceBar.height + 1)
        _ = try ShellProfiles.setNodes([(path, external)], in: fixture.shell)
        let changed = try source(fixture)
        undo.undo()
        await editor.saves.flush()
        XCTAssertEqual(try source(fixture), changed)
        XCTAssertNotNil(editor.problem)
    }

    func testQueuedUndoSkipsAnEditMadeAfterTheKeypress() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor, undo = SettingsUndo()
        var earlier = false, later = false
        undo.perform("Earlier", capture: { .capture({ earlier }, restore: { earlier = $0 }) }, { earlier = true })
        await editor.reset("workspaceBar", name: "Reset", undo: undo) { editor.barOverride }
        XCTAssertEqual(undo.name, "Reset")
        undo.undo()
        undo.undo()
        undo.perform("Later", capture: { .capture({ later }, restore: { later = $0 }) }, { later = true })
        await editor.saves.flush()
        XCTAssertFalse(earlier)
        XCTAssertTrue(later)
        XCTAssertEqual(undo.name, "Later")
    }

    func testUndoingAStyleSwitchRestoresTheFormulaThatSelectedIt() async throws {
        let fixture = try await fixture()
        let file = fixture.shell.appendingPathComponent("shell.luau")
        let style = fixture.editor.selectedStyle
        let original = Data("""
        local function chosen() return "\(style)" end
        return { profile = chosen() }
        """.utf8)
        try original.write(to: file)
        try await fixture.configuration.refresh()
        await fixture.editor.follow()
        fixture.configuration.writer = ShellIslandConfigWriter(shellDirectory: fixture.shell, confirm: { question in
            XCTAssertTrue(question.message.contains("chosen()"))
            return true
        }, reloadReady: {})
        let editor = BarEditor(desktop: fixture.editor)
        editor.use("nocturne")
        await editor.flush()
        XCTAssertEqual(editor.style, "nocturne")
        editor.undo.undo()
        await editor.flush()
        XCTAssertEqual(editor.style, style)
        XCTAssertEqual(try source(fixture), original)
    }

    func testTwoUndosAcrossAStyleSwitchRestoreThePreviousStyleAndItsOrder() async throws {
        let fixture = try await fixture()
        let editor = BarEditor(desktop: fixture.editor)
        let style = editor.style, order = editor.order
        let widget = try XCTUnwrap(order[.trailing].first)
        editor.remove(widget)
        await editor.flush()
        editor.use("nocturne")
        await editor.flush()
        XCTAssertEqual(editor.style, "nocturne")
        editor.undo.undo()
        editor.undo.undo()
        await editor.flush()
        XCTAssertEqual(editor.style, style)
        XCTAssertEqual(editor.order, order)
        XCTAssertNil(editor.undo.current)
    }

    func testConsecutiveSavesCaptureTheStateWhenEachSaveStarts() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let original = try XCTUnwrap(editor.barOverride?.settings.height)
        let changed = original + 1
        for height in [changed, original] {
            editor.change("Height", undo: undo, state: { editor.barOverride?.settings.height }, {
                try await fixture.configuration.set(height, key: "height", profile: editor.selectedStyle)
            })
        }
        await editor.saves.flush()
        XCTAssertEqual(editor.barOverride?.settings.height, original)
        undo.undo()
        await editor.saves.flush()
        XCTAssertEqual(editor.barOverride?.settings.height, changed)
        undo.undo()
        await editor.saves.flush()
        XCTAssertEqual(editor.barOverride?.settings.height, original)
    }
}
