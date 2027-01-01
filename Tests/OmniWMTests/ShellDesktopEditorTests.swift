// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class ShellDesktopEditorTests: XCTestCase {
    func testEditsWriteOnlyTheStyleInUse() async throws {
        let fixture = try await fixture()
        let before = try others(than: "lake", in: fixture)
        fixture.editor.set(58, key: "height")
        await fixture.saves.wait(1)
        fixture.editor.setWidget(.bool(false), widget: "clock", key: "date")
        await fixture.saves.wait(2)
        fixture.editor.setWallpaperScheme(.vibrant)
        let drained = await fixture.editor.writes.drain()
        XCTAssertTrue(drained)
        let selected = try await fixture.configuration.previewConfig(profile: "lake")
        XCTAssertEqual(selected.barOverride?.settings.height, 58)
        XCTAssertEqual(ShellWidgetSettingsModel.values(widget: "clock", config: selected)["date"], .bool(false))
        XCTAssertEqual(selected.wallpaperScheme, .vibrant)
        XCTAssertEqual(try others(than: "lake", in: fixture), before)
    }

    func testFollowFinishesTheOpenSaveInItsOwnStyleBeforeItShowsTheNextOne() async throws {
        let fixture = try await fixture()
        let held = HeldWrite()
        fixture.editor.writes.submit(51, for: fixture.editor.barTarget("height"), write: held.write)
        await held.entered.wait(1)
        _ = try await fixture.configuration.selectProfile("nocturne")
        let entered = Events()
        let follow = Task {
            entered.record()
            await fixture.editor.follow()
        }
        await entered.wait(1)
        XCTAssertEqual(fixture.editor.selectedStyle, "lake")
        held.finish()
        await follow.value
        XCTAssertEqual(fixture.editor.selectedStyle, "nocturne")
        XCTAssertEqual(fixture.editor.snapshot?.config.profile, "nocturne")
    }

    func testABarResetWaitsForTheOpenSavesAndCanBeUndone() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor, undo = SettingsUndo(), override = editor.barOverride
        let gate = Gate()
        let writer = ShellIslandConfigWriter(shellDirectory: fixture.shell, reloadReady: {})
        fixture.configuration.writer = writer
        let held = Task { try await writer.perform { _ in gate.block() } }
        await gate.wait()
        defer { gate.finish() }
        editor.set(51, key: "height")
        await waitForSaving(fixture.configuration)
        editor.set(62, key: "height")
        let reset = Task {
            await editor.reset("workspaceBar", name: "Take Back Settings", undo: undo) { editor.barOverride }
        }
        XCTAssertEqual(editor.pending(editor.barTarget("height"), as: Int?.self) ?? nil, 62)
        XCTAssertEqual(fixture.saves.count, 0)
        gate.finish()
        try await held.value
        await reset.value
        XCTAssertEqual(fixture.saves.count, 3)
        XCTAssertNil(try document(fixture)["profiles"]?["lake"]?["workspaceBar"])
        XCTAssertNotEqual(editor.barOverride, override)
        undo.undo()
        await editor.saves.flush()
        XCTAssertEqual(editor.barOverride?.settings.height, 62)
    }

    func testAFailedSaveStaysListedUntilItWorksOrIsLeft() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor
        let file = fixture.shell.appendingPathComponent("shell.luau")
        let original = try Data(contentsOf: file)
        try Data("[invalid".utf8).write(to: file)
        editor.set(51, key: "height")
        editor.set(3, key: "xOffset")
        let drained = await editor.writes.drain()
        XCTAssertFalse(drained)
        try original.write(to: file)
        XCTAssertNotNil(editor.writes.failure(for: editor.barTarget("height")))
        editor.writes.retry(editor.barTarget("height"))
        editor.writes.discard(editor.barTarget("xOffset"))
        let retried = await editor.writes.drain()
        XCTAssertTrue(retried)
        XCTAssertTrue(editor.writes.failures.isEmpty)
        XCTAssertEqual(editor.barOverride?.settings.height, 51)
        XCTAssertNotEqual(editor.barOverride?.settings.xOffset, 3)
    }
}

extension ShellDesktopEditorTests {
    func testASaveIsNamedLikeItsRowOnThePage() async throws {
        let editor = try await fixture().editor
        let lead = try XCTUnwrap(editor.componentDescriptor("agenda")?.options["leadMinutes"]).title
        let monitor = display()
        editor.refreshMonitors([monitor])
        for (target, title) in [
            (editor.barTarget("height"), "Lake · \(SettingsControlKey.barThickness.title)"),
            (
                editor.displayTarget(monitor, key: "autoHide"),
                "Lake · \(monitor.name) · \(SettingsControlKey.barAutoHide.title)"
            ),
            (editor.widgetTarget("clock", key: "date"), "Lake · Clock · Show date"),
            (editor.componentTarget("agenda", key: "leadMinutes"), "Lake · Agenda · \(lead)"),
            (editor.barTarget("height", table: "island"), "Lake · Island · Tallest"),
            (editor.drawerTarget("tools", key: "edge"), "Lake · Tools · Where it comes from")
        ] {
            XCTAssertEqual(ShellDesktopWriteTitle.title(target, editor: editor), title)
        }
    }

