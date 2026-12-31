// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testIslandWidgetsUndoToTheExactFile() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let before = try source(fixture), others = try others(than: "lake", in: fixture)
        let widgets = editor.islandComponents
        let added = await editor.editIsland("Add Clock", .add(widget: "world-clock", options: [:]), undo: undo)
        let id = try XCTUnwrap(added)
        XCTAssertEqual(editor.component(id)?.widget, "world-clock")
        await editor.editIsland("Move Clock", .move(id: id, index: 1), undo: undo)
        XCTAssertEqual(editor.islandComponents.first?.id, id)
        await editor.editIsland("Remove Agenda", .remove(id: "agenda"), undo: undo)
        XCTAssertNil(editor.component("agenda"))
        XCTAssertEqual(undo.name, "Remove Agenda")
        XCTAssertEqual(try self.others(than: "lake", in: fixture), others)
        while undo.current != nil {
            undo.undo()
            await editor.saves.flush()
        }
        XCTAssertEqual(editor.islandComponents, widgets)
        XCTAssertEqual(try source(fixture), before)
    }

    func testIslandOptionsWriteTheirStyleAndUndo() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let others = try others(than: "lake", in: fixture)
        let context = SettingsControlContext(settings: editor.settings, controller: editor.controller, undo: undo)
        let island = editor.island, root = editor.islandRootValues
        let lead = try XCTUnwrap(editor.componentDescriptor("agenda")?.options["leadMinutes"])
        let radius = try XCTUnwrap(editor.islandRootOptions["radius"])
        context.choose(.number(10), in: editor.option("leadMinutes", lead, ofIslandWidget: "agenda"))
        context.choose(false, in: editor.isOn(islandWidget: "london"))
        context.choose("side", in: editor.region(ofIslandWidget: "tokyo"))
        context.choose("expanded", in: editor.region(ofIslandWidget: "music"))
        context.choose(.number(30), in: editor.islandOption("radius", radius))
        context.choose("notch", in: editor.islandPlace("displays", { $0.displays.rawValue }, fallback: "all"))
        context.choose(800, in: editor.islandPlace("width", { Double($0.width) }, fallback: 0))
        XCTAssertEqual(editor.region(ofIslandWidget: "tokyo").value, "side")
        XCTAssertFalse(editor.isOn(islandWidget: "london").value)
        let drained = await editor.writes.drain()
        XCTAssertTrue(drained)
        XCTAssertEqual(editor.component("agenda")?.options["leadMinutes"], .number(10))
        XCTAssertEqual(editor.component("london")?.enabled, false)
        guard case let .strings(regions)? = editor.islandRootValues["regions"] else { return XCTFail("no regions") }
        XCTAssertEqual(Set(regions), ["tokyo:side", "music:expanded"])
        XCTAssertEqual(editor.islandRootValues["radius"], .number(30))
        XCTAssertEqual(editor.island?.displays, .notch)
        XCTAssertEqual(editor.island?.width, 800)
        XCTAssertEqual(try self.others(than: "lake", in: fixture), others)
        while undo.current != nil {
            undo.undo()
            await editor.flush()
        }
        XCTAssertEqual(editor.island?.displays, island?.displays)
        XCTAssertEqual(editor.island?.width, island?.width)
        XCTAssertEqual(editor.component("london")?.enabled, true)
        XCTAssertEqual(editor.islandRootValues["radius"] ?? radius.defaultValue, root["radius"] ?? radius.defaultValue)
        for id in ["tokyo", "music"] { XCTAssertEqual(editor.region(ofIslandWidget: id).value, "auto") }
    }

    func testRemovingAnIslandWidgetWaitsForItsOpenSaves() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor
        let gate = Gate()
        let writer = ShellIslandConfigWriter(shellDirectory: fixture.shell, reloadReady: {})
        fixture.configuration.writer = writer
        let held = Task { try await writer.perform { _ in gate.block() } }
        await gate.wait()
        defer { gate.finish() }
        let lead = try XCTUnwrap(editor.componentDescriptor("agenda")?.options["leadMinutes"])
        editor.option("leadMinutes", lead, ofIslandWidget: "agenda").write(.number(10))
        await waitForSaving(fixture.configuration)
        editor.option("leadMinutes", lead, ofIslandWidget: "agenda").write(.number(20))
        async let removed = editor.editIsland("Remove Agenda", .remove(id: "agenda"), undo: SettingsUndo())
        XCTAssertEqual(editor.option("leadMinutes", lead, ofIslandWidget: "agenda").value, .number(20))
        XCTAssertEqual(fixture.saves.count, 0)
        gate.finish()
        try await held.value
        _ = await removed
        XCTAssertEqual(fixture.saves.count, 3)
        XCTAssertTrue(editor.writes.failures.isEmpty)
        XCTAssertNil(editor.problem)
        XCTAssertNil(editor.component("agenda"))
    }

    func testEveryBundledIslandKindAndSelectedCatalogResolveFromTheSnapshot() async throws {
        let fixture = try await fixture(style: "default")
        for style in ["default", "celestial", "matrix", "nocturne", "sakura", "wayline"] {
            if style != "default" { _ = try await fixture.configuration.selectProfile(style) }
            await fixture.editor.follow()
            XCTAssertEqual(fixture.editor.islandKind, .focusRibbon, style)
            XCTAssertEqual(fixture.editor.island?.root, ShellIslandConfig.focusRibbon, style)
        }
        for (style, widgets) in [("lake", ["world-clock"]), ("vitreus", ["desk-focus", "desk-pad"])] {
            _ = try await fixture.configuration.selectProfile(style)
            await fixture.editor.follow()
            XCTAssertEqual(fixture.editor.islandKind, .composed)
            XCTAssertEqual(fixture.editor.island?.root, style)
            for widget in widgets {
                XCTAssertTrue(fixture.editor.islandEntries.contains { $0.widget == widget && $0.descriptor != nil })
            }
        }
    }

    func testStyleOptionsListEveryRootOptionTheFixedSectionsLeaveOut() async throws {
        for style in ["lake", "vitreus"] {
            let editor = try await fixture(style: style).editor
            let keys = editor.islandStyleOptionKeys
            XCTAssertEqual(
                Set(keys), Set(editor.islandRootOptions.keys).subtracting(ShellDesktopEditor.islandFixedKeys), style
            )
            let titles = try keys.map { try XCTUnwrap(editor.islandRootOptions[$0]).title }
            XCTAssertEqual(titles, titles.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        }
    }

    func testAbsentStyleDefinedAndUnavailableIslandsKeepTheirMeaning() async throws {
        let fixture = try await fixture(style: "default")
        let base = fixture.shell.appendingPathComponent("default/shell.luau")
        let text = try String(contentsOf: base, encoding: .utf8)
        try Data(ShellLuauFixture.editing([(["island"], nil)], in: text).utf8).write(to: base)
        try await fixture.configuration.refresh()
        await fixture.editor.reload()
        XCTAssertEqual(fixture.editor.islandKind, .absent)
        XCTAssertTrue(fixture.editor.islandRootOptions.isEmpty)
        XCTAssertTrue(fixture.editor.islandComponents.isEmpty)
        _ = try await fixture.configuration.selectProfile("lake")
        try installIslandRoot("editor-root", in: fixture)
        try await fixture.configuration.set("editor-root", key: "root", table: "island", profile: "lake")
        try await fixture.configuration.refresh()
        await fixture.editor.follow()
        XCTAssertEqual(fixture.editor.islandKind, .styleDefined)
        XCTAssertTrue(fixture.editor.islandRootOptions.isEmpty)
        try Data("return { options = { caption = { type = \"invalid\" } } }".utf8).write(
            to: fixture.shell.appendingPathComponent("lake/widgets/editor-root/settings.luau")
        )
        try await fixture.configuration.refresh()
        await fixture.editor.reload()
        guard case .unavailable = fixture.editor.islandKind else { return XCTFail("Catalog failure was hidden") }
        XCTAssertNotNil(fixture.editor.snapshot?.islandProblem)
        XCTAssertNil(fixture.editor.snapshot?.island)
    }

    private func installIslandRoot(_ name: String, in fixture: Fixture) throws {
        let folder = fixture.shell.appendingPathComponent("lake/widgets/\(name)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("function render(ctx) return ui.box{w=20,h=20} end".utf8)
            .write(to: folder.appendingPathComponent("init.luau"))
    }
}
