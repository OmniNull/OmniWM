// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testLibraryEntriesFollowTheirTarget() async throws {
        let editor = try await drawerFixture().editor
        let bar = editor.libraryEntries(.bar)
        XCTAssertEqual(bar.map(\.name), editor.layout?.addable.map(\.name))
        XCTAssertTrue(bar.contains { $0.name == "status" && $0.available })
        XCTAssertFalse(bar.contains { $0.name == "clock" })
        let drawer = editor.libraryEntries(.drawer("dashboard"))
        XCTAssertEqual(drawer.map(\.name), editor.drawerCandidates("dashboard"))
        XCTAssertFalse(drawer.contains { $0.name == "dashboard" })
        XCTAssertTrue(drawer.contains { $0.name == "clock" })
        let island = try await fixture().editor
        XCTAssertEqual(island.libraryEntries(.island).map(\.name), island.islandEntries.map(\.widget))
        XCTAssertTrue(island.libraryEntries(.island).contains { $0.name == "world-clock" && $0.available })
    }

    func testAWidgetWithoutAPanelCannotGoIntoADrawer() {
        let entry = ShellDesktopEditor.LibraryEntry(name: "a", title: "A", icon: "a", summary: "")
        XCTAssertTrue(entry.checked(.available).available)
        XCTAssertNil(entry.checked(.available).problem)
        XCTAssertFalse(entry.checked(nil).available)
        XCTAssertFalse(entry.checked(.missing).available)
        XCTAssertNotNil(entry.checked(.missing).problem)
        XCTAssertEqual(entry.checked(.failed("It broke")).problem, "It broke")
    }

    func testIslandLibraryKeepsInvalidEntriesWithTheirActualError() async throws {
        let fixture = try await fixture()
        let directory = fixture.shell.appendingPathComponent("lake/widgets/broken-entry")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("title = [invalid".utf8).write(to: directory.appendingPathComponent("component.manifest.luau"))
        try await fixture.configuration.refresh()
        await fixture.editor.reload()
        let entry = try XCTUnwrap(fixture.editor.libraryEntries(.island).first { $0.name == "broken-entry" })
        XCTAssertFalse(entry.available)
        XCTAssertNotNil(entry.problem)
        XCTAssertEqual(entry.problem, fixture.editor.islandEntries.first { $0.widget == "broken-entry" }?.error)
        XCTAssertTrue(fixture.editor.libraryEntries(.island).contains { $0.name == "world-clock" && $0.available })
    }

    func testLibraryMetadataAndRuntimeStatesBelongOnlyToTheActiveStyle() async throws {
        let fixture = try await fixture(style: "default")
        let editor = fixture.editor
        let host = ShellWidgetHost(
            configDirectory: fixture.shell.deletingLastPathComponent(),
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            world: { ShellWorldData() }, vars: { [:] }, bars: { [:] }, onLayoutChange: {},
            onCommand: { _, _ in }, onMenu: { _ in }, onPreview: { _ in }, onDrag: { _ in },
            onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        host.config = fixture.configuration.config
        host.widgets["clock"] = .init(name: "clock", sourceURL: fixture.shell.appendingPathComponent("clock.luau"))
        editor.controller.workspaceBarManager.shellHost = host
        defer { editor.controller.workspaceBarManager.shellHost = nil
            host.stop()
        }
        XCTAssertEqual(editor.status(for: "clock")?.problems, [])
        let mistakes = ["ui.box: \"width\" is not a property."]
        host.widgets["clock"]?.problems.script = mistakes
        XCTAssertEqual(editor.status(for: "clock")?.problems, mistakes)
        XCTAssertNil(editor.status(for: "gone"))
        host.missingWidgets = ["gone"]
        XCTAssertEqual(editor.status(for: "gone")?.error, ShellWidgetHost.missingWidget("gone"))
        let file = fixture.shell.appendingPathComponent("default/widgets/clock/settings.luau")
        try Data("return { options =".utf8).write(to: file)
        try await fixture.configuration.refresh()
        await editor.reload()
        XCTAssertNotNil(fixture.configuration.metadataError)
        XCTAssertEqual(editor.metadataProblem, fixture.configuration.metadataError)
        host.config.profile = "lake"
        XCTAssertNil(editor.status(for: "clock"))
    }
}
