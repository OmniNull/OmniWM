// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellStatsWidgetTests: XCTestCase {
    private final class Renders {
        var bar = 0
    }

    private static let bar = ShellBarKey(monitor: Monitor.ID(displayId: 92_601))

    private static func bar(focused: String, names: [String], vertical: Bool = false) -> ShellBarData {
        var data = ShellBarData()
        data.style.vertical = vertical
        data.workspaces = names.map { ShellBarWorkspace(id: $0, name: $0, focused: $0 == focused, windows: []) }
        return data
    }

    private func delivered() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func testTheStatsBarItemIgnoresFocusAndWorkspaceChanges() async throws {
        let renders = Renders()
        let outbox = ShellWidgetOutbox { batch in
            if batch["stats"]?.trees[ShellTreeKey(bar: Self.bar, view: .bar)] != nil {
                renders.bar += 1
            }
        }
        let package = ShellWidgetPackage(name: "stats", generation: 1, outbox: outbox)
        let bundled = try ShellRenderedWidget.bundledSource("stats")
        let counted = ShellWidgetSource(chunk: bundled.chunk, main: bundled.main + """

        local drawn = render
        local renders = 0
        function render(ctx)
            renders += 1
            return ui.row{ drawn(ctx), ui.text{ text = tostring(renders) } }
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
        await delivered()
        let shown = renders.bar
        XCTAssertGreaterThan(shown, 0)

        for focused in names.dropFirst() {
            await package.receive(.bars([Self.bar: Self.bar(focused: focused, names: names)]))
        }
        await package.receive(.bars([Self.bar: Self.bar(focused: names[0], names: names + ["4"])]))
        await delivered()
        XCTAssertEqual(renders.bar, shown, "focus and workspace changes rerendered the stats bar item")

        await package.receive(.bars([Self.bar: Self.bar(focused: names[0], names: names, vertical: true)]))
        await delivered()
        XCTAssertGreaterThan(renders.bar, shown, "a vertical bar must still redraw it")
        await package.close()
    }
}
