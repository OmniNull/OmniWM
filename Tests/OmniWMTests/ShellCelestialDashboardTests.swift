// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMScriptHost
import OmniWMShellCore
import XCTest

@MainActor
final class ShellCelestialDashboardTests: XCTestCase {
    private static let tabs = ["Dashboard", "Media", "Performance", "Weather"]

    func testOneSwipeMovesOneTab() throws {
        try withDashboard { widget in
            for (points, from, to) in [
                (-6.0, "Dashboard", "Media"), (-6.0, "Media", "Performance"), (6.0, "Performance", "Media")
            ] {
                var shown: [String] = []
                for (phase, dy) in [
                    (ShellEvent.Phase.began, 0.0), (.began, 0.0), (.changed, points), (.changed, points),
                    (.changed, -points), (.ended, 0.0)
                ] {
                    try scroll(widget, dy: dy, phase: phase, precise: true)
                    try shown.append(selected(in: widget))
                }
                XCTAssertEqual(shown, [from, from, to, to, to, to])
            }
        }
    }

    func testASwipeThatMovesAtOnceMovesOneTab() throws {
        try withDashboard { widget in
            for (phase, dy) in [(ShellEvent.Phase.began, -1.0), (.changed, -6), (.ended, 0)] {
                try scroll(widget, dy: dy, phase: phase, precise: true)
                XCTAssertEqual(try selected(in: widget), "Media")
            }
        }
    }

    func testEachWheelStepMovesOneTabAndStopsAtTheEnds() throws {
        try withDashboard { widget in
            for tab in Self.tabs.dropFirst() + Self.tabs.suffix(1) {
                try scroll(widget, dy: -1)
                XCTAssertEqual(try selected(in: widget), tab)
            }
            try scroll(widget, dy: 0)
            XCTAssertEqual(try selected(in: widget), Self.tabs.last)
            for tab in Self.tabs.dropLast().reversed() + Self.tabs.prefix(1) {
                try scroll(widget, dy: 1)
                XCTAssertEqual(try selected(in: widget), tab)
            }
        }
    }

    private func scroll(
        _ widget: ShellRenderedWidget, dy: Double, phase: ShellEvent.Phase? = nil, precise: Bool = false
    ) throws {
        var event = ShellEvent(button: .none)
        event.dy = dy
        event.phase = phase
        event.precise = precise
        let frame = try frame(of: "Dashboard", in: widget)
        let before = widget.events.count
        XCTAssertTrue(widget.surface.scroll(at: CGPoint(x: frame.midX, y: frame.midY), event: event))
        XCTAssertEqual(widget.events.count, before + 1)
        let click = try XCTUnwrap(widget.events.last)
        XCTAssertEqual(widget.invoke(click.action, view: OMNI_VIEW_POPOUT, event: click.event), [])
        widget.layoutPopout()
    }

    private func selected(in widget: ShellRenderedWidget) throws -> String {
        let indicator = try CGRect(widget.surface.presentedFrame(
            of: XCTUnwrap(widget.surface.layout.handle(forKey: "indicator"))
        ))
        return try XCTUnwrap(Self.tabs.first {
            try abs(frame(of: $0, in: widget).midX - indicator.midX) < indicator.width / 2
        })
    }

    private func frame(of tab: String, in widget: ShellRenderedWidget) throws -> CGRect {
        let layout = widget.surface.layout
        let label = try XCTUnwrap(layout.core.elements { widget.text.string($0.text) == tab }.first, tab)
        return CGRect(layout.core.absoluteFrame(of: label))
    }

    private func withDashboard(_ body: (ShellRenderedWidget) throws -> Void) throws {
        let shell = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: shell) }
        XCTAssertEqual(try ShellStyleFixture.prepare(into: shell), [])
        XCTAssertTrue(try ShellProfiles.select("celestial", in: shell))
        let config = ShellConfig.resolve(shellDirectory: shell)
        let source = try ShellWidgetSourceLoader.build(.init(
            name: "dashboard", shellDirectory: shell, sourceURL: XCTUnwrap(config.widget("dashboard")),
            directories: config.directories, profile: config.profile
        ))
        let widget = try ShellRenderedWidget(
            name: "dashboard", source: source.main, directories: config.directories,
            modules: source.modules, chunk: source.chunk
        )
        widget.set("clock") { $0.string("9:41 AM") }
        widget.layoutPopout()
        try body(widget)
    }
}