    func testClearingAnInheritedDisplayOverrideKeepsTheStyleFile() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor
        let file = fixture.shell.appendingPathComponent("lake/shell.luau")
        let package = Data("""
        local function offset() return 7 end
        return { monitorBarOverrides = {
            { id = '\(UUID())', monitorName = 'Package Panel', yOffset = offset() },
        } }
        """.utf8)
        try package.write(to: file)
        try await fixture.configuration.refresh()
        await editor.reload()
        editor.refreshMonitors([])
        let display = try XCTUnwrap(editor.displayChoices.first)
        let row = try XCTUnwrap(display.settings(in: editor.barOverride?.monitorOverrides ?? []))
        XCTAssertEqual(row.yOffset, 7)

        try await fixture.configuration.resetSavedMonitor(row, key: "yOffset", profile: editor.selectedStyle)
        await editor.reload()
        XCTAssertTrue(editor.displayChoices.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), package)
        XCTAssertEqual(try document(fixture)["profiles"]?["lake"]?["monitorBarOverrides"], .record([:]))
    }

    func testContinuousWritesPublishTheSnapshotBeforeTheirPendingValuesDisappear() async throws {
        let fixture = try await fixture()
        fixture.editor.set(59, key: "height")
        let barDrained = await fixture.editor.writes.drain()
        XCTAssertTrue(barDrained)
        XCTAssertEqual(fixture.editor.barSettings.resolved(for: display()).height, 59)
        XCTAssertEqual(fixture.editor.snapshot?.config.barOverride?.settings.height, 59)
        XCTAssertNil(fixture.editor.pending(fixture.editor.barTarget("height"), as: Int?.self) ?? nil)

        fixture.editor.setWidget(.bool(false), widget: "clock", key: "date")
        let widgetDrained = await fixture.editor.writes.drain()
        XCTAssertTrue(widgetDrained)
        XCTAssertEqual(fixture.editor.values(for: "clock")["date"], .bool(false))
        XCTAssertNil(fixture.editor.pending(
            fixture.editor.widgetTarget("clock", key: "date"),
            as: ShellComponentValue.self
        ))

        let monitor = display()
        fixture.editor.setDisplay(monitor, key: "height", value: 53) { $0.height = $1 }
        let displayDrained = await fixture.editor.writes.drain()
        XCTAssertTrue(displayDrained)
        XCTAssertEqual(fixture.editor.monitorSettings(for: monitor).height, 53)
        XCTAssertNil(fixture.editor.pending(fixture.editor.displayTarget(monitor, key: "height"), as: Int.self))
    }

    func testASecondShaderSliderKeepsTheFirstDrainedSliderValue() async throws {
        let fixture = try await fixture(style: "matrix")
        let original = try XCTUnwrap(fixture.editor.snapshot?.config.barShader).values
        fixture.editor.setShaderValue(0.61, at: 0)
        let firstDrained = await fixture.editor.writes.drain()
        XCTAssertTrue(firstDrained)
        XCTAssertEqual(fixture.editor.snapshot?.config.barShader?.values[0], Float(0.61))
        fixture.editor.setShaderValue(7, at: 2)
        let secondDrained = await fixture.editor.writes.drain()
        XCTAssertTrue(secondDrained)
        let current = try XCTUnwrap(fixture.editor.snapshot?.config.barShader).values
        XCTAssertEqual(current[0], Float(0.61))
        XCTAssertEqual(current[1], original[1])
        XCTAssertEqual(current[2], 7)
        XCTAssertEqual(current[3], original[3])
        let stored = try await fixture.configuration.previewConfig(profile: "matrix")
        XCTAssertEqual(stored.barShader?.values, current)
    }

    func testACancelledReloadReportsNoProblem() async throws {
        let fixture = try await fixture()
        try await fixture.configuration.set(55, key: "height", profile: "lake")
        let reload = Task { await fixture.editor.reload() }
        reload.cancel()
        await reload.value
        XCTAssertNil(fixture.editor.problem)
        await fixture.editor.reload()
        XCTAssertEqual(fixture.editor.barSettings.resolved(for: display()).height, 55)
        XCTAssertNil(fixture.editor.problem)
    }
}
