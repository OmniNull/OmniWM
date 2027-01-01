// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    private var draftSource: Data {
        Data("""
        local function chosen() return "default" end
        return {
            profile = chosen(),
            profiles = {
                default = { leading = { "apple-menu" }, center = { "clock" }, trailing = { "volume" } },
                lake = { leading = { "workspaces" }, center = { "media" }, trailing = { "battery", "clock" } },
            },
        }
        """.utf8)
    }

    private func draftFixture(confirm: @escaping ShellIslandConfigWriter.Confirmation) async throws -> Fixture {
        let local = try await fixture(style: ShellDefaults.profile)
        try draftSource.write(to: local.shell.appending(path: "shell.luau"))
        try await local.configuration.refresh()
        await local.editor.follow()
        local.configuration.writer = ShellIslandConfigWriter(
            shellDirectory: local.shell, confirm: confirm, reloadReady: {}
        )
        return local
    }

    func testBarDraftChangesTheChosenBarWithOneUndoAndRedo() async throws {
        let local = try await draftFixture { _ in true }
        let editor = BarEditor(desktop: local.editor)
        let title = "Use Lake and two widgets"
        let additions = ["weather", "bluetooth"]
        let expected = additions + ["battery", "clock"]
        var saves: [String] = []
        local.configuration.onSave = { saves.append($0.profile) }
        let applied = await editor.use("lake", adding: additions, named: title)
        XCTAssertTrue(applied, local.editor.problem ?? "")
        XCTAssertEqual(saves, ["default", "lake"])
        XCTAssertEqual(editor.style, "lake")
        XCTAssertEqual(local.editor.selectedStyle, "lake")
        XCTAssertEqual(editor.order[.trailing], expected)
        XCTAssertEqual(editor.order[.center], ["media"])
        XCTAssertEqual(editor.undo.name, title)
        XCTAssertFalse(editor.canRedo)
        editor.undo.undo()
        await editor.flush()
        XCTAssertEqual(try source(local), draftSource)
        XCTAssertEqual(editor.style, "default")
        XCTAssertEqual(editor.order[.trailing], ["volume"])
        XCTAssertNil(editor.undo.name)
        XCTAssertTrue(editor.canRedo)
        let redone = await editor.redo()
        XCTAssertTrue(redone, local.editor.problem ?? "")
        XCTAssertEqual(editor.style, "lake")
        XCTAssertEqual(editor.order[.trailing], expected)
        XCTAssertEqual(editor.undo.name, title)
        XCTAssertFalse(editor.canRedo)
        editor.undo.undo()
        await editor.flush()
        XCTAssertEqual(try source(local), draftSource)
        XCTAssertNil(editor.undo.name)
    }

    func testBarDraftKeepsExistingPositionsAndAddsEachNewWidgetOnce() async throws {
        let local = try await draftFixture { _ in
            XCTFail("No style change")
            return false
        }
        let editor = BarEditor(desktop: local.editor)
        let widgets = ["volume", "weather", "clock", "weather", "bluetooth", "apple-menu"]
        let applied = await editor.use(nil, adding: widgets, named: "Add widgets")
        XCTAssertTrue(applied, local.editor.problem ?? "")
        XCTAssertEqual(editor.style, "default")
        XCTAssertEqual(editor.order[.leading], ["apple-menu"])
        XCTAssertEqual(editor.order[.center], ["clock"])
        XCTAssertEqual(editor.order[.trailing], ["weather", "bluetooth", "volume"])
        let again = await editor.use(nil, adding: widgets, named: "Already on the bar")
        XCTAssertTrue(again)
        XCTAssertEqual(editor.undo.name, "Add widgets")
        editor.undo.undo()
        await editor.flush()
        XCTAssertNil(editor.undo.name)
        XCTAssertEqual(try source(local), draftSource)
        editor.remove("clock")
        await editor.flush()
        XCTAssertFalse(editor.canRedo)
        let stale = await editor.redo()
        XCTAssertFalse(stale)
        XCTAssertEqual(editor.order[.trailing], ["volume"])
    }

    func testBarDraftDecliningTheStyleFormulaRestoresTheWholeLayout() async throws {
        let asked = Events()
        let local = try await draftFixture { question in
            let current = try ShellLuauFixture.table(at: question.url)
            XCTAssertEqual(current["profiles"]?["lake"]?["trailing"], .list([
                .string("weather"), .string("battery"), .string("clock")
            ]))
            XCTAssertTrue(question.message.contains("chosen()"))
            asked.record()
            return false
        }
        let editor = BarEditor(desktop: local.editor)
        let applied = await editor.use("lake", adding: ["weather"], named: "Use Lake")
        XCTAssertFalse(applied)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(try source(local), draftSource)
        XCTAssertEqual(editor.style, "default")
        XCTAssertNil(editor.undo.name)
        XCTAssertNil(editor.desktop.problem)
    }

    func testBarDraftASelectionFailureRollsBackAndReportsTheError() async throws {
        let failure = ShellStyleInstaller.Failure("Cannot save the selected style.")
        let local = try await draftFixture { _ in throw failure }
        let editor = BarEditor(desktop: local.editor)
        let applied = await editor.use("lake", adding: ["weather"], named: "Use Lake")
        XCTAssertFalse(applied)
        XCTAssertEqual(try source(local), draftSource)
        XCTAssertEqual(editor.style, "default")
        XCTAssertNil(editor.undo.name)
        XCTAssertEqual(editor.desktop.problem, failure.localizedDescription)
    }

    func testBarDraftCancellationAfterWritingTheLayoutSkipsSelectionAndRestoresIt() async throws {
        let local = try await draftFixture { _ in
            XCTFail("The save was cancelled")
            return false
        }
        let editor = BarEditor(desktop: local.editor)
        let apply = Task { await editor.use("lake", adding: ["weather"], named: "Use Lake") }
        local.configuration.onSave = { [weak configuration = local.configuration] _ in
            configuration?.onSave = nil
            apply.cancel()
        }
        let applied = await apply.value
        XCTAssertFalse(applied)
        XCTAssertEqual(try source(local), draftSource)
        XCTAssertEqual(editor.style, "default")
        XCTAssertNil(editor.undo.name)
        XCTAssertFalse(editor.canRedo)
    }

    func testBarDraftRefusesAnUnavailableWidgetBeforeChangingTheStyle() async throws {
        let local = try await draftFixture { _ in
            XCTFail("No selection should be saved")
            return false
        }
        let editor = BarEditor(desktop: local.editor)
        let missing = "unavailable-clock"
        let applied = await editor.use("lake", adding: ["weather", missing], named: "Use Lake")
        XCTAssertFalse(applied)
        XCTAssertTrue(try XCTUnwrap(editor.desktop.problem).contains(missing))
        XCTAssertEqual(try source(local), draftSource)
        XCTAssertEqual(editor.style, "default")
        XCTAssertNil(editor.undo.name)
    }
}
