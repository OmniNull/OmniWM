// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testDrawerFieldsWriteTheirOwnStyleAndUndoOneByOne() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let others = try others(than: "celestial", in: fixture)
        let context = SettingsControlContext(settings: editor.settings, controller: editor.controller, undo: undo)
        let original = try XCTUnwrap(editor.drawer("tools"))
        context.choose("bottom", in: editor.drawerField("edge", of: "tools") { $0.edge.rawValue })
        context.choose(true, in: editor.drawerField("hover", of: "tools", \.hover))
        context.choose("leave", in: editor.drawerField("close", of: "tools") { $0.closesOnLeave ? "leave" : "outside" })
        context.choose(false, in: editor.drawerField("chrome", of: "tools", \.chrome))
        context.choose(420, in: editor.drawerField("width", of: "tools") { $0.width.map(Double.init) })
        context.choose(37, in: editor.drawerField("reach", of: "tools") { Double($0.reach) })
        XCTAssertEqual(editor.drawerField("reach", of: "tools") { Double($0.reach) }.value, 37)
        var drained = await editor.writes.drain()
        XCTAssertTrue(drained)
        let edited = try XCTUnwrap(editor.drawer("tools"))
        XCTAssertEqual(edited.edge, .bottom)
        XCTAssertTrue(edited.hover)
        XCTAssertTrue(edited.closesOnLeave)
        XCTAssertFalse(edited.chrome)
        XCTAssertEqual(edited.width, 420)
        XCTAssertEqual(edited.reach, 37)
        XCTAssertEqual(try self.others(than: "celestial", in: fixture), others)

        context.choose(nil, in: editor.drawerField("width", of: "tools") { $0.width.map(Double.init) })
        drained = await editor.writes.drain()
        XCTAssertTrue(drained)
        XCTAssertNil(editor.drawer("tools")?.width)
        while undo.current != nil {
            undo.undo()
            await editor.flush()
        }
        XCTAssertEqual(editor.drawer("tools"), original)
    }

    func testDrawerListsUndoToTheExactFile() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let before = try source(fixture), others = try others(than: "celestial", in: fixture)
        await editor.setWidgets(["clock", "weather", "volume"], ofDrawer: "tools", name: "Add Volume", undo: undo)
        await editor.setWidgets(["volume", "clock", "weather"], ofDrawer: "tools", name: "Move Volume", undo: undo)
        XCTAssertEqual(editor.drawerMembers("tools"), ["volume", "clock", "weather"])
        XCTAssertEqual(undo.name, "Move Volume")
        await editor.editDrawers("Delete Tools", undo: undo) { configuration, style in
            try await configuration.deleteDrawer("tools", profile: style)
        }
        XCTAssertNil(editor.drawer("tools"))
        XCTAssertEqual(try self.others(than: "celestial", in: fixture), others)
        for expected in [["volume", "clock", "weather"], ["clock", "weather", "volume"], ["clock", "weather"]] {
            undo.undo()
            await editor.saves.flush()
            XCTAssertEqual(editor.drawerMembers("tools"), expected)
        }
        XCTAssertEqual(try source(fixture), before)
        XCTAssertNil(undo.current)
    }

    func testAnEditRightAfterUndoGetsItsOwnStep() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, undo = SettingsUndo(), before = try source(fixture)
        await editor.setWidgets(["weather"], ofDrawer: "tools", name: "Remove Clock", undo: undo)
        undo.undo()
        await editor.setWidgets(["weather"], ofDrawer: "tools", name: "Remove Clock", undo: undo)
        XCTAssertEqual(editor.drawerMembers("tools"), ["weather"])
        XCTAssertEqual(undo.name, "Remove Clock")
        undo.undo()
        await editor.saves.flush()
        XCTAssertEqual(editor.drawerMembers("tools"), ["clock", "weather"])
        XCTAssertEqual(try source(fixture), before)
    }

    func testAnEditFinishesInItsOwnStyleWhenTheStyleChangesMeanwhile() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, undo = SettingsUndo(), others = try others(than: "celestial", in: fixture)
        async let edit: Void = editor.setWidgets(["weather"], ofDrawer: "tools", name: "Remove Clock", undo: undo)
        _ = try await fixture.configuration.selectProfile("lake")
        await edit
        await editor.follow()
        XCTAssertNil(undo.current)
        XCTAssertNil(editor.drawer("tools"))
        let celestial = try await fixture.configuration.previewConfig(profile: "celestial")
        XCTAssertEqual(celestial.drawers.first { $0.id == "tools" }?.widgets, ["weather"])
        _ = try await fixture.configuration.selectProfile("celestial")
        await editor.follow()
        XCTAssertEqual(try self.others(than: "celestial", in: fixture), others)
        XCTAssertEqual(undo.name, "Remove Clock")
        undo.undo()
        await editor.saves.flush()
        XCTAssertEqual(editor.drawerMembers("tools"), ["clock", "weather"])
        XCTAssertNil(editor.problem)
    }

    func testUndoKeepsWhatElseChangedInTheFileMeanwhile() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, undo = SettingsUndo()
        await editor.setWidgets(["weather"], ofDrawer: "tools", name: "Remove Clock", undo: undo)
        try await fixture.configuration.set(61, key: "height", profile: "celestial")
        await editor.reload()
        undo.undo()
        await editor.saves.flush()
        XCTAssertEqual(editor.drawerMembers("tools"), ["clock", "weather"])
        XCTAssertEqual(editor.snapshot?.config.barOverride?.settings.height, 61)
        XCTAssertNil(editor.problem)
    }

    func testAStyleDrawerIsResetAndNeverDeleted() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let preset = try XCTUnwrap(editor.drawer("dashboard"))
        XCTAssertTrue(editor.isStyleDrawer("dashboard"))
        XCTAssertFalse(editor.isStyleDrawer("tools"))
        let before = try source(fixture)
        await editor.editDrawers("Delete Dashboard", undo: undo) { configuration, style in
            try await configuration.deleteDrawer("dashboard", profile: style)
        }
        XCTAssertNotNil(editor.problem)
        XCTAssertNil(undo.current)
        XCTAssertEqual(try source(fixture), before)
        editor.problem = nil
        editor.set(true, key: "chrome", table: "drawer.dashboard")
        await editor.editDrawers("Reset Dashboard", undo: undo) { configuration, style in
            try await configuration.reset(table: "drawer.dashboard", profile: style)
        }
        XCTAssertEqual(editor.drawer("dashboard"), preset)
        XCTAssertNil(editor.problem)
    }

    func testANewDrawerIsRefusedWhileTheFileCannotBeRead() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor, undo = SettingsUndo()
        let file = fixture.shell.appendingPathComponent("shell.luau")
        let original = try Data(contentsOf: file), broken = Data("[invalid".utf8)
        try broken.write(to: file)
        func add() async {
            await editor.editDrawers("Add Shelf", undo: undo) { configuration, style in
                try await configuration.addDrawer("shelf", edge: .left, widget: "clock", profile: style)
            }
        }
        await add()
        XCTAssertNotNil(editor.problem)
        XCTAssertNil(editor.drawer("shelf"))
        XCTAssertNil(undo.current)
        XCTAssertEqual(try Data(contentsOf: file), broken)
        try original.write(to: file)
        await add()
        XCTAssertEqual(editor.drawer("shelf")?.edge, .left)
        XCTAssertEqual(undo.name, "Add Shelf")
    }

    func testDrawerPicturesFollowWhatIsInTheDrawerAndNotHowItOpens() async throws {
        let fixture = try await drawerFixture()
        let editor = fixture.editor
        func shown() throws -> ShellConfig? {
            editor.previewConfig(of: try XCTUnwrap(editor.drawer("tools")))
        }
        func write(_ value: some Encodable & Sendable, _ key: String) async {
            editor.set(value, key: key, table: "drawer.tools")
            _ = await editor.writes.drain()
        }
        let original = try shown()
        for (value, key) in [("bottom", "edge"), ("leave", "close")] { await write(value, key) }
        await write(true, "hover")
        for (value, key) in [(440.0, "width"), (41.0, "reach")] { await write(value, key) }
        XCTAssertEqual(try shown(), original)
        await write(false, "chrome")
        let plain = try shown()
        XCTAssertNotEqual(plain, original)
        await editor.setWidgets(["weather"], ofDrawer: "tools", name: "Remove Clock", undo: SettingsUndo())
        XCTAssertNotEqual(try shown(), plain)
    }

    func testHiddenInternalAndIslandRootWidgetNamesCannotBecomeDrawers() async throws {
        for (style, names) in [
            ("default", ["hidden-bar", "hidden-bar-menu", "effects-lab", "focus-ribbon"]), ("lake", ["lake"])
        ] {
            let fixture = try await fixture(style: style)
            let original = try source(fixture)
            for name in names {
                XCTAssertNotNil(fixture.editor.snapshot?.config.widget(name))
                XCTAssertNil(fixture.editor.layout?.source(of: name))
                XCTAssertNotNil(fixture.editor.drawerNameProblem(name), "\(style): \(name)")
                do {
                    try await fixture.configuration.addDrawer(name, edge: .left, widget: "clock", profile: style)
                    XCTFail("Allowed drawer to shadow \(style)'s \(name)")
                } catch {}
                XCTAssertEqual(try source(fixture), original)
            }
        }
    }

    func testADrawerNeedsAHostOrABindingForItsShortcut() async throws {
        let editor = try await drawerFixture().editor
        let action = ActionCatalog.shellTogglePrefix + "tools"
        editor.settings.hotkeyBindings.removeAll { $0.id == action }
        XCTAssertEqual(editor.drawerShortcut("tools"), .needsHost)
        XCTAssertEqual(editor.drawerShortcut("my tools"), .spaces)
        editor.settings.hotkeyBindings.append(
            try XCTUnwrap(HotkeyBindingRegistry.makeBinding(id: action, trigger: .unassigned))
        )
        XCTAssertEqual(editor.drawerShortcut("tools"), .available)
    }

    func drawerFixture() async throws -> Fixture {
        let fixture = try await fixture(style: "celestial")
        try await fixture.configuration.addDrawer("tools", edge: .right, widget: "clock", profile: "celestial")
        try await fixture.configuration.editDrawerWidgets("tools", profile: "celestial") { $0.append("weather") }
        await fixture.editor.reload()
        return fixture
    }
}
