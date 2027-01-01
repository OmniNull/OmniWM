// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import XCTest

@MainActor
final class ShellScrollOwnerTests: XCTestCase {
    private static let row: CGFloat = 30

    func testAListKeepsTheSwipeWhenAControlSlidesUnderThePointer() throws {
        let widget = try list("""
        ui.box{ w = 40, h = row },
        ui.box{ key = "control", w = 40, h = row, onScroll = function() end },
        ui.box{ w = 40, h = row * 5 }
        """)
        swipe(widget, .began, by: Self.row)
        swipe(widget, .changed, by: Self.row)
        swipe(widget, .ended, by: 0)
        XCTAssertEqual(try offset(widget), Self.row * 2)
        swipe(widget, momentum: .began, by: Self.row)
        swipe(widget, momentum: .changed, by: Self.row)
        swipe(widget, momentum: .ended, by: 0)
        XCTAssertEqual(try offset(widget), Self.row * 4)
        XCTAssertTrue(widget.events.isEmpty)

        swipe(widget, .began, by: -Self.row * 3)
        swipe(widget, .ended, by: 0)
        XCTAssertEqual(try offset(widget), Self.row)
        XCTAssertTrue(widget.events.isEmpty)
        swipe(widget, .began, by: Self.row)
        XCTAssertEqual(widget.events.map(\.source), [try handle("control", in: widget)])
        XCTAssertEqual(try offset(widget), Self.row)
    }

    func testAControlKeepsTheSwipeWhenItLeavesThePointer() throws {
        for momentum in ["consume", "deliver"] {
            let widget = try list("""
            ui.box{ key = "control", w = 40, h = if ctx.data.moved then 1 else row,
                scrollMomentum = "\(momentum)", onScroll = function() end },
            ui.box{ w = 40, h = row * 5 }
            """)
            swipe(widget, .began, by: Self.row)
            move(widget)
            swipe(widget, .changed, by: Self.row)
            swipe(widget, .ended, by: 0)
            XCTAssertEqual(widget.events.map(\.event.phase), [.began, .changed, .ended])
            swipe(widget, momentum: .began, by: Self.row)
            swipe(widget, momentum: .ended, by: 0)
            XCTAssertEqual(
                widget.events.dropFirst(3).map(\.event.momentum), momentum == "deliver" ? [.began, .ended] : []
            )
            let control = try handle("control", in: widget)
            XCTAssertTrue(widget.events.allSatisfy { $0.source == control })
            XCTAssertEqual(try offset(widget), 0)
        }
    }

    func testAFinishedSwipeLetsGoOfItsControl() throws {
        let widget = try list("""
        ui.box{ key = "control", w = 40, h = if ctx.data.moved then 1 else row, onScroll = function() end },
        ui.box{ w = 40, h = row * 5 }
        """)
        swipe(widget, .began, by: Self.row)
        swipe(widget, .ended, by: 0)
        swipe(widget, momentum: .began, by: Self.row)
        swipe(widget, momentum: .ended, by: 0)
        XCTAssertEqual(widget.events.map(\.event.phase), [.began, .ended])
        move(widget)
        swipe(widget, .changed, by: Self.row)
        XCTAssertEqual(widget.events.count, 2)
        XCTAssertEqual(try offset(widget), Self.row)
    }

    func testTheRestOfASwipeIsUsedUpWhenItsControlGoesAway() throws {
        let widget = try list("""
        not ctx.data.moved and ui.box{ key = "first", w = 40, h = row, onScroll = function() end } or nil,
        ui.box{ key = "second", w = 40, h = row, scrollMomentum = "deliver", onScroll = function() end },
        ui.box{ w = 40, h = row * 5 }
        """)
        let first = try handle("first", in: widget)
        swipe(widget, .began, by: Self.row)
        move(widget)
        swipe(widget, .changed, by: Self.row)
        swipe(widget, .ended, by: 0)
        swipe(widget, momentum: .began, by: Self.row)
        swipe(widget, momentum: .ended, by: 0)
        XCTAssertEqual(widget.events.map(\.source), [first])
        XCTAssertEqual(try offset(widget), 0)

        swipe(widget, .began, by: Self.row)
        XCTAssertEqual(widget.events.map(\.source), [first, try handle("second", in: widget)])
    }

    func testACancelledSwipeLetsGoOfItsControl() throws {
        let widget = try list("""
        not ctx.data.moved and ui.box{ key = "first", w = 40, h = row, onScroll = function() end } or nil,
        ui.box{ key = "second", w = 40, h = row, onScroll = function() end },
        ui.box{ w = 40, h = row * 5 }
        """)
        let first = try handle("first", in: widget)
        swipe(widget, .began, by: Self.row)
        swipe(widget, .cancelled, by: 0)
        move(widget)
        swipe(widget, .changed, by: Self.row)
        XCTAssertEqual(widget.events.map(\.source), [first, first, try handle("second", in: widget)])
    }

