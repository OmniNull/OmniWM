// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import XCTest

@MainActor
final class CommandPaletteShellTests: XCTestCase {
    private static let fieldFrame = CGRect(x: 0, y: 0, width: 200, height: CommandPalettePanel.searchFieldHeight)

    @MainActor
    private final class Wallpaper {
        var image = ShellWallpaperPaletteTests.image([(0xE20030, 1)])
    }

    func testCommandPaletteStartsWallpaperSamplingWithTheBarAndIslandOff() throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let controller = fixture.controller
        let manager = controller.workspaceBarManager
        let settings = controller.settings
        settings.workspaceBar.enabled = false
        settings.island.enabled = false
        manager.setup(controller: controller, settings: settings)
        let root = manager.shellConfiguration.shellDirectory
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertTrue(try ShellProfiles.selectTheme(ShellWallpaperPalette.themeName, in: root))
        let wallpaper = Wallpaper()
        manager.makeWallpaperPalette = { destination, scheme, onFailure in
            ShellWallpaperPaletteWriter(
                destination: destination, scheme: scheme,
                source: { { .capture(aerial: false) } },
                image: { _, _ in ShellWallpaperPalette.ScreenImage(wallpaper.image) },
                perform: { $0() }, deliver: { MainActor.assumeIsolated($0) }, onFailure: onFailure
            )
        }

