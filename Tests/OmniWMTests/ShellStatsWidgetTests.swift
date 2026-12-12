// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ShellStatsWidgetTests: XCTestCase {
    private final class Renders {
        var horizontal = 0
        var vertical: Int?
    }

    private static let bar = ShellBarKey(monitor: Monitor.ID(displayId: 92_601))
    private static let marker = "renders"

    private static func bar(focused: String, names: [String], vertical: Bool = false) -> ShellBarData {
        var data = ShellBarData()
        data.style.vertical = vertical
        data.workspaces = names.map { ShellBarWorkspace(id: $0, name: $0, focused: $0 == focused, windows: []) }
        return data
    }

    private static func count(_ delivery: ShellWidgetDelivery, into renders: Renders) {
        let text = ShellTextStore()
        text.ingest(delivery.strings, count: delivery.stringCount)
        for string in text.strings {
            let fields = string.split(separator: ":")
            guard fields.count == 3, fields[0] == marker, let count = Int(fields[2]) else { continue }
            if fields[1] == "vertical" {
                renders.vertical = max(renders.vertical ?? 0, count)
            } else {
                renders.horizontal = max(renders.horizontal, count)
            }
        }
    }

    func testTheStatsBarItemIgnoresFocusAndWorkspaceChanges() async throws {
        let renders = Renders()
        let (changes, changed) = boundedChanges()
        let outbox = ShellWidgetOutbox { batch in
            if let delivery = batch["stats"] { Self.count(delivery, into: renders) }
            changed.yield()
        }
        let package = ShellWidgetPackage(name: "stats", generation: 1, outbox: outbox)
        let bundled = try ShellRenderedWidget.bundledSource("stats")
        let counted = ShellWidgetSource(chunk: bundled.chunk, main: bundled.main + """

        local drawn = render
        local renders = 0
        function render(ctx)
            renders += 1
            local side = if ctx.select("bar", "style", "vertical") then "vertical" else "horizontal"
            return ui.row{ drawn(ctx), ui.text{ text = "\(Self.marker):" .. side .. ":" .. renders } }
        end
        """, modules: bundled.modules)
        let failure = await package.load(counted)
        XCTAssertNil(failure)
        var data = ShellWidgetData()
        data.cpu = 12
        data.memory = 40
        await package.receive(.update(data))
        let names = ["1", "2", "3"]
        await package.receive(.bars([Self.bar: Self.bar(focused: names[0], names: names)]))
        await changes.wait("the stats bar item never rendered") { renders.horizontal > 0 }
        let shown = renders.horizontal

        for focused in names.dropFirst() {
            await package.receive(.bars([Self.bar: Self.bar(focused: focused, names: names)]))
        }
        await package.receive(.bars([Self.bar: Self.bar(focused: names[0], names: names + ["4"])]))
        await package.receive(.bars([Self.bar: Self.bar(focused: names[0], names: names, vertical: true)]))
        await changes.wait("a vertical bar must still redraw it") { renders.vertical != nil }
        XCTAssertEqual(renders.vertical, shown + 1, "focus and workspace changes rerendered the stats bar item")
        await package.close()
    }

    func testOnlyAStatsViewThatDrawsAGraphFollowsTheClock() throws {
        let widget = try ShellRenderedWidget("stats")
        widget.set("settings") { ShellServiceValue.object(["variant": .text("graph")]).write(to: &$0) }
        widget.set("cpu") { $0.number(12) }
        widget.set("memory") { $0.number(40) }
        func follows(_ view: omni_view) -> Bool {
            var stats = omni_render_stats()
            var error = [CChar](repeating: 0, count: 256)
            XCTAssertEqual(
                omni_instance_render(widget.instance, view, widget.renderBudget, &stats, &error, error.count),
                OMNI_OK
            )
            return stats.deps & ShellDataKey.seconds.bit != 0
        }
        for vertical in [false, true] {
            var bar = ShellBarData()
            bar.style.vertical = vertical
            widget.render(bar)
            XCTAssertEqual(follows(OMNI_VIEW_BAR), !vertical, "vertical \(vertical)")
            XCTAssertTrue(follows(OMNI_VIEW_POPOUT), "vertical \(vertical)")
        }
    }

    func testStatsHistoryKeepsFlatStretchesAndSamplesMemoryWhileCPUIsFlat() throws {
        let widget = try ShellRenderedWidget.probe("""
        local stats = require("../lib/stats")
        function render(ctx)
            local state = stats.state(ctx)
            local rows = {}
            for _, entry in state.meters do
                local values = {}
                for _, value in entry.history or {} do
                    values[#values + 1] = tostring(value)
                end
                rows[#rows + 1] = ui.text{ text = entry.key .. "=" .. table.concat(values, ",") }
            end
            return ui.column(rows)
        end
        """, modulesOf: "stats")
        let interval = try ShellRenderedWidget.bundledNumber("module.interval", requiring: "stats", from: "stats")
        widget.set("settings") { ShellServiceValue.object(["variant": .text("graph")]).write(to: &$0) }
        let cpu = 7.0
        let memory = [40.0, 41.0, 41.0]
        var seconds = 1_765_450_000.0
        widget.set("cpu") { $0.number(cpu) }
        for value in memory {
            widget.set("seconds") { $0.number(seconds) }
            widget.set("memory") { $0.number(value) }
            widget.render(ShellBarData())
            seconds += interval
        }
        let flat = Array(repeating: cpu, count: memory.count)
        XCTAssertTrue(widget.strings().contains("cpu=" + flat.map { String(Int($0)) }.joined(separator: ",")))
        XCTAssertTrue(widget.strings().contains("memory=" + memory.map { String(Int($0)) }.joined(separator: ",")))

        widget.set("seconds") { $0.number(seconds - interval) }
        widget.render(ShellBarData())
        XCTAssertTrue(widget.strings().contains("cpu=" + flat.map { String(Int($0)) }.joined(separator: ",")))
    }
}
