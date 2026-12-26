// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ShellMistakeReportTests: XCTestCase {
    private static let bar = ShellBarKey(monitor: Monitor.ID(displayId: 92_312))
    private let width: CGFloat = 12
    private var root: URL!
    private var bars = [ShellMistakeReportTests.bar: ShellBarData()]

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        await ShellWidgetHost.flushRetiredWork()
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent("shell/\(path)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func place(_ widgets: [String]) throws {
        let names = widgets.map { "\"\($0)\"" }.joined(separator: ", ")
        try write("return { profiles = { default = { trailing = { \(names) } } } }\n", to: "shell.luau")
    }

    private func start() -> (ShellWidgetHost, AsyncStream<Void>) {
        let (changes, changed) = boundedChanges()
        let host = ShellWidgetHost(
            configDirectory: root, resources: ShellResources(motion: MotionPolicy(animationsEnabled: false)),
            resourceStore: ShellResourceStore(directory: root.appendingPathComponent("resources")),
            world: { ShellWorldData() }, vars: { [:] }, bars: { self.bars },
            onLayoutChange: { changed.yield() }, onCommand: { _, _ in }, onMenu: { _ in }, onPreview: { _ in },
            onDrag: { _ in }, onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        host.start()
        host.observation?.cancel()
        host.observation = nil
        return (host, changes)
    }

    private func slot(_ name: String, in host: ShellWidgetHost) -> WorkspaceBarShellWidget? {
        host.slots(for: Self.bar.monitor).first { $0.id == name }
    }

    private func report(_ name: String, in host: ShellWidgetHost) -> ShellWidgetReport.Widget? {
        host.widgetReport.widgets.first { $0.name == name }
    }

    func testMistakesStayOnTheBadgeAndInTheReportUntilTheWidgetLoadsAgain() async throws {
        try place(["test"])
        try write("""
        function render(ctx)
            return ui.stack{ w = \(width), h = \(width), ui.box{ colour = "accent" }, ui.box{ align = "left" } }
        end
        """, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        let drawn = CGSize(width: width, height: width)
        await changes.wait { slot("test", in: host).map { $0.failure != nil && $0.size == drawn } == true }

        let shown = try XCTUnwrap(slot("test", in: host))
        let reported = try XCTUnwrap(report("test", in: host))
        XCTAssertEqual(reported.problems.count, 2)
        XCTAssertEqual(reported.problems.first, "ui.box: \"colour\" is not a property.")
        XCTAssertTrue(reported.problems.last?.hasPrefix("ui.box: \"align\" can't be \"left\".") == true)
        XCTAssertEqual(reported.state, .loaded)
        XCTAssertNil(reported.error)
        XCTAssertEqual(shown.failure?.message, "ui.box: \"colour\" is not a property. (and 1 more)")
        XCTAssertEqual(shown.failure?.source, host.widgets["test"]?.sourceURL)

        let failure = ShellScriptFailure(kind: .runtime, message: "stopped")
        host.report(try XCTUnwrap(host.widgets["test"]), failure)
        XCTAssertEqual(slot("test", in: host)?.failure?.message, failure.message)
        XCTAssertEqual(report("test", in: host)?.problems, reported.problems)

        try write("function render(ctx) return ui.box{ w = \(width), h = \(width) } end", to: "widgets/test/init.luau")
        host.rescan()
        await changes.wait { slot("test", in: host).map { $0.failure == nil && $0.size == drawn } == true }
        XCTAssertEqual(report("test", in: host)?.problems, [])
    }

    func testAWidgetNamedInTheConfigurationThatDoesNotExistGetsABadge() async throws {
        try place(["test", "gone"])
        let source = "function render(ctx) return ui.box{ w = \(width), h = \(width) } end"
        try write(source, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), ["test", "gone"])
        XCTAssertNil(slot("test", in: host)?.failure)
        XCTAssertEqual(slot("gone", in: host)?.failure?.message, ShellWidgetHost.missingWidget("gone"))
        XCTAssertEqual(host.widgetReport.problems, [ShellWidgetHost.missingWidget("gone")])

        try write(source, to: "widgets/gone/init.luau")
        host.scanSources()
        await changes.wait { slot("gone", in: host)?.size.width == width }
        XCTAssertNil(slot("gone", in: host)?.failure)
        XCTAssertEqual(host.widgetReport.problems, [])
    }

    func testAMissingWidgetGetsOneBadgeAlsoWhenNothingElseIsConfigured() async throws {
        let gone = "gone"
        try write("""
        return { profiles = { default = {
            leading = {}, center = {}, trailing = { "\(gone)" }, hiddenBarWidget = "\(gone)", systemStatsWidget = "\(gone)",
            drawer = { side = { widgets = { "\(gone)" } } },
        } } }
        """, to: "shell.luau")
        let (host, _) = start()
        defer { host.stop() }
        XCTAssertEqual(host.widgets.count, 0)
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), [gone])
        XCTAssertNotNil(slot(gone, in: host)?.failure)
        let added = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 1))
        bars[added] = ShellBarData()
        host.updateBars()
        XCTAssertEqual(host.slots(for: added.monitor).map(\.id), [gone])
        XCTAssertEqual(host.widgetReport.problems, [ShellWidgetHost.missingWidget(gone)])
    }

    func testALateReportAboutAReplacedDrawingIsDropped() async throws {
        let symbol = "no.such.symbol"
        try place(["test"])
        try write("function render(ctx) return ui.symbol{ name = \"\(symbol)\" } end", to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == 1 }
        let problem = try XCTUnwrap(report("test", in: host)?.problems.first)
        let old = surface.drawing

        let drawn = CGSize(width: width, height: width)
        try write("""
        function render(ctx) return ui.box{ w = \(width), h = \(width), ui.text{ text = "\(symbol)" } } end
        """, to: "widgets/test/init.luau")
        host.rescan()
        await changes.wait { slot("test", in: host).map { $0.failure == nil && $0.size == drawn } == true }
        surface.report(problem, from: old)
        XCTAssertEqual(report("test", in: host)?.problems, [])

        let state = try XCTUnwrap(host.widgets["test"])
        host.receive(missingPicture: problem, of: state)
        XCTAssertEqual(report("test", in: host)?.problems, [problem])
        state.renderedGeneration -= 1
        var delivery = ShellWidgetDelivery(generation: state.generation)
        delivery.epoch = state.renderedEpoch
        delivery.trees = [ShellTreeKey(bar: Self.bar, view: .bar): .init(nodes: state.instances[Self.bar]?.nodes ?? [])]
        host.receive(["test": delivery])
        XCTAssertEqual(report("test", in: host)?.problems, [])
        XCTAssertNil(slot("test", in: host)?.failure)

        let beforeComponents = surface.drawing
        host.syncComponents(of: state)
        surface.report(problem, from: beforeComponents)
        XCTAssertNil(state.loadingPackage)
        XCTAssertEqual(report("test", in: host)?.problems, [])
    }

    func testOnlyAnEditedComponentLoadsAnIslandWithAWarningInFull() async throws {
        let problem = "There is no symbol named \"no.such.symbol\"."
        func save(width: CGFloat) throws {
            try write(
                "return { views = { compact = function(ctx) return ui.box{ w = \(width), h = \(width) } end } }",
                to: "widgets/part/component.luau"
            )
        }
        try write("""
        return { profiles = { default = { trailing = { "test" },
            island = { root = "home", components = { { id = "part", widget = "part" } } } } } }
        """, to: "shell.luau")
        try write("function render(ctx) return ui.component{ id = \"part\" } end", to: "widgets/home/init.luau")
        try write("return { views = { \"compact\" } }", to: "widgets/part/component.manifest.luau")
        try write("function render(ctx) return ui.box{ w = \(width), h = \(width) } end", to: "widgets/test/init.luau")
        try save(width: width)
        let (host, _) = start()
        defer { host.stop() }
        await waitForWidgetReport(of: host) { host.widgets["home"]?.generation ?? 0 > 0 }
        let state = try XCTUnwrap(host.widgets["home"])
        let generation = state.generation
        try save(width: width * 2)
        host.rescan()
        host.receive(missingPicture: problem, of: state)
        XCTAssertEqual(state.generation, generation)
        XCTAssertNil(state.loadingPackage)
        XCTAssertEqual(report("home", in: host)?.problems, [problem])
        host.syncComponents()
        XCTAssertEqual(state.generation, generation)
        XCTAssertNil(state.loadingPackage)
        XCTAssertEqual(report("home", in: host)?.problems, [problem])
        try save(width: width)
        host.rescan()
        await waitForWidgetReport(of: host) { state.generation != generation && state.loadingPackage == nil }
        XCTAssertEqual(report("home", in: host)?.problems, [])
    }

    func testAMissingSymbolAndPictureAreReported() async throws {
        try place(["test"])
        try write("""
        function render(ctx)
            return ui.row{ ui.symbol{ name = "clock" }, ui.symbol{ name = "no.such.symbol" },
                ui.icon{ app = "no.such.app", placeholder = "no.such.placeholder", w = \(width), h = \(width) },
                ui.image{ image = "assets/missing.png" }, ui.image{ image = "hidden-bar/1/2" },
                ui.image{ image = "\(MediaController.artworkPrefix)missing.png" } }
        end
        """, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        let expected: Set = [
            "There is no symbol named \"no.such.symbol\".", "There is no symbol named \"no.such.placeholder\".",
            "There is no picture \"assets/missing.png\"."
        ]
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == expected.count }
        XCTAssertEqual(Set(report("test", in: host)?.problems ?? []), expected)
    }

    func testAnAppWindowThatWorksAgainDropsItsErrorAlsoWithoutADrawing() async throws {
        let app = ShellAppAuthoringFixture(config: root)
        try app.write(source: """
        return { views = {
            ["\(app.view)"] = function(ctx)
                if not ctx.instance.state.ready then error("not ready") end
                return nil
            end,
            confirm = function(ctx)
                return ui.box{ w = ctx.view.w, h = ctx.view.h,
                    onClick = function(next) next.instance.state.ready = true end }
            end,
            preferences = function(ctx) return ui.box{} end,
        } }
        """)
        let windows = [NSWindow(), NSWindow()]
        windows.forEach { $0.setContentSize(app.minimum) }
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        let runtime = ShellAppRuntime(
            definition: try ShellAppDefinition.load(id: app.id, folder: app.folder), window: windows[0],
            resources: resources
        )
        defer { runtime.close() }
        let button = UUID()
        runtime.addRoot(id: button, viewName: "confirm", window: windows[1], resources: resources)
        let (renders, rendered) = boundedChanges()
        runtime.onRender = { rendered.yield() }
        runtime.start()
        await renders.wait {
            runtime.primary.failureLabel != nil && (runtime.slots[button]?.renderedSequence ?? 0) > 0
        }
        let surface = try XCTUnwrap(runtime.slots[button]?.surface)
        let point = CGPoint(x: app.minimum.width / 2, y: app.minimum.height / 2)
        surface.press(at: point)
        surface.release(at: point)
        await renders.wait { runtime.primary.failureLabel == nil }
        XCTAssertNil(runtime.failure)
    }

    func testAnAppWindowShowsOnlyItsOwnError() async throws {
        let app = ShellAppAuthoringFixture(config: root)
        try app.write(source: """
        return { views = {
            ["\(app.view)"] = function(ctx) error("broken") end,
            confirm = function(ctx) return nil end, preferences = function(ctx) return ui.box{} end,
        } }
        """)
        let windows = [NSWindow(), NSWindow()]
        let resources = ShellResources(motion: MotionPolicy(animationsEnabled: false))
        let runtime = ShellAppRuntime(
            definition: try ShellAppDefinition.load(id: app.id, folder: app.folder), window: windows[0],
            resources: resources
        )
        defer { runtime.close() }
        let empty = UUID()
        runtime.addRoot(id: empty, viewName: "confirm", window: windows[1], resources: resources)
        let (renders, rendered) = boundedChanges()
        runtime.onRender = { rendered.yield() }
        runtime.start()
        await renders.wait { runtime.primary.failureLabel != nil && (runtime.slots[empty]?.renderedSequence ?? 0) > 0 }
        XCTAssertTrue(runtime.primary.failureLabel?.stringValue.contains("broken") == true)
        XCTAssertNil(runtime.slots[empty]?.failureLabel)
    }

    func testAnAppWindowShowsWhyItsScriptStoppedUntilItDraws() async throws {
        let app = ShellAppAuthoringFixture(config: root)
        let enough = app.preferred.width
        try app.write(source: """
        return { views = {
            ["\(app.view)"] = function(ctx)
                if ctx.view.w < \(enough) then error("too narrow") end
                return ui.text{ text = "Fits" }
            end,
            confirm = function(ctx) return ui.box{} end, preferences = function(ctx) return ui.box{} end,
        } }
        """)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: app.minimum), styleMask: [.titled], backing: .buffered, defer: true
        )
        let runtime = ShellAppRuntime(
            definition: try ShellAppDefinition.load(id: app.id, folder: app.folder), window: window,
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false))
        )
        defer { runtime.close() }
        let (renders, rendered) = boundedChanges()
        var stopped = false
        runtime.onRender = {
            stopped = runtime.failure != nil || stopped
            rendered.yield()
        }
        runtime.start()
        await renders.wait { runtime.primary.failureLabel != nil }
        let label = try XCTUnwrap(runtime.primary.failureLabel)
        XCTAssertTrue(label.stringValue.contains("too narrow"), label.stringValue)
        XCTAssertIdentical(label.superview, runtime.surface.view)

        runtime.resize(app.preferred)
        await renders.wait { runtime.primary.failureLabel == nil }
        XCTAssertNil(label.superview)

        stopped = false
        runtime.resize(app.minimum)
        await renders.wait { stopped }
        XCTAssertNil(runtime.primary.failureLabel)
    }
}