        XCTAssertNotNil(manager.commandPaletteSource())
        XCTAssertNil(manager.shellHost)
        let writer = try XCTUnwrap(manager.wallpaperPalette)
        XCTAssertTrue(writer.isRechecking)
        let destination = root.appendingPathComponent("themes/wallpaper.luau")
        let pixels = ShellWallpaperPalette.pixels(of: wallpaper.image)
        XCTAssertEqual(
            try String(contentsOf: destination, encoding: .utf8),
            ShellWallpaperPalette.theme(pixels: pixels, scheme: .tonalSpot)
        )
    }

    func testVisibleCommandPaletteFollowsWallpaperColorsWithoutReplacingItsSearch() throws {
        let fixture = CommandPaletteFocusFixture()
        let controller = fixture.controller
        controller.commandPaletteController = fixture.palette
        let manager = controller.workspaceBarManager
        let settings = controller.settings
        defer {
            manager.stopShellHost()
            fixture.cleanup()
        }
        let wallpaper = Wallpaper()
        manager.makeWallpaperPalette = { destination, scheme, onFailure in
            ShellWallpaperPaletteWriter(
                destination: destination, scheme: scheme,
                source: { { .capture(aerial: false) } },
                image: { _, _ in ShellWallpaperPalette.ScreenImage(wallpaper.image) },
                perform: { $0() }, deliver: { MainActor.assumeIsolated($0) }, onFailure: onFailure
            )
        }
        let root = manager.shellConfiguration.shellDirectory
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertTrue(try ShellProfiles.selectTheme(ShellWallpaperPalette.themeName, in: root))
        settings.workspaceBar.enabled = true
        manager.setup(controller: controller, settings: settings)
        manager.prepareShell(for: [], settings: settings)
        let host = try XCTUnwrap(manager.shellHost)
        let writer = try XCTUnwrap(manager.wallpaperPalette)

        _ = try fixture.show(mode: .windows)
        let presenter = try XCTUnwrap(fixture.palette.presentation.shell)
        try awaitPaletteTree(presenter) { presenter.hasTree }
        fixture.palette.searchText = "wallpaper"
        let role = ShellRole.background.rawValue
        let previous = presenter.surface.palette.shaderColors[role]
        XCTAssertEqual(previous, host.resources.palette.shaderColors[role])

        wallpaper.image = ShellWallpaperPaletteTests.image([(0x105FEA, 1)])
        writer.refreshIfChanged()
        let updated = host.resources.palette.shaderColors[role]
        XCTAssertNotEqual(updated, previous)
        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertTrue(fixture.palette.presentation.shell === presenter)
        XCTAssertEqual(presenter.surface.palette.shaderColors[role], updated)
        XCTAssertEqual(fixture.palette.searchText, "wallpaper")
    }

    func testPinnedQueryFieldExistsBeforeAnyTreeAndKeepsEditingAcrossRebuildsResetsAndAbsence() throws {
        _ = NSApplication.shared
        var changes: [String] = []
        let widget = try ShellRenderedWidget(name: "pinned", source: """
        function render(ctx)
            if ctx.data.seconds == 1 then
                return ui.box{ w = 40, h = 20 }
            end
            return ui.row{ w = 300, h = 40, ui.input{ key = "\(CommandPaletteShellPresenter.queryKey)",
                text = "model", placeholder = "Search" } }
        end
        """)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        window.contentView = widget.surface.view
        defer { window.makeFirstResponder(nil)
            window.contentView = nil
        }
        let field = widget.surface.pinTextInput(key: CommandPaletteShellPresenter.queryKey, frame: Self.fieldFrame) {
            if $0.kind == .textChange, let text = $0.text { changes.append(text) }
        }
        XCTAssertTrue(field.view.superview === widget.surface.view)
        XCTAssertEqual(field.view.frame, Self.fieldFrame)
        let editor = try XCTUnwrap(field.field)
        XCTAssertTrue(window.makeFirstResponder(editor))
        field.beganEditing()
        let fieldEditor = try XCTUnwrap(field.textEditor)
        fieldEditor.insertText("draft", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.changed()
        XCTAssertEqual(changes, ["draft"])

        func render(_ seconds: Double) {
            widget.set("seconds") { $0.number(seconds) }
            widget.surface.sequence += 1
            widget.render(ShellBarData())
        }

        func assertStillEditing(_ label: String) {
            XCTAssertTrue(field.view.superview === widget.surface.view, label)
            XCTAssertTrue(field.editing, label)
            XCTAssertTrue(window.firstResponder === field.textEditor, label)
            XCTAssertEqual(field.text, "draft", label)
            XCTAssertFalse(widget.surface.declaredFocus, label)
        }

        render(0)
        XCTAssertTrue(widget.surface.textInputs.values.contains { $0 === field })
        XCTAssertEqual(widget.surface.textInputs.count, 1)
        assertStillEditing("bound to the rendered element")

        render(1)
        XCTAssertTrue(widget.surface.textInputs.isEmpty)
        assertStillEditing("element absent")

        render(0)
        XCTAssertTrue(widget.surface.textInputs.values.contains { $0 === field })
        assertStillEditing("rebound")

        widget.surface.reset(text: ShellTextStore())
        XCTAssertTrue(widget.surface.textInputs.isEmpty)
        assertStillEditing("after a surface reset")

        fieldEditor.setMarkedText(
            "日本",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        render(0)
        render(1)
        widget.surface.reset(text: ShellTextStore())
        render(0)
        XCTAssertTrue(fieldEditor.hasMarkedText())
        XCTAssertTrue(window.firstResponder === field.textEditor)
        XCTAssertEqual(changes, ["draft"])
        fieldEditor.unmarkText()
        XCTAssertEqual(changes, ["draft", "draft日本"])

        field.setText("cleared by swift")
        XCTAssertEqual(field.text, "cleared by swift")
        XCTAssertEqual(changes, ["draft", "draft日本"])
    }

    func testReusedPalettePublishesTheNewDisplayScale() throws {
        _ = NSApplication.shared
        let widget = ShellWidgetSource(chunk: "=scale", main: """
        function render(ctx) return ui.row{} end
        function popout(ctx)
            return ui.column{ w = 300, h = 80 * ctx.select("bar", "scale"), ui.input{ key = "query" } }
        end
        """, modules: [])
        let source = ShellCommandPaletteSource(
            config: ShellConfig(), bundled: true, fingerprint: [:], source: widget, directories: [],
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            permissions: ShellNetworkPermissions()
        )
        let shell = CommandPaletteShellPresenter(source: source, scale: 1, fieldFrame: Self.fieldFrame) { nil }
        defer { shell.close() }
        try awaitPaletteTree(shell) { shell.surface.size.height == 80 }
        shell.updateDisplayContext(scale: 2)
        try awaitPaletteTree(shell) { shell.surface.size.height == 160 }
        XCTAssertEqual(shell.surface.scale, 2)
    }

    func testSwiftQueryChangesReachTheFieldOnlyOutsideInputMethodComposition() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let presenter = try CommandPaletteShellPresenter(
            source: ShellCommandPaletteSource(
                config: ShellConfig(),
                bundled: true,
                fingerprint: [:],
                source: ShellRenderedWidget.bundledSource(ShellWidgetHost.commandPaletteWidget),
                directories: [],
                resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
                permissions: ShellNetworkPermissions()
            ),
            scale: 2,
            fieldFrame: Self.fieldFrame
        ) { nil }
        defer { presenter.close() }
        var reported: [String] = []
        presenter.onQuery = { reported.append($0) }
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        window.contentView = presenter.chrome
        defer { window.makeFirstResponder(nil)
            window.contentView = nil
        }
        presenter.focusField(in: window)
        presenter.field.beganEditing()
        let editor = try XCTUnwrap(presenter.field.textEditor)
        editor.setMarkedText(
            "日本",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        var data = ShellCommandPaletteData()
        data.open = true
        data.query = "set by a mode switch"
        presenter.publish(data)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(presenter.field.text, "日本")
        XCTAssertEqual(reported, [])

        editor.unmarkText()
        XCTAssertEqual(reported, ["日本"])
        data.query = "日本"
        presenter.publish(data)
        XCTAssertEqual(presenter.field.text, "日本")

        data.query = ""
        presenter.publish(data)
        XCTAssertEqual(presenter.field.text, "")
        XCTAssertEqual(reported, ["日本"])
    }

    func testElementKeysMatchTheRendererAndRevealScrollsTheTargetFullyIntoView() throws {
        _ = NSApplication.shared
        let rows = 20
        let rowHeight = 30.0
        let viewport = 100.0
        let widget = try ShellRenderedWidget(name: "reveal", source: """
        function render(ctx)
            local list = { key = "\(CommandPaletteShellPresenter.resultsKey)", scroll = true, w = 200,
                h = \(viewport), gap = 0 }
            for index = 1, \(rows) do
                list[#list + 1] = ui.box{ key = "row-" .. index, w = 200, h = \(rowHeight) }
            end
            return ui.column(list)
        end
        """)
        widget.render(ShellBarData())
        let layout = widget.surface.layout
        let container = try XCTUnwrap(layout.handle(forKey: CommandPaletteShellPresenter.resultsKey))
        XCTAssertNil(layout.handle(forKey: "row-\(rows + 1)"))
        let containerFrame = layout.core.absoluteFrame(of: container)

        func frame(_ key: String) throws -> Rect {
            try layout.core.absoluteFrame(of: XCTUnwrap(layout.handle(forKey: key)))
        }

        let below = "row-\(rows / 2)"
        widget.surface.reveal(key: below, within: CommandPaletteShellPresenter.resultsKey)
        let revealedBelow = try frame(below)
        XCTAssertEqual(revealedBelow.y + revealedBelow.height, containerFrame.y + containerFrame.height)

        let above = "row-2"
        widget.surface.reveal(key: above, within: CommandPaletteShellPresenter.resultsKey)
        XCTAssertEqual(try frame(above).y, containerFrame.y)

        let offset = layout.core.scrollOffset(of: container)
        widget.surface.reveal(key: above, within: CommandPaletteShellPresenter.resultsKey)
        XCTAssertEqual(layout.core.scrollOffset(of: container), offset)
    }

    func testBrokenStyleScriptFallsBackToTheBundledPalette() throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let manager = fixture.controller.workspaceBarManager
        let shellDirectory = manager.shellConfiguration.shellDirectory
        XCTAssertEqual(try ShellStyleFixture.prepare(into: shellDirectory), [])
        let config = ShellConfig.resolve(shellDirectory: shellDirectory)
        let look = try XCTUnwrap(config.file("lib/look.luau"))
        try "return {".write(to: look, atomically: true, encoding: .utf8)
        manager.shellConfigurationSaved(config)
        fixture.palette.prewarmShell(from: manager)
        let shell = try XCTUnwrap(fixture.palette.presentation.shell)
        try awaitPaletteTree(shell) { shell.fallback && shell.hasTree }
        XCTAssertNotNil(shell.surface.layout.handle(forKey: CommandPaletteShellPresenter.queryKey))
        XCTAssertTrue(fixture.palette.presentation.shell === shell)
    }

    func testALoopStopsAndStartsWithTheAnimationsAndThePowerState() throws {
        ShellWidgetSurface.savesPowerOverride = false
        defer { ShellWidgetSurface.savesPowerOverride = nil }
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        fixture.controller.commandPaletteController = fixture.palette
        fixture.controller.setAnimationsEnabled(true, persist: false)
        _ = try fixture.show(mode: .windows)
        let shell = try XCTUnwrap(fixture.palette.presentation.shell)
        try awaitPaletteTree(shell) { shell.hasTree }
        let loop = try ShellRenderedWidget(name: "loop", source: """
        function render(ctx) return ui.box{ w = 4, h = 4, loop = { rotate = { 0, 360, 20 } } } end
        """)
        XCTAssertTrue(shell.surface.apply(loop.barTree(), text: loop.text))
        let runs = { ShellLayerScene.engineQueue.sync { !shell.surface.scene.loops.isEmpty } }
        XCTAssertTrue(runs())
        let rests: [(Bool) -> Void] = [
            { fixture.controller.setAnimationsEnabled(!$0, persist: false) },
            {
                ShellWidgetSurface.savesPowerOverride = $0
                NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
            }
        ]
        for rest in rests {
            for stops in [true, false] {
                rest(stops)
                XCTAssertNotEqual(runs(), stops)
            }
        }
    }

    func testRepeatedRenderFailuresFallBackOnlyAtTheHostLimitAndResetOnSuccess() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("widgets/\(ShellWidgetHost.commandPaletteWidget)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("init.luau")
        try """
        function render(ctx) return ui.row{} end
        function popout(ctx)
            local m = ctx.data.commandPalette
            if m and string.sub(m.query, 1, 4) == "fail" then error("palette test failure") end
            return ui.column{ ui.input{ key = "query", text = if m then m.query else "" } }
        end
        """.write(to: script, atomically: true, encoding: .utf8)
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        func source(_ widget: ShellWidgetSource, bundled: Bool) -> ShellCommandPaletteSource {
            ShellCommandPaletteSource(
                config: ShellConfig(), bundled: bundled, fingerprint: [:], source: widget, directories: [],
                resources: resources, permissions: ShellNetworkPermissions()
            )
        }
        let failing = try ShellWidgetSourceLoader.build(.init(
            name: ShellWidgetHost.commandPaletteWidget, shellDirectory: root, sourceURL: script,
            directories: [root], profile: "default"
        ))
        let bundled = try ShellRenderedWidget.bundledSource(ShellWidgetHost.commandPaletteWidget)
        let shell = CommandPaletteShellPresenter(
            source: source(failing, bundled: false), scale: 2, fieldFrame: Self.fieldFrame
        ) { source(bundled, bundled: true) }
        defer { shell.close() }
        try awaitPaletteTree(shell) { shell.hasTree }
        var data = ShellCommandPaletteData()
        data.open = true
        func fail(_ query: String) {
            let problem = expectation(description: "The widget reports the failure for \(query)")
            shell.onProblem = { _ in
                shell.onProblem = nil
                problem.fulfill()
            }
            data.query = query
            shell.publish(data)
            wait(for: [problem], timeout: failureBound)
            shell.onProblem = nil
        }

        for attempt in 1 ..< ShellWidgetHost.failureLimit {
            fail("fail \(attempt)")
        }
        XCTAssertFalse(shell.fallback)
        data.query = "ok"
        shell.publish(data)
        try awaitPaletteTree(shell) { shell.surface.layout.handle(forKey: CommandPaletteShellPresenter.queryKey)
            .map { shell.surface.text?.string(shell.surface.layout.core.content(of: $0).text) } == "ok"
        }
        for attempt in 1 ..< ShellWidgetHost.failureLimit {
            fail("fail again \(attempt)")
        }
        XCTAssertFalse(shell.fallback)
        let bundledTree = expectation(description: "The bundled palette delivers its first tree")
        shell.onTree = {
            shell.onTree = nil
            bundledTree.fulfill()
        }
        fail("fail at the limit")
        XCTAssertTrue(shell.fallback)
        wait(for: [bundledTree], timeout: failureBound)
        XCTAssertNotNil(shell.surface.layout.handle(forKey: CommandPaletteShellPresenter.queryKey))
    }
}