    func testAWheelStepGoesToWhatIsUnderThePointerDuringASwipe() throws {
        let widget = try list("""
        ui.box{ w = 40, h = row },
        ui.box{ key = "control", w = 40, h = row, onScroll = function() end },
        ui.box{ w = 40, h = row * 5 }
        """)
        swipe(widget, .began, by: Self.row)
        swipe(widget, by: Self.row)
        XCTAssertEqual(widget.events.map(\.source), [try handle("control", in: widget)])
        XCTAssertEqual(try offset(widget), Self.row)
        swipe(widget, .changed, by: Self.row)
        XCTAssertEqual(widget.events.count, 1)
        XCTAssertEqual(try offset(widget), Self.row * 2)
    }

    func testAListKeepsTheSwipeAndItsMomentumOverRowsWithGestures() throws {
        for axis in ["x", "y"] {
            let gesture = "gesture = { axis = '\(axis)', source = 'scroll' }, onGesture = function() end"
            let widget = try list("""
            ui.box{ w = 40, h = row, \(axis == "x" ? gesture : "") },
            ui.box{ w = 40, h = row * 5, \(gesture) }
            """)
            swipe(widget, .began, by: Self.row)
            swipe(widget, .changed, by: Self.row)
            swipe(widget, .ended, by: 0)
            XCTAssertEqual(try offset(widget), Self.row * 2, axis)
            swipe(widget, momentum: .began, by: Self.row)
            swipe(widget, momentum: .ended, by: 0)
            XCTAssertEqual(try offset(widget), Self.row * 3, axis)
            XCTAssertTrue(widget.events.isEmpty, axis)
        }
    }

    func testTheNextRowDoesNotTakeOverAGestureWhoseRowWentAway() throws {
        let widget = try gestureRows()
        let first = try handle("first", in: widget)
        swipe(widget, .began, by: Self.row)
        move(widget)
        swipe(widget, .changed, by: Self.row)
        swipe(widget, .ended, by: 0)
        XCTAssertEqual(widget.events.map(\.event.phase), [.began, .cancelled])
        XCTAssertTrue(widget.events.allSatisfy { $0.source == first })
        swipe(widget, momentum: .began, by: Self.row)
        XCTAssertEqual(try offset(widget), 0)
        XCTAssertEqual(widget.events.count, 2)
    }

    func testASwipeIsUsedUpWhenItsGestureRowGoesAwayBeforeItMoves() throws {
        let widget = try gestureRows()
        swipe(widget, .began, by: 0)
        move(widget)
        swipe(widget, .changed, by: Self.row)
        swipe(widget, .changed, by: Self.row)
        swipe(widget, .ended, by: 0)
        swipe(widget, momentum: .began, by: Self.row)
        XCTAssertTrue(widget.events.isEmpty)
        XCTAssertEqual(try offset(widget), 0)
    }

    func testAClaimedGestureKeepsTheMomentumFromTheListItIsOn() throws {
        let widget = try ShellRenderedWidget(name: "pages", source: """
        function render(ctx)
            return ui.column{ key = "list", w = 40, h = \(Self.row), gap = 0, scroll = true,
                gesture = { axis = "y", source = "scroll" }, onGesture = function() end,
                ui.box{ w = 40, h = \(Self.row * 5) } }
        end
        """)
        widget.render(ShellBarData())
        widget.surface.view.frame.size = widget.surface.size
        swipe(widget, .began, by: Self.row)
        swipe(widget, .ended, by: 0)
        swipe(widget, momentum: .began, by: Self.row)
        XCTAssertEqual(widget.events.map(\.event.phase), [.began, .ended])
        XCTAssertEqual(try offset(widget), 0)
    }

    private func gestureRows() throws -> ShellRenderedWidget {
        let gesture = "gesture = { axis = 'y', source = 'scroll' }, onGesture = function() end"
        return try list("""
        not ctx.data.moved and ui.box{ key = "first", w = 40, h = row, \(gesture) } or nil,
        ui.box{ key = "second", w = 40, h = row, \(gesture) },
        ui.box{ w = 40, h = row * 5 }
        """)
    }

    private func list(_ rows: String) throws -> ShellRenderedWidget {
        let widget = try ShellRenderedWidget(name: "list", source: """
        local row = \(Self.row)
        function render(ctx)
            local rows = table.pack(\(rows))
            local list = { key = "list", w = 40, h = row, gap = 0, scroll = true }
            for index = 1, rows.n do
                if rows[index] then list[#list + 1] = rows[index] end
            end
            return ui.column(list)
        end
        """)
        widget.render(ShellBarData())
        widget.surface.view.frame.size = widget.surface.size
        return widget
    }

    private func move(_ widget: ShellRenderedWidget) {
        widget.set("moved") { $0.bool(true) }
        widget.surface.sequence += 1
        widget.render(ShellBarData())
    }

    private func swipe(
        _ widget: ShellRenderedWidget, _ phase: NSEvent.Phase = [], momentum: NSEvent.Phase = [], by points: CGFloat
    ) {
        let view = widget.surface.view
        let event = StatusWheelEvent()
        event.point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        event.precise = true
        event.y = -points
        event.gesture = phase
        event.momentum = momentum
        view.scrollWheel(with: event)
    }

    private func handle(_ key: String, in widget: ShellRenderedWidget) throws -> ElementHandle {
        try XCTUnwrap(widget.surface.layout.handle(forKey: key), key)
    }

    private func offset(_ widget: ShellRenderedWidget) throws -> CGFloat {
        CGFloat(widget.surface.layout.core.scrollOffset(of: try handle("list", in: widget)))
    }
}
