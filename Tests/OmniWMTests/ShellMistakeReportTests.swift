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
    private var vars: [String: String] = [:]
    private weak var observed: ShellWidgetHost?
    private var lists: [[ShellWidgetFailure]] = []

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
            world: { ShellWorldData() }, vars: { self.vars }, bars: { self.bars },
            onLayoutChange: {
                if let observed = self.observed { self.lists.append(observed.failures) }
                changed.yield()
            },
            onCommand: { _, _ in }, onMenu: { _ in }, onPreview: { _ in },
            onDrag: { _ in }, onPopoutChange: {}, onTitleDemandChange: { _ in }
        )
        host.start()
        host.observation?.cancel()
        host.observation = nil
        return (host, changes)
    }

    private func island(fullscreen: Bool) -> DesiredIslandSurface {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        return DesiredIslandSurface(monitor: Monitor(
            id: Self.bar.monitor, displayId: Self.bar.monitor.displayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Display"
        ), fullscreen: fullscreen)
    }

    private func picturesChecked() async {
        await withCheckedContinuation { done in
            ShellLayerScene.engineQueue.async { DispatchQueue.main.async { done.resume() } }
        }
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
        await changes.wait { host.failure(of: "test") != nil && slot("test", in: host)?.size == drawn }

        let shown = try XCTUnwrap(host.failure(of: "test"))
        let reported = try XCTUnwrap(report("test", in: host))
        XCTAssertEqual(reported.problems.count, 2)
        XCTAssertEqual(reported.problems.first, "ui.box: \"colour\" is not a property.")
        XCTAssertTrue(reported.problems.last?.hasPrefix("ui.box: \"align\" can't be \"left\".") == true)
        XCTAssertEqual(reported.state, .loaded)
        XCTAssertNil(reported.error)
        XCTAssertEqual(shown.message, "ui.box: \"colour\" is not a property. (and 1 more)")
        XCTAssertEqual(shown.source, host.widgets["test"]?.sourceURL)

        let failure = ShellScriptFailure(kind: .runtime, message: "stopped")
        host.report(try XCTUnwrap(host.widgets["test"]), failure)
        XCTAssertEqual(host.failure(of: "test")?.message, failure.message)
        XCTAssertEqual(report("test", in: host)?.problems, reported.problems)

        try write("function render(ctx) return ui.box{ w = \(width), h = \(width) } end", to: "widgets/test/init.luau")
        host.rescan()
        await changes.wait { host.failures.isEmpty && slot("test", in: host)?.size == drawn }
        XCTAssertEqual(report("test", in: host)?.problems, [])
    }

    func testOneBadgePerBarListsTheProblemsOfAllWidgets() async throws {
        try place(["careless", "broken", "fine", "another", "gone"])
        let box = "ui.box{ w = \(width), h = \(width) }"
        for name in ["careless", "another"] {
            try write("function render(ctx) return \(box), ui.popout() end", to: "widgets/\(name)/init.luau")
        }
        try write("function render(ctx) return \(box) end", to: "widgets/fine/init.luau")
        try write("function render(ctx) error(\"stopped\") end", to: "widgets/broken/init.luau")
        let second = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 1))
        bars[second] = ShellBarData()
        let (host, changes) = start()
        defer { host.stop() }
        let shown = [Self.bar, second]
        await changes.wait {
            host.failures.count == 4 && shown.allSatisfy { host.widgetSlots(for: $0.monitor).count == 3 }
        }

        XCTAssertEqual(host.failures.map(\.widget), ["broken", "gone", "another", "careless"])
        for key in shown {
            let slots = host.slots(for: key.monitor)
            XCTAssertEqual(slots.map(\.id), [ShellFailureBadge.slot, "careless", "fine", "another"])
            XCTAssertEqual(slots.first?.size, ShellFailureBadge.size)
        }

        for name in ["careless", "broken", "another", "gone"] {
            try write("function render(ctx) return \(box) end", to: "widgets/\(name)/init.luau")
        }
        host.scanSources()
        await changes.wait {
            host.failures.isEmpty && shown.allSatisfy { host.slots(for: $0.monitor).count == 5 }
        }
        for key in shown {
            XCTAssertEqual(host.slots(for: key.monitor).map(\.id), ["careless", "broken", "fine", "another", "gone"])
        }
    }

    func testAnEntryStaysWhileItsWidgetIsReplaced() async throws {
        let names = ["careless", "blind", "broken"]
        let bodies = ["colour = \"accent\"", "ui.symbol{ name = \"no.such.symbol\" }", "error(\"stopped\")"]
        func save(width: CGFloat) throws {
            for (name, body) in zip(names, bodies) {
                try write("""
                function render(ctx) return ui.box{ w = \(width), h = \(width), \(body) } end
                """, to: "widgets/\(name)/init.luau")
            }
        }
        func drawn(_ width: CGFloat, in host: ShellWidgetHost) -> Bool {
            host.widgetSlots(for: Self.bar.monitor).map(\.size) == Array(
                repeating: CGSize(width: width, height: width),
                count: 2
            )
        }
        try place(names)
        try save(width: width)
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { drawn(width, in: host) }
        for name in names.dropLast() {
            XCTAssertNotNil(host.surfaceView(widget: name, key: Self.bar, scale: 2))
        }
        await changes.wait { host.failures.count == names.count }
        let shown = host.failures
        let generations = host.widgets.mapValues(\.generation)

        observed = host
        let symbolChecks = DispatchSemaphore(value: 0)
        ShellLayerScene.engineQueue.async { symbolChecks.wait() }
        defer { symbolChecks.signal() }
        try save(width: 2 * width)
        host.rescan()
        await changes.wait { drawn(2 * width, in: host) }
        await waitForWidgetReport(of: host) {
            names.allSatisfy { host.widgets[$0]?.generation != generations[$0] }
                && report("broken", in: host)?.state == .failed && report("careless", in: host)?.problems.count == 1
        }
        host.showFailures()
        XCTAssertEqual(host.failures, shown)
        symbolChecks.signal()
        await waitForWidgetReport(of: host) { report("blind", in: host)?.problems.count == 1 }
        await picturesChecked()
        XCTAssertGreaterThan(lists.count, 0)
        XCTAssertTrue(lists.allSatisfy { $0 == shown }, "\(lists)")
        XCTAssertEqual(host.failures, shown)

        for name in names {
            try write(
                "function render(ctx) return ui.box{ w = \(width), h = \(width) } end",
                to: "widgets/\(name)/init.luau"
            )
        }
        host.rescan()
        await changes.wait { host.failures.isEmpty }
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), names)
    }

    func testAnErrorIsListedUntilTheSameVersionDrawsAgain() async throws {
        try place(["test"])
        try write("""
        function render(ctx)
            if ctx.data.vars.broken then error("stopped") end
            return ui.box{ w = \(width), h = \(width) }
        end
        """, to: "widgets/test/init.luau")
        vars = ["broken": "yes"]
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { host.failures.count == 1 }
        let generation = host.widgets["test"]?.generation
        let pictureChecks = DispatchSemaphore(value: 0)
        ShellLayerScene.engineQueue.async { pictureChecks.wait() }
        defer { pictureChecks.signal() }
        vars = [:]
        host.updateVars()
        await changes.wait { host.failures.isEmpty }
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), ["test"])
        XCTAssertEqual(host.widgets["test"]?.generation, generation)
    }

    func testAnEntryDoesNotLeaveWhileABrokenFileIsSavedAgain() async throws {
        let compiles = ShellShaderGPU.device != nil
        let files = ["widgets/clock/init.luau", "widgets/test/glow.metal"]
        func save(mistakeAt line: Int) throws {
            let lines = String(repeating: "\n", count: line - 1)
            try write(lines + "function render(ctx) nope end", to: files[0])
            try write(lines + "float4 shade(float2 uv, constant OmniShader& shader) { return nope; }", to: files[1])
        }
        XCTAssertEqual(try ShellStyleFixture.prepare(into: root.appendingPathComponent("shell")), [])
        try place(["clock", "test"])
        try write(
            "function render(ctx) return ui.shader{ source = \"glow.metal\", w = 9, h = 9 } end",
            to: "widgets/test/init.luau"
        )
        try save(mistakeAt: 1)
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        func lists(_ line: Int) -> Bool {
            host.failure(of: "clock")?.message.hasPrefix("Using the built-in clock: \(files[0]):\(line):") == true
                && (!compiles || host.failure(of: "test")?.message.contains("glow.metal:\(line)") == true)
        }
        await changes.wait { lists(1) }
        let widgets = host.failures.map(\.widget)
        observed = host
        try save(mistakeAt: 2)
        host.rescan()
        await changes.wait { lists(2) }
        XCTAssertTrue(self.lists.allSatisfy { $0.map(\.widget) == widgets }, "\(self.lists)")
    }

    func testAnEntryDoesNotLeaveWhileAnotherBrokenShaderCompiles() async throws {
        guard ShellShaderGPU.device != nil else { throw MissingTestPrerequisite("Metal is not available") }
        func save(shader: String) throws {
            try write(
                "float4 shade(float2 uv, constant OmniShader& shader) { return nope; }", to: "widgets/test/\(shader)"
            )
            try write("""
            function render(ctx) return ui.shader{ source = "\(shader)", w = \(width), h = \(width) } end
            """, to: "widgets/test/init.luau")
        }
        try place(["test"])
        try save(shader: "glow.metal")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        await changes.wait { host.failures.first?.message.hasPrefix("glow.metal: ") == true }
        observed = host
        try save(shader: "glare.metal")
        host.rescan()
        await changes.wait { host.failures.first?.message.hasPrefix("glare.metal: ") == true }
        XCTAssertTrue(lists.allSatisfy { $0.count == 1 }, "\(lists)")
    }

    func testAFixedIslandLeavesTheListAlsoWhileItIsHidden() async throws {
        try write("""
        return { profiles = { default = { trailing = {}, island = { root = "home", displays = "all" } } } }
        """, to: "shell.luau")
        let box = "ui.box{ w = \(width), h = \(width) }"
        try write("function render(ctx) error(\"stopped\") end", to: "widgets/home/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        host.updateIslands([island(fullscreen: false)], level: .mainMenu)
        await changes.wait { host.failures.map(\.widget) == ["home"] }
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), [ShellFailureBadge.slot])
        host.updateIslands([island(fullscreen: true)], level: .mainMenu)
        try write("function render(ctx) return \(box) end", to: "widgets/home/init.luau")
        host.rescan()
        await changes.wait { host.failures.isEmpty }
        XCTAssertEqual(host.widgets["home"]?.renderedGeneration, 0)
    }

    private func choose(symbol: String, more: String = "") throws {
        try write("""
        return { profiles = { default = { trailing = { "test" },
            widgets = { test = { symbol = "\(symbol)"\(more) } } } } }
        """, to: "shell.luau")
    }

    private func offerSymbols() throws {
        try write("""
        return { options = {
            symbol = { type = "string", title = "Symbol", default = "clock", maxLength = 32 },
            wide = { type = "boolean", title = "Wide", default = false },
        } }
        """, to: "widgets/test/settings.luau")
    }

    private func save(picture path: String) throws {
        let image = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )?.representation(using: .png, properties: [:]))
        try image.write(to: root.appendingPathComponent("shell/\(path)"))
    }

    func testAPictureWarningLeavesWithTheOptionOrTheFileThatCausedIt() async throws {
        let files = ["own.png", "plain.png"]
        try offerSymbols()
        try write("""
        local own = omniwm.asset("@self/\(files[0])")
        function render(ctx)
            return ui.row{ ui.symbol{ name = ctx.data.settings.symbol },
                ui.image{ image = own, w = \(width), h = \(width) },
                ui.image{ image = "\(files[1])", w = \(width), h = \(width) } }
        end
        """, to: "widgets/test/init.luau")
        func correct(in host: ShellWidgetHost) throws {
            try choose(symbol: "star.fill")
            host.reloadConfig()
        }
        let additions = files.map { file in { (host: ShellWidgetHost) in
            try self.save(picture: "widgets/test/\(file)")
            host.rescan()
        } }
        for fixes in [[correct] + additions, additions.reversed() + [correct]] {
            for file in files {
                try? FileManager.default.removeItem(at: root.appendingPathComponent("shell/widgets/test/\(file)"))
            }
            try choose(symbol: "no.such.symbol")
            let (host, changes) = start()
            defer { host.stop() }
            await changes.wait { slot("test", in: host) != nil }
            let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
            let surface = try XCTUnwrap(view.surface)
            await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == fixes.count }
            let generation = host.widgets["test"]?.generation
            for (index, fix) in fixes.enumerated() {
                let left = fixes.count - index - 1
                try fix(host)
                if report("test", in: host)?.problems.count != left {
                    await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == left }
                }
                XCTAssertEqual(host.failures.isEmpty, left == 0, "\(host.failures)")
            }
            XCTAssertEqual(surface.fileImages.values.map(\.source.isEmpty), files.map(\.isEmpty))
            XCTAssertTrue(surface.fileImages.values.allSatisfy { $0.frames != nil })
            XCTAssertEqual(host.widgets["test"]?.generation, generation)
        }
    }

    func testAPictureThatIsAddedLeavesAPressAlone() async throws {
        let file = "plain.png"
        try place(["test"])
        try write("""
        function render(ctx)
            return ui.row{ ui.box{ w = \(width), h = \(width), onClick = function() end },
                ui.image{ image = "\(file)", w = \(width), h = \(width) } }
        end
        """, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        await changes.wait { host.failures.count == 1 }
        surface.press(at: CGPoint(x: width / 2, y: width / 2))
        let pressed = surface.pressed
        XCTAssertNotEqual(pressed, .none)
        try save(picture: "widgets/test/\(file)")
        host.rescan()
        XCTAssertEqual(host.failures, [])
        XCTAssertEqual(surface.pressed, pressed)
        XCTAssertNotNil(surface.fileImages.values.first?.frames)
    }

    func testAnotherWrongNameKeepsTheBadge() async throws {
        let names = ["no.such.symbol", "neither.this"]
        try offerSymbols()
        try write("""
        function render(ctx) return ui.symbol{ name = ctx.data.settings.symbol } end
        """, to: "widgets/test/init.luau")
        try choose(symbol: names[0])
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        await changes.wait { host.failures.count == 1 }
        let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        observed = host
        let symbolChecks = DispatchSemaphore(value: 0)
        ShellLayerScene.engineQueue.async { symbolChecks.wait() }
        defer { symbolChecks.signal() }
        try choose(symbol: names[1])
        host.reloadConfig()
        await waitForApply(to: [surface]) { surface.shows(ShellMissingPicture(symbol: names[1])) }
        symbolChecks.signal()
        let expected = ShellMissingPicture(symbol: names[1]).message
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems == [expected] }
        XCTAssertEqual(host.failures.map(\.message), [expected])
        XCTAssertTrue(lists.allSatisfy { $0.count == 1 }, "\(lists)")
    }

    func testANewOptionIsCheckedOnceAndNotWithEveryDrawing() async throws {
        try offerSymbols()
        try write("""
        function render(ctx)
            return ui.row{ ui.symbol{ name = ctx.data.settings.symbol },
                ui.box{ w = tonumber(ctx.data.vars.width or "\(width)"), h = \(width) } }
        end
        """, to: "widgets/test/init.luau")
        try choose(symbol: "no.such.symbol")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let state = try XCTUnwrap(host.widgets["test"])
        let package = try XCTUnwrap(state.package)
        let (deliveries, delivered) = AsyncStream.makeStream(of: ShellWidgetDelivery.self)
        var received = deliveries.makeAsyncIterator()
        let outbox = ShellWidgetOutbox { $0.values.forEach { delivered.yield($0) } }
        let widget = ShellWidgetPackage(name: "test", generation: package.generation, outbox: outbox)
        let failure = await widget.load(try host.widgetSource(of: state))
        XCTAssertNil(failure)
        DispatchQueue.main.asyncAfter(deadline: .now() + failureBound) { delivered.finish() }
        await widget.receive(.settings(try XCTUnwrap(host.config.widgetSettings["test"])))
        try choose(symbol: "star.fill")
        host.reloadConfig()
        let messages: [ShellWidgetMessage] = [
            .bars([Self.bar: ShellBarData()]), .settings(try XCTUnwrap(host.config.widgetSettings["test"])),
            .update(ShellWidgetData(vars: ["width": "\(2 * width)"])),
            .update(ShellWidgetData(vars: ["width": "\(3 * width)"]))
        ]
        var checks = 0
        var drawn = 0
        for (index, message) in messages.enumerated() {
            await widget.receive(message)
            while drawn <= index, let delivery = await received.next(isolation: #isolation) {
                if drawn > 0, delivery.drewNewOptions { checks += 1 }
                drawn = delivery.trees.values.first?.sequence ?? drawn
            }
        }
        XCTAssertEqual(drawn, messages.count)
        XCTAssertEqual(checks, 1)
        await widget.close()
    }

    func testOneMistakeIsStillListedAfterAFullListWasCorrected() async throws {
        let limit = ShellWidgetProblems.limit
        let last = "neither.this"
        try offerSymbols()
        try write("""
        function render(ctx)
            local row = {}
            for index = 1, ctx.data.settings.wide and 1 or \(limit) do
                row[index] = ui.symbol{ name = ctx.data.settings.wide and "\(last)" or "no.such.symbol." .. index }
            end
            return ui.row(row)
        end
        """, to: "widgets/test/init.luau")
        try choose(symbol: "clock")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == limit }
        try choose(symbol: "clock", more: ", wide = true")
        host.reloadConfig()
        await waitForWidgetReport(of: host) {
            report("test", in: host)?.problems == [ShellMissingPicture(symbol: last).message]
        }
        XCTAssertEqual(host.failures.map(\.message), [ShellMissingPicture(symbol: last).message])
    }

    func testADeletedPictureIsListedForImagesAndShaders() async throws {
        let files = ["shown.png", "texture.png"]
        try place(["test"])
        try write("float4 shade(float2 uv, constant OmniShader& shader) { return 0; }", to: "widgets/test/glow.metal")
        try write("""
        function render(ctx)
            return ui.row{ ui.image{ image = "\(files[0])", w = \(width), h = \(width) },
                ui.shader{ source = "glow.metal", texture = "\(files[1])", w = \(width), h = \(width) } }
        end
        """, to: "widgets/test/init.luau")
        for file in files { try save(picture: "widgets/test/\(file)") }
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        await picturesChecked()
        XCTAssertEqual(report("test", in: host)?.problems, [])
        XCTAssertNotNil(surface.fileImages.values.first?.frames)
        for file in files {
            try FileManager.default.removeItem(at: root.appendingPathComponent("shell/widgets/test/\(file)"))
        }
        host.rescan()
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == files.count }
        XCTAssertEqual(
            Set(report("test", in: host)?.problems ?? []), Set(files.map { "There is no picture \"\($0)\"." })
        )
        XCTAssertNil(surface.fileImages.values.first?.frames)
    }

    func testAnUnrelatedPictureLeavesTheOthersAlone() async throws {
        let file = "plain.png"
        try place(["test"])
        try write("""
        function render(ctx) return ui.image{ image = "\(file)", w = \(width), h = \(width) } end
        """, to: "widgets/test/init.luau")
        try save(picture: "widgets/test/\(file)")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        let picture = root.appendingPathComponent("shell/widgets/test/\(file)")
        try FileManager.default.removeItem(at: picture)
        host.refreshAssets(at: picture.deletingLastPathComponent().appendingPathComponent("unrelated.png"))
        XCTAssertNotNil(surface.fileImages.values.first?.frames)
        XCTAssertEqual(host.failures, [])
    }

    func testAPictureInAReusedPlaceNeverShowsTheOldOne() async throws {
        let file = "plain.png"
        try place(["test"])
        try write("""
        local missing = omniwm.asset("@self/missing.png")
        function render(ctx)
            if ctx.data.vars.replaced then return ui.image{ image = missing, w = \(2 * width), h = \(width) } end
            return ui.row{ ui.image{ image = "\(file)", w = \(width), h = \(width) } }
        end
        """, to: "widgets/test/init.luau")
        try save(picture: "widgets/test/\(file)")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        XCTAssertNotNil(surface.fileImages.values.first?.frames)
        vars = ["replaced": "yes"]
        host.updateVars()
        await changes.wait { slot("test", in: host)?.size.width == 2 * width }
        XCTAssertEqual(surface.fileImages.count, 1)
        XCTAssertNil(surface.fileImages.values.first?.frames)
    }

    func testAWarningOfAPopoutStaysUntilItsOptionIsCorrected() async throws {
        guard NSScreen.screens.contains(where: { $0.displayId == CGMainDisplayID() }) else {
            throw MissingTestPrerequisite("popouts need the main display")
        }
        let wrong = "no.such.symbol"
        let warning = [ShellMissingPicture(symbol: wrong).message]
        try offerSymbols()
        try write("""
        function render(ctx) return ui.box{ w = \(width), h = \(width) } end
        function popout(ctx)
            local settings = ctx.data.settings
            return ui.row{ ui.symbol{ name = settings.symbol },
                ui.box{ w = settings.wide and \(4 * width) or \(2 * width), h = \(width) } }
        end
        """, to: "widgets/test/init.luau")
        try choose(symbol: wrong)
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let corner = CGDisplayBounds(CGMainDisplayID()).origin
        func toggle() -> ShellWidgetSurface? {
            XCTAssertTrue(host.togglePopout(of: "test", on: Self.bar.monitor, anchor: ShellAnchor(
                frame: CGRect(x: corner.x + width, y: width, width: width, height: width), level: .popUpMenu
            )))
            return host.popout?.surface
        }
        var popout = try XCTUnwrap(toggle())
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems == warning }

        let narrow = popout.size.width
        try choose(symbol: wrong, more: ", wide = true")
        host.reloadConfig()
        await waitForApply(to: [popout]) { popout.size.width == narrow + 2 * width }
        host.refreshAssets(at: root.appendingPathComponent("unrelated.png"))
        await picturesChecked()
        XCTAssertEqual(report("test", in: host)?.problems, warning)

        try choose(symbol: "star.fill")
        host.reloadConfig()
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems == [] }
        XCTAssertEqual(host.failures, [])
        XCTAssertTrue(host.popout?.surface === popout)

        try choose(symbol: wrong)
        host.reloadConfig()
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems == warning }
        XCTAssertNil(toggle())
        await picturesChecked()
        XCTAssertEqual(host.failures.map(\.message), warning)
        try choose(symbol: "star.fill")
        host.reloadConfig()
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems == [] }

        popout = try XCTUnwrap(toggle())
        await waitForApply(to: [popout]) { popout.size.width > 0 }
        await picturesChecked()
        XCTAssertEqual(host.failures, [])
    }

    func testAWarningOfAPopoutWithoutAPlaceOnTheBarLeavesToo() async throws {
        guard NSScreen.screens.contains(where: { $0.displayId == CGMainDisplayID() }) else {
            throw MissingTestPrerequisite("popouts need the main display")
        }
        func choose(symbol: String) throws {
            try write("""
            return { profiles = { default = { leading = {}, center = {}, trailing = {}, systemStatsWidget = "test",
                widgets = { test = { symbol = "\(symbol)" } } } } }
            """, to: "shell.luau")
        }
        try offerSymbols()
        try write("""
        function render(ctx) return ui.box{ w = \(width), h = \(width) } end
        function popout(ctx) return ui.symbol{ name = ctx.data.settings.symbol } end
        """, to: "widgets/test/init.luau")
        try choose(symbol: "no.such.symbol")
        let (host, _) = start()
        defer { host.stop() }
        await waitForWidgetReport(of: host) { host.widgets["test"]?.declaration.hasPopout == true }
        let corner = CGDisplayBounds(CGMainDisplayID()).origin
        let anchor = ShellAnchor(
            frame: CGRect(x: corner.x + width, y: width, width: width, height: width), level: .popUpMenu
        )
        XCTAssertTrue(host.togglePopout(of: "test", on: Self.bar.monitor, anchor: anchor))
        await waitForWidgetReport(of: host) { host.failures.count == 1 }
        host.closePopout(animated: false)
        XCTAssertEqual(host.widgets["test"]?.instances.count, 0)
        try choose(symbol: "star.fill")
        host.reloadConfig()
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems == [] }
        XCTAssertEqual(host.failures, [])
    }

    func testAWarningAlsoLeavesWhenTheCorrectedOptionIsDrawnLater() async throws {
        try offerSymbols()
        try write("""
        function render(ctx)
            if ctx.data.vars.broken then error("stopped") end
            return ui.symbol{ name = ctx.data.settings.symbol }
        end
        """, to: "widgets/test/init.luau")
        try choose(symbol: "no.such.symbol")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == 1 }
        vars = ["broken": "yes"]
        host.updateVars()
        await waitForWidgetReport(of: host) { report("test", in: host)?.state == .failed }
        try choose(symbol: "star.fill")
        host.reloadConfig()
        host.place(try XCTUnwrap(host.widgets["test"]))
        vars = [:]
        host.updateVars()
        await waitForWidgetReport(of: host) {
            report("test", in: host)?.state == .loaded && report("test", in: host)?.problems == []
        }
        XCTAssertEqual(host.failures, [])
    }

    func testAWarningOfAnIslandComponentLeavesWithItsCorrectedOption() async throws {
        func choose(symbol: String) throws {
            try write("""
            return { profiles = { default = { trailing = {}, island = { root = "home", displays = "all",
                components = { { id = "part", widget = "part", symbol = "\(symbol)" } } } } } }
            """, to: "shell.luau")
        }
        try write("function render(ctx) return ui.component{ id = \"part\" } end", to: "widgets/home/init.luau")
        try write("""
        return { views = { "compact" },
            options = { symbol = { type = "string", title = "Symbol", default = "clock", maxLength = 32 } } }
        """, to: "widgets/part/component.manifest.luau")
        try write("""
        return { views = { compact = function(ctx) return ui.symbol{ name = ctx.instance.options.symbol } end } }
        """, to: "widgets/part/component.luau")
        try choose(symbol: "no.such.symbol")
        let (host, changes) = start()
        defer { host.stop() }
        host.updateIslands([island(fullscreen: false)], level: .mainMenu)
        await changes.wait { host.failures.map(\.widget) == ["home"] }
        let generation = host.widgets["home"]?.generation
        try choose(symbol: "star.fill")
        host.reloadConfig()
        await changes.wait { host.failures.isEmpty }
        XCTAssertEqual(host.widgets["home"]?.generation, generation)
        XCTAssertEqual(report("home", in: host)?.problems, [])
    }

    func testAWarningAboutAPictureThatComesAndGoesStays() async throws {
        try offerSymbols()
        try write("""
        function render(ctx)
            return if ctx.data.vars.asleep then ui.box{ w = \(width), h = \(width) }
                else ui.symbol{ name = "no.such.symbol" }
        end
        """, to: "widgets/test/init.luau")
        try choose(symbol: "clock")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        await changes.wait { host.failures.count == 1 }
        let warning = host.failures
        vars = ["asleep": "yes"]
        host.updateVars()
        await changes.wait { slot("test", in: host)?.size == CGSize(width: width, height: width) }
        await picturesChecked()
        XCTAssertEqual(host.failures, warning)
    }

    func testABarTooThinForTheBadgeShowsNone() async throws {
        try place(["gone"])
        let (host, _) = start()
        defer { host.stop() }
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), [ShellFailureBadge.slot])
        bars[Self.bar]?.style.height = ShellFailureBadge.size.height.nextDown
        host.updateBars()
        XCTAssertEqual(host.failures.count, 1)
        XCTAssertEqual(host.slots(for: Self.bar.monitor), [])
    }

    func testAnEntryGoesAwayWithAVersionThatDrawsNothing() async throws {
        try place(["test"])
        try write("""
        function render(ctx) return ui.box{ w = \(width), h = \(width), colour = "accent" } end
        """, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { host.failures.count == 1 && slot("test", in: host) != nil }
        try write("function render(ctx) return ui.box{ w = 0, h = 0 } end", to: "widgets/test/init.luau")
        host.rescan()
        await changes.wait { host.slots(for: Self.bar.monitor).isEmpty }
    }

    func testAnErrorOfAWidgetThatIsNotDrawnGoesAwayWhenItLoads() async throws {
        try write("""
        return { profiles = { default = { leading = {}, center = {}, trailing = {}, systemStatsWidget = "panel" } } }
        """, to: "shell.luau")
        try write("function render(ctx", to: "widgets/panel/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { host.failures.map(\.widget) == ["panel"] }
        XCTAssertEqual(host.widgets["panel"]?.instances.count, 0)
        try write("function render(ctx) return ui.box{ w = \(width), h = \(width) } end", to: "widgets/panel/init.luau")
        host.rescan()
        await changes.wait { host.failures.isEmpty }
    }

    func testAMissingShaderFileIsListedWhileABarOrAnIslandDrawsIt() async throws {
        let names = ["home", "test"]
        let source = "source = ctx.data.vars.shader"
        let size = "w = \(width), h = \(width)"
        try write("""
        return { profiles = { default = { trailing = { "test" }, island = { root = "home", displays = "all" } } } }
        """, to: "shell.luau")
        for (name, shaded) in zip(
            names,
            ["ui.stack{ \(size), effect = { \(source) } }", "ui.shader{ \(source), \(size) }"]
        ) {
            try write("""
            function render(ctx)
                return if ctx.data.vars.shader then \(shaded) else ui.box{ \(size) }
            end
            """, to: "widgets/\(name)/init.luau")
        }
        let (host, changes) = start()
        defer { host.stop() }
        host.updateIslands([island(fullscreen: false)], level: .mainMenu)
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertNotNil(host.surfaceView(widget: "test", key: Self.bar, scale: 2))
        let island = try XCTUnwrap(host.widgets["home"]?.instances.values.first)
        await waitForApply(to: [try XCTUnwrap(island.surface)]) { island.size.width == width }

        for file in ["gone.metal", "lost.metal"] {
            vars = ["shader": file]
            host.updateVars()
            await changes.wait("\(file): \(host.failures)") {
                host.failures.map(\.widget) == names
                    && host.failures.allSatisfy { $0.isError && $0.message.hasPrefix("\(file): ") }
            }
        }
        vars = [:]
        host.updateVars()
        await changes.wait { host.failures.isEmpty }
    }

    func testAShaderErrorLeavesTheListWithItsDisplay() async throws {
        let second = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 1))
        let name = "second"
        try place(["test"])
        try write("""
        function render(ctx)
            local shaded = ctx.data.bar.monitor == "\(name)"
            return if shaded then ui.shader{ source = "gone.metal", w = \(width), h = \(width) }
                else ui.box{ w = \(width), h = \(width) }
        end
        """, to: "widgets/test/init.luau")
        bars[second] = ShellBarData(monitor: name)
        let (host, changes) = start()
        defer { host.stop() }
        let displays = [Self.bar, second]
        await changes.wait { displays.allSatisfy { host.widgetSlots(for: $0.monitor).count == 1 } }
        for display in displays { XCTAssertNotNil(host.surfaceView(widget: "test", key: display, scale: 2)) }
        await changes.wait { host.failures.map(\.widget) == ["test"] }
        bars[second] = nil
        host.updateBars()
        await changes.wait { host.failures.isEmpty }
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), ["test"])
    }

    func testASplitBarShowsTheBadgeOnItsTrailingPart() async throws {
        try place(["gone"])
        bars = Dictionary(uniqueKeysWithValues: [WorkspaceBarIslandSlice.active, .secondary].map {
            (ShellBarKey(monitor: Self.bar.monitor, island: $0), ShellBarData(island: $0))
        })
        let (host, _) = start()
        defer { host.stop() }
        let slots = host.slots(for: Self.bar.monitor)
        XCTAssertEqual(slots.map(\.id), [ShellFailureBadge.slot])
        XCTAssertEqual(slots.map(\.island), [.secondary])
    }

    func testTheHoverTextHasAParagraphForEveryWidget() {
        let source = root.appendingPathComponent("init.luau")
        let failures = [("clock", "stopped"), ("volume", "a mistake (and 2 more)")].map {
            ShellWidgetFailure(widget: $0.0, message: $0.1, source: source)
        }
        XCTAssertEqual(ShellFailureBadge.text(failures), "clock: stopped\n\nvolume: a mistake (and 2 more)")
    }

    func testAWidgetNamedInTheConfigurationThatDoesNotExistGetsABadge() async throws {
        try place(["test", "gone"])
        let source = "function render(ctx) return ui.box{ w = \(width), h = \(width) } end"
        try write(source, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), [ShellFailureBadge.slot, "test"])
        XCTAssertEqual(host.failures.map(\.message), [ShellWidgetHost.missingWidget("gone")])
        XCTAssertEqual(host.widgetReport.problems, [ShellWidgetHost.missingWidget("gone")])

        try write(source, to: "widgets/gone/init.luau")
        host.scanSources()
        await changes.wait { host.failures.isEmpty && slot("gone", in: host)?.size.width == width }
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
        XCTAssertEqual(host.slots(for: Self.bar.monitor).map(\.id), [ShellFailureBadge.slot])
        XCTAssertEqual(host.failures.map(\.widget), [gone])
        let added = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 1))
        bars[added] = ShellBarData()
        host.updateBars()
        XCTAssertEqual(host.slots(for: added.monitor).map(\.id), [ShellFailureBadge.slot])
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
        let picture = ShellMissingPicture(symbol: symbol)
        XCTAssertEqual(report("test", in: host)?.problems, [picture.message])
        let old = surface.drawing

        let drawn = CGSize(width: width, height: width)
        try write("""
        function render(ctx) return ui.box{ w = \(width), h = \(width), ui.text{ text = "\(symbol)" } } end
        """, to: "widgets/test/init.luau")
        host.rescan()
        await changes.wait { host.failures.isEmpty && slot("test", in: host)?.size == drawn }
        surface.report(picture, from: old)
        XCTAssertEqual(report("test", in: host)?.problems, [])

        let state = try XCTUnwrap(host.widgets["test"])
        host.receive(missingPicture: picture, of: state)
        XCTAssertEqual(report("test", in: host)?.problems, [picture.message])
        state.renderedGeneration -= 1
        state.checkedGeneration = state.renderedGeneration
        var delivery = ShellWidgetDelivery(generation: state.generation)
        delivery.epoch = state.renderedEpoch
        delivery.trees = [ShellTreeKey(bar: Self.bar, view: .bar): .init(nodes: state.instances[Self.bar]?.nodes ?? [])]
        host.receive(["test": delivery])
        XCTAssertEqual(report("test", in: host)?.problems, [])
        await changes.wait { host.failures.isEmpty }

        let beforeComponents = surface.drawing
        host.syncComponents(of: state)
        surface.report(picture, from: beforeComponents)
        XCTAssertNil(state.loadingPackage)
        XCTAssertEqual(report("test", in: host)?.problems, [])
    }

    func testOnlyAnEditedComponentLoadsAnIslandWithAWarningInFull() async throws {
        let picture = ShellMissingPicture(symbol: "no.such.symbol")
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
        host.receive(missingPicture: picture, of: state)
        XCTAssertEqual(state.generation, generation)
        XCTAssertNil(state.loadingPackage)
        XCTAssertEqual(report("home", in: host)?.problems, [picture.message])
        XCTAssertEqual(host.failures.map(\.widget), ["home"])
        XCTAssertEqual(host.slots(for: Self.bar.monitor).first?.id, ShellFailureBadge.slot)
        host.syncComponents()
        XCTAssertEqual(state.generation, generation)
        XCTAssertNil(state.loadingPackage)
        XCTAssertEqual(report("home", in: host)?.problems, [picture.message])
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

    private func place(component name: String) throws {
        try place([name])
        try write("return { views = { \"bar\" } }", to: "widgets/\(name)/component.manifest.luau")
    }

    func testABarButtonDrawnByAComponentListsItsErrorsWhileTheyAreTrue() async throws {
        func save(_ body: String) throws {
            try write("return { views = { bar = function(ctx) \(body) end } }", to: "widgets/part/component.luau")
        }
        let box = "return ui.box{ w = \(width), h = \(width) }"
        try place(component: "part")
        try save("if ctx.data.vars.broken then error(\"stopped\") end \(box)")
        vars = ["broken": "yes"]
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { host.failures.map(\.widget) == ["part"] }
        XCTAssertTrue(host.failures.first?.message.contains("component.luau:1: stopped") == true, "\(host.failures)")
        XCTAssertNil(slot("part", in: host))
        let generation = host.widgets["part"]?.generation
        vars = [:]
        host.updateVars()
        await changes.wait { host.failures.isEmpty && slot("part", in: host) != nil }
        XCTAssertEqual(host.widgets["part"]?.generation, generation)

        for (broken, reason) in [
            ("return { views = { bar = function(ctx) nope", "component.luau:1:"),
            ("error(\"no part\")", "component.luau:1: no part"),
            ("return {}", "component must return a table with views"),
            ("return { views = {} }", "unknown component view")
        ] {
            try write(broken, to: "widgets/part/component.luau")
            host.rescan()
            await changes.wait("\(reason): \(host.failures)") {
                host.failures.first?.message.contains(reason) == true && slot("part", in: host) == nil
            }
            XCTAssertEqual(report("part", in: host)?.problems.count, 1)
            try save(box)
            host.rescan()
            await changes.wait("\(reason): \(host.failures)") {
                host.failures.isEmpty && slot("part", in: host) != nil
            }
        }
    }

    func testEntriesOfAnIslandDoNotLoadItAgainWhenAComponentIsEdited() async throws {
        let picture = "widgets/other/own.png"
        let parts = ["part", "other"]
        let components = parts.map { "{ id = \"\($0)\", widget = \"\($0)\" }" }.joined(separator: ", ")
        try write("""
        return { profiles = { default = { trailing = {},
            island = { root = "home", displays = "all", components = { \(components) } } } } }
        """, to: "shell.luau")
        try write("""
        function render(ctx) return ui.row{ ui.component{ id = "part" }, ui.component{ id = "other" } } end
        """, to: "widgets/home/init.luau")
        for part in parts {
            try write("return { views = { \"compact\" } }", to: "widgets/\(part)/component.manifest.luau")
        }
        let views = "return { views = { compact = function(ctx)"
        func edit(_ source: String) throws {
            try write(source, to: "widgets/part/component.luau")
        }
        try edit("\(views) return ui.box{} end } }")
        try write("""
        local own = omniwm.asset("@self/own.png")
        return { views = { compact = function(ctx) return ui.image{ image = own, w = \(width), h = \(width) } end } }
        """, to: "widgets/other/component.luau")
        try save(picture: picture)
        let (host, _) = start()
        defer { host.stop() }
        host.updateIslands([island(fullscreen: false)], level: .mainMenu)
        await waitForWidgetReport(of: host) { host.widgets["home"]?.instances.values.first?.surface != nil }
        let surface = try XCTUnwrap(host.widgets["home"]?.instances.values.first?.surface)
        let (loads, loaded) = boundedChanges()
        let refresh = host.resources.images.onAssetChange
        host.resources.images.onAssetChange = { refresh?($0)
            loaded.yield()
        }
        await loads.wait { surface.fileImages.values.first?.frames != nil }
        let generation = host.widgets["home"]?.generation
        XCTAssertEqual(report("home", in: host)?.problems, [])

        try FileManager.default.removeItem(at: root.appendingPathComponent("shell/\(picture)"))
        host.rescan()
        await waitForWidgetReport(of: host) { report("home", in: host)?.problems.count == 1 }
        XCTAssertNotNil(surface.fileImages.values.first?.frames)
        for (source, reason) in [
            ("\(views) error(\"stopped\") end } }", "stopped"), ("error(\"again\")", "again"),
            ("return { views = {} }", "unknown component view")
        ] {
            try edit(source)
            host.rescan()
            await waitForWidgetReport(of: host) {
                let problems = report("home", in: host)?.problems ?? []
                return problems.count == 2 && problems.contains { $0.hasSuffix(": \(reason)") }
            }
        }
        try edit("\(views) return ui.box{} end } }")
        host.rescan()
        await waitForWidgetReport(of: host) { report("home", in: host)?.problems.count == 1 }
        try save(picture: picture)
        host.rescan()
        await waitForWidgetReport(of: host) { report("home", in: host)?.problems == [] }
        XCTAssertEqual(host.widgets["home"]?.generation, generation)
    }

    func testAMistakeLeavesWithTheOptionThatCausedIt() async throws {
        try offerSymbols()
        try write("""
        function render(ctx) return ui.box{ w = \(width), h = \(width), align = ctx.data.settings.symbol } end
        """, to: "widgets/test/init.luau")
        try choose(symbol: "left")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { host.failures.first?.message.contains("can't be \"left\"") == true }
        let generation = host.widgets["test"]?.generation
        try choose(symbol: "right")
        host.reloadConfig()
        await changes.wait { host.failures.first?.message.contains("can't be \"right\"") == true }
        XCTAssertEqual(report("test", in: host)?.problems.count, 1)
        try choose(symbol: "center")
        host.reloadConfig()
        await changes.wait { host.failures.isEmpty }
        XCTAssertEqual(host.widgets["test"]?.generation, generation)
    }

    func testAMistakeOfAnIslandComponentLeavesWithItsOptionOrItsComponent() async throws {
        func choose(_ components: String) throws {
            try write("""
            return { profiles = { default = { trailing = {}, island = { root = "home", displays = "all",
                components = { \(components) } } } } }
            """, to: "shell.luau")
        }
        func part(_ align: String) -> String {
            "{ id = \"part\", widget = \"part\", align = \"\(align)\" }"
        }
        try write("function render(ctx) return ui.component{ id = \"part\" } end", to: "widgets/home/init.luau")
        try write("""
        return { views = { "compact" },
            options = { align = { type = "string", title = "Align", default = "center", maxLength = 32 } } }
        """, to: "widgets/part/component.manifest.luau")
        try write("""
        return { views = { compact = function(ctx) return ui.box{ align = ctx.instance.options.align } end } }
        """, to: "widgets/part/component.luau")
        try choose(part("left"))
        let (host, _) = start()
        defer { host.stop() }
        host.updateIslands([island(fullscreen: false)], level: .mainMenu)
        func lists(_ align: String?) async {
            await waitForWidgetReport(of: host) {
                let problems = report("home", in: host)?.problems ?? []
                guard let align else { return problems.isEmpty }
                return problems.count == 1 && problems[0].contains("can't be \"\(align)\"")
            }
        }
        await lists("left")
        let generation = host.widgets["home"]?.generation
        for (components, align) in [(part("right"), "right"), (part("top"), nil), (part("left"), "left"), ("", nil)] {
            try choose(components)
            host.reloadConfig()
            await lists(align)
        }
        XCTAssertEqual(host.widgets["home"]?.generation, generation)
    }

    func testTheSameMistakeOfTwoComponentsStaysUntilBothAreCorrected() async throws {
        let parts = ["part", "other"]
        let components = parts.map { "{ id = \"\($0)\", widget = \"\($0)\" }" }.joined(separator: ", ")
        try write("""
        return { profiles = { default = { trailing = {},
            island = { root = "home", displays = "all", components = { \(components) } } } } }
        """, to: "shell.luau")
        try write("""
        function render(ctx) return ui.row{ ui.component{ id = "part" }, ui.component{ id = "other" } } end
        """, to: "widgets/home/init.luau")
        func edit(_ part: String, _ property: String) throws {
            try write(
                "return { views = { compact = function(ctx) return ui.box{ \(property) = 4 } end } }",
                to: "widgets/\(part)/component.luau"
            )
        }
        for part in parts {
            try write("return { views = { \"compact\" } }", to: "widgets/\(part)/component.manifest.luau")
            try edit(part, "raduis")
        }
        let (host, _) = start()
        defer { host.stop() }
        host.updateIslands([island(fullscreen: false)], level: .mainMenu)
        func lists(_ properties: [String]) async {
            await waitForWidgetReport(of: host) {
                let problems = report("home", in: host)?.problems ?? []
                return problems.count == properties.count
                    && properties.allSatisfy { property in problems.contains { $0.contains("\"\(property)\"") } }
            }
        }
        await lists(["raduis"])
        let generation = host.widgets["home"]?.generation
        for (part, property, listed) in [
            ("part", "rdius", ["raduis", "rdius"]), ("part", "radius", ["raduis"]), ("other", "radius", [])
        ] {
            try edit(part, property)
            host.rescan()
            await lists(listed)
        }
        XCTAssertEqual(host.widgets["home"]?.generation, generation)
    }

    func testAShaderErrorOfAPopoutAndADrawerLeavesWithThem() async throws {
        let main = Monitor.ID(displayId: CGMainDisplayID())
        guard NSScreen.screens.contains(where: { $0.displayId == main.displayId }) else {
            throw MissingTestPrerequisite("popouts need the main display")
        }
        bars = [ShellBarKey(monitor: main): ShellBarData()]
        try write("""
        return { profiles = { default = { trailing = { "test" }, drawer = { side = { widgets = { "test" } } } } } }
        """, to: "shell.luau")
        try write("""
        function render(ctx) return ui.box{ w = \(width), h = \(width) } end
        function popout(ctx) return ui.shader{ source = "gone.metal", w = \(width), h = \(width) } end
        """, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { host.widgetSlots(for: main).count == 1 }
        XCTAssertTrue(host.togglePopout(of: "test", on: main))
        await changes.wait { host.failures.first?.message.hasPrefix("gone.metal: ") == true }
        host.closePopout(animated: false)
        await changes.wait { host.failures.isEmpty }
        XCTAssertTrue(host.toggleDrawer("side", on: main))
        await changes.wait { host.failures.first?.message.hasPrefix("gone.metal: ") == true }
        host.closeDrawer(animated: false)
        await changes.wait { host.failures.isEmpty }
    }

    func testABrokenAssetIsListedWhileItsLastGoodVersionStaysOnScreen() async throws {
        guard ShellShaderGPU.device != nil else { throw MissingTestPrerequisite("Metal is not available") }
        let files = ["art/glow.metal", "art/own.png", "art/texture.png"]
        let good = "float4 shade(float2 uv, constant OmniShader& shader) { return float4(1); }"
        let size = "w = \(width), h = \(width)"
        try place(["test"])
        try write(good, to: "widgets/test/\(files[0])")
        for file in files.dropFirst() { try save(picture: "widgets/test/\(file)") }
        try write("""
        local glow = omniwm.asset("@self/\(files[0])")
        local own, texture = omniwm.asset("@self/\(files[1])"), omniwm.asset("@self/\(files[2])")
        function render(ctx)
            return ui.row{ ui.shader{ source = glow, \(size) }, ui.image{ image = own, \(size) },
                ui.shader{ source = glow, texture = texture, \(size) },
                ui.stack{ \(size), effect = { source = glow, fps = 0 } } }
        end
        """, to: "widgets/test/init.luau")
        let (host, changes) = start()
        defer { host.stop() }
        await changes.wait { slot("test", in: host) != nil }
        let view = try XCTUnwrap(host.surfaceView(widget: "test", key: Self.bar, scale: 2) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        let (loads, loaded) = boundedChanges()
        let refresh = host.resources.shaders.onAssetChange
        var drawnShader: String?
        host.resources.shaders.onAssetChange = { refresh?($0)
            drawnShader = $0.lastPathComponent
            loaded.yield()
        }
        let refreshImages = host.resources.images.onAssetChange
        host.resources.images.onAssetChange = { refreshImages?($0)
            loaded.yield()
        }
        func ready() -> Bool {
            surface.shaders.values.allSatisfy { $0.program.pipeline != nil }
                && surface.fileImages.values.allSatisfy { $0.frames != nil } && !host.resources.images.isLoading
        }
        await loads.wait { ready() && drawnShader.map(files[0].hasSuffix) == true }
        let scene = surface.scene
        func effects() -> Int {
            ShellLayerScene.engineQueue.sync { scene.effects.count }
        }
        XCTAssertEqual(effects(), 1)
        XCTAssertEqual(host.failures, [])
        let generation = host.widgets["test"]?.generation
        let folder = root.appendingPathComponent("shell/widgets/test/art")
        let away = root.appendingPathComponent("away")

        try FileManager.default.moveItem(at: folder, to: away)
        host.rescan()
        await waitForWidgetReport(of: host) { report("test", in: host)?.problems.count == 2 }
        await changes.wait { host.failures.first?.message.contains("glow.metal") == true }
        XCTAssertTrue(ready())
        try FileManager.default.moveItem(at: away, to: folder)
        host.rescan()
        await changes.wait { host.failures.isEmpty }
        XCTAssertEqual(report("test", in: host)?.problems, [])

        for (broken, reason) in [("return nope;", "nope"), ("return later;", "later")] {
            try write(good.replacingOccurrences(of: "return float4(1);", with: broken), to: "widgets/test/\(files[0])")
            host.rescan()
            await changes.wait("\(host.failures)") { host.failures.first?.message.contains("'\(reason)'") == true }
            XCTAssertTrue(
                host.failures.first?.message.hasPrefix("glow.metal: glow.metal:1") == true
                    || host.failures.first?.message.hasPrefix("\(files[0]): \(files[0]):1") == true,
                "\(host.failures)"
            )
            XCTAssertTrue(ready())
            XCTAssertEqual(effects(), 1)
        }
        try write(good, to: "widgets/test/\(files[0])")
        host.rescan()
        await changes.wait { host.failures.isEmpty }
        XCTAssertTrue(ready())
        XCTAssertEqual(host.widgets["test"]?.generation, generation)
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
