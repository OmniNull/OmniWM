// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ShellScriptProblemTests: XCTestCase {
    private static let bar = ShellBarKey(monitor: Monitor.ID(displayId: 92_312))
    private let width = 10

    private final class Listed {
        var reports: [[String]] = []
        var problems: [String] {
            reports.last ?? []
        }

        var causes: Set<String> {
            Set(problems.map { $0.components(separatedBy: ". ")[0] })
        }
    }

    private func package(
        _ source: ShellWidgetSource, bars: [ShellBarKey: ShellBarData] = [ShellScriptProblemTests.bar: ShellBarData()]
    ) async -> (ShellWidgetPackage, Listed) {
        let listed = Listed()
        let outbox = ShellWidgetOutbox(problems: { _, _, problems in listed.reports.append(problems) }, drain: { _ in })
        let widget = ShellWidgetPackage(name: "test", generation: 1, outbox: outbox)
        let failure = await widget.load(source)
        XCTAssertNil(failure)
        await send(.bars(bars), to: widget)
        return (widget, listed)
    }

    private func send(_ message: ShellWidgetMessage, to widget: ShellWidgetPackage) async {
        await widget.receive(message)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    func testAComponentErrorOfAPopoutLeavesWithThePopout() async throws {
        var source = ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx) return ui.box{ w = \(width), h = \(width) } end
        function popout(ctx) return ui.component{ id = "first", view = "compact" } end
        """, modules: [.init(
            path: "look/widgets/part/component.luau",
            source: "return { views = { compact = function(ctx) error(\"stopped\") end } }"
        )])
        source.components = [ShellComponentInstance(id: "first", widget: "part")]
        let (widget, listed) = await package(source)
        for _ in 0 ..< 2 {
            await send(.popout(Self.bar, true), to: widget)
            XCTAssertEqual(listed.problems.count, 1)
            XCTAssertTrue(listed.problems.first?.hasPrefix("ui.component \"first\": ") == true, "\(listed.problems)")
            await send(.popout(Self.bar, false), to: widget)
            XCTAssertEqual(listed.problems, [])
        }
        await widget.close()
    }

    func testAComponentIsListedOnlyWhileItIsAskedForSomethingItDoesNotHave() async throws {
        var source = ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx) return ui.component{ id = "first", view = ctx.data.vars.view } end
        """, modules: [.init(
            path: "look/widgets/part/component.luau",
            source: "return { views = { compact = function(ctx) return ui.box{} end } }"
        )])
        source.components = [ShellComponentInstance(id: "first", widget: "part")]
        let (widget, listed) = await package(source)
        for (view, problems) in [("wide", ["ui.component \"first\": unknown component view"]), ("compact", [])] {
            await send(.update(ShellWidgetData(vars: ["view": view])), to: widget)
            XCTAssertEqual(listed.problems, problems)
        }
        await widget.close()
    }

    func testAnErrorOfAnActivityOrAnOptionIsListedWhileItIsTrue() async throws {
        func source(amount: Double) -> ShellWidgetSource {
            var source = ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
            function render(ctx)
                omniwm.components.activity("first")
                return ui.component{ id = "first", view = "compact" }
            end
            """, modules: [.init(path: "look/widgets/part/component.luau", source: """
            return {
                activity = function(ctx) if ctx.data.vars.broken then error("no activity") end return {} end,
                options = function(instance) if instance.options.amount > 1 then error("too much") end end,
                views = { compact = function(ctx) return ui.box{} end },
            }
            """)])
            source.components = [ShellComponentInstance(
                id: "first", widget: "part", options: ["amount": .number(amount)]
            )]
            return source
        }
        let (widget, listed) = await package(source(amount: 1))
        let steps: [(ShellWidgetMessage, String?)] = [
            (.update(ShellWidgetData(vars: ["broken": "yes"])), "no activity"),
            (.update(ShellWidgetData()), nil),
            (.components(source(amount: 2)), "too much"),
            (.components(source(amount: 0)), nil)
        ]
        for (message, reason) in steps {
            await send(message, to: widget)
            XCTAssertEqual(listed.problems.count, reason == nil ? 0 : 1, "\(listed.problems)")
            if let reason { XCTAssertTrue(listed.problems.first?.hasSuffix(reason) == true, "\(listed.problems)") }
        }
        await widget.close()
    }

    private func settings(_ align: String) -> ShellWidgetMessage {
        var writer = ShellValueWriter()
        writer.map(1)
        writer.key("align")
        writer.string(align)
        return .settings(writer.bytes)
    }

    func testEachDisplayKeepsItsOwnMistakesWhenAnOptionChanges() async throws {
        let (widget, listed) = await package(ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx)
            if ctx.select("bar", "style", "vertical") then return ui.box{ raduis = 4 } end
            return ui.box{ key = "bar", align = ctx.data.settings.align }
        end
        """, modules: []))
        let upright = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 1))
        let third = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 2))
        await send(settings("left"), to: widget)
        await send(.bars([
            Self.bar: ShellBarData(), upright: ShellBarData(style: ShellBarStyle(vertical: true)), third: ShellBarData()
        ]), to: widget)
        let own = listed.problems.filter { $0.contains("\"raduis\"") }
        XCTAssertEqual(own.count, 1, "\(listed.problems)")
        XCTAssertEqual(listed.problems.count, 2, "\(listed.problems)")
        let known = listed.reports.count
        for (align, count) in [("right", 2), ("center", 1), ("left", 2)] {
            await send(settings(align), to: widget)
            XCTAssertEqual(listed.problems.count, count, "\(listed.problems)")
            XCTAssertTrue(listed.problems.contains(own[0]), "\(listed.problems)")
        }
        XCTAssertEqual(listed.reports.count, known + 3, "\(listed.reports)")
        await widget.close()
    }

    func testAFailedStartAndAFailedOptionLeaveOnTheirOwn() async throws {
        func source(amount: Double) -> ShellWidgetSource {
            var source = ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
            function render(ctx) return ui.component{ id = "first", view = "compact" } end
            """, modules: [.init(path: "look/widgets/part/component.luau", source: """
            return {
                init = function(instance) error("no start") end,
                options = function(instance) if instance.options.amount > 2 then error("too much") end end,
                views = { compact = function(ctx) return ui.box{} end },
            }
            """)])
            source.components = [ShellComponentInstance(
                id: "first", widget: "part", options: ["amount": .number(amount)]
            )]
            return source
        }
        let (widget, listed) = await package(source(amount: 1))
        for (amount, reasons) in [(2.0, ["no start"]), (3, ["no start", "too much"]), (1, ["no start"])] {
            await send(.components(source(amount: amount)), to: widget)
            XCTAssertEqual(listed.problems.count, reasons.count, "\(listed.problems)")
            for reason in reasons { XCTAssertTrue(listed.problems.contains { $0.hasSuffix(reason) }, reason) }
        }
        await widget.close()
    }

    func testAWidgetThatFailsKeepsOnlyTheMistakesOfItsLastTry() async throws {
        let (widget, listed) = await package(ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx)
            local box = ui.box{ key = "bar", align = ctx.data.settings.align }
            return ui.stack{ box, if ctx.data.settings.align == "center" then nil else ui.input{} }
        end
        """, modules: []))
        for align in ["left", "right", "up", "down"] {
            await send(settings(align), to: widget)
            XCTAssertEqual(listed.problems.count, 1, "\(listed.problems)")
            XCTAssertTrue(listed.problems.first?.contains("\"\(align)\"") == true, "\(listed.problems)")
        }
        await send(settings("center"), to: widget)
        XCTAssertEqual(listed.problems, [])
        await widget.close()
    }

    func testOnlyMistakesThatAreLookedForAgainLeaveWithAnOption() async throws {
        func wrong(_ element: String, _ align: String) -> String {
            "\(element): \"align\" can't be \"\(align)\""
        }
        let unrelated = "ui.box: \"radius\" can't be \"none\""
        let (widget, listed) = await package(ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx) return ui.box{ key = "bar", align = ctx.data.settings.align, w = 1, h = 1 } end
        function popout(ctx)
            return ui.stack{ ui.box{ radius = "none" }, ui.box{ key = "out", align = ctx.data.settings.align } }
        end
        """, modules: []))
        let bar = "ui.box \"bar\""
        let out = "ui.box \"out\""
        await send(settings("left"), to: widget)
        await send(.popout(Self.bar, true), to: widget)
        let popout = listed.causes.subtracting([wrong(bar, "left"), wrong(out, "left")])
        XCTAssertEqual(popout.count, 1, "\(listed.problems) \(unrelated)")
        await send(.popout(Self.bar, false), to: widget)
        XCTAssertEqual(listed.causes, popout.union([wrong(bar, "left"), wrong(out, "left")]))
        await send(settings("right"), to: widget)
        XCTAssertEqual(listed.causes, popout.union([wrong(bar, "right"), wrong(out, "left")]))
        await send(settings("center"), to: widget)
        XCTAssertEqual(listed.causes, popout.union([wrong(out, "left")]))
        await send(.popout(Self.bar, true), to: widget)
        XCTAssertEqual(listed.causes, popout)
        await widget.close()
    }

    private func island(visible: Bool) -> ShellBarData {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let monitor = Monitor(
            id: Self.bar.monitor, displayId: Self.bar.monitor.displayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Island"
        )
        return ShellBarData(surface: ShellIslandData(
            monitor: monitor, geometry: ShellIslandGeometry(monitor: monitor, size: CGSize(width: 760, height: 300)),
            visible: visible, fullscreen: !visible
        ))
    }

    private func component(
        _ part: String?, main: String = "function render(ctx) return ui.component{ id = \"first\" } end"
    ) -> ShellWidgetSource {
        var source = ShellWidgetSource(
            chunk: "@look/widgets/test/init.luau",
            main: main,
            modules: part.map { [.init(path: "look/widgets/part/component.luau", source: $0)] } ?? []
        )
        source.components = part == nil ? [] : [ShellComponentInstance(id: "first", widget: "part")]
        return source
    }

    private let good = "return { views = { compact = function(ctx) return ui.box{} end } }"
    private let stops = "return { views = { compact = function(ctx) error(\"stopped\") end } }"

    func testAnErrorLeavesWhileItsIslandIsHidden() async throws {
        for broken in [stops, "error(\"no part\")"] {
            for next in [good, nil] {
                let (widget, listed) = await package(component(broken), bars: [Self.bar: island(visible: true)])
                XCTAssertEqual(listed.problems.count, 1)
                await send(.bars([Self.bar: island(visible: false)]), to: widget)
                XCTAssertEqual(listed.problems.count, 1)
                for visible in [false, true] {
                    await send(
                        visible ? .bars([Self.bar: island(visible: true)]) : .components(component(next)),
                        to: widget
                    )
                    XCTAssertEqual(listed.problems, [], "\(broken) \(next ?? "removed")")
                }
                await widget.close()
            }
        }
    }

    func testAnErrorOfAHiddenIslandIsListedAgainWithIt() async throws {
        let (widget, listed) = await package(component("error(\"no part\")"), bars: [Self.bar: island(visible: true)])
        await send(.bars([Self.bar: island(visible: false)]), to: widget)
        await send(.components(component("error(\"still no part\")")), to: widget)
        XCTAssertEqual(listed.problems, [])
        await send(.bars([Self.bar: island(visible: true)]), to: widget)
        XCTAssertEqual(listed.problems.count, 1)
        XCTAssertTrue(listed.problems.first?.hasSuffix("still no part") == true, "\(listed.problems)")
        await widget.close()
    }

    func testOneMistakeOfManyComponentsHidesNoOther() async throws {
        let parts = (0 ... Int(OMNI_PROBLEM_LIMIT)).map { "part-\($0)" }
        let ids = parts + ["other"]
        var source = ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx)
            local parts = {}
            for _, id in { \(ids.map { "\"\($0)\"" }.joined(separator: ", ")) } do
                parts[#parts + 1] = ui.component{ id = id }
            end
            return ui.stack(parts)
        end
        """, modules: [("part", "raduis"), ("other", "colour")].map { name, property in .init(
            path: "look/widgets/\(name)/component.luau",
            source: "return { views = { compact = function(ctx) return ui.box{ \(property) = 4 } end } }"
        ) })
        source.components = parts.map { ShellComponentInstance(id: $0, widget: "part") }
            + [ShellComponentInstance(id: "other", widget: "other")]
        let (widget, listed) = await package(source)
        XCTAssertEqual(listed.problems.count, 2, "\(listed.problems)")
        await widget.close()
    }

    func testAnErrorWithAChangingValueIsReportedOnce() async throws {
        let part = "return { views = { compact = function(ctx) error(\"value \" .. (ctx.data.vars.n or 0)) end } }"
        let (widget, listed) = await package(component(part))
        let first = listed.reports
        XCTAssertEqual(first.count, 1)
        for n in 1 ... 3 { await send(.update(ShellWidgetData(vars: ["n": "\(n)"])), to: widget) }
        XCTAssertEqual(listed.reports, first)
        await send(settings("left"), to: widget)
        await send(.update(ShellWidgetData(vars: ["n": "4"])), to: widget)
        XCTAssertTrue(listed.problems.first?.hasSuffix("value 4") == true, "\(listed.reports)")
        await widget.close()
    }

    func testEachWrongChildIsAMistakeOfItsOwn() async throws {
        let other = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 1))
        let upright = ShellBarData(style: ShellBarStyle(vertical: true))
        let (widget, listed) = await package(ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx)
            if ctx.select("bar", "style", "vertical") then return ui.text{ "A" } end
            return ui.text{ false, 42 }
        end
        """, modules: []), bars: [Self.bar: ShellBarData(), other: upright])
        XCTAssertEqual(listed.problems.count, 2, "\(listed.problems)")
        await send(.bars([Self.bar: ShellBarData()]), to: widget)
        XCTAssertEqual(listed.problems, ["ui.text: child 2 is not an element."])
        await widget.close()
    }

    func testAnActivityThatIsNoFunctionIsNamed() async throws {
        let part = "return { activity = true, views = { compact = function(ctx) return ui.box{} end } }"
        let (widget, listed) = await package(component(part, main: """
        function render(ctx)
            omniwm.components.activity("first")
            return ui.component{ id = "first" }
        end
        """))
        XCTAssertEqual(listed.problems, ["ui.component \"first\": activity must be a function"])
        await widget.close()
    }

    func testTheMistakesOfADisplayLeaveWithIt() async throws {
        let other = ShellBarKey(monitor: Monitor.ID(displayId: Self.bar.monitor.displayId + 1))
        let upright = ShellBarData(style: ShellBarStyle(vertical: true))
        let (widget, listed) = await package(ShellWidgetSource(chunk: "@look/widgets/test/init.luau", main: """
        function render(ctx)
            local wrong = if ctx.select("bar", "style", "vertical") then "raduis" else "colour"
            return ui.box{ [wrong] = 4 }
        end
        """, modules: []), bars: [Self.bar: ShellBarData(), other: upright])
        XCTAssertEqual(listed.problems.count, 2, "\(listed.problems)")
        await send(.bars([Self.bar: ShellBarData()]), to: widget)
        XCTAssertEqual(listed.problems.count, 1)
        XCTAssertTrue(listed.problems.first?.contains("\"colour\"") == true, "\(listed.problems)")
        await widget.close()
    }
}
