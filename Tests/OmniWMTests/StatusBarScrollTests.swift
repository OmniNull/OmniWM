// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class StatusBarScrollTests: XCTestCase {
    func testOnlyVerticalWheelEventsOverOurButtonNavigateInPhysicalWheelDirection() throws {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        let event = StatusWheelEvent()
        event.source = try XCTUnwrap(button.window)
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        event.point = center

        var wheel = StatusItemScroll()
        func offset() -> Int? {
            guard let target = StatusItemScroll.target(for: event, over: button) else { return nil }
            return wheel.offset(for: target.delta, precise: false, on: target.monitor)
        }

        XCTAssertEqual(offset(), -1)
        event.y = -3
        XCTAssertEqual(offset(), 1)
        event.inverted = true
        XCTAssertEqual(offset(), -1)

        event.x = 4
        XCTAssertNil(offset())
        event.x = 0
        event.flags = .control
        XCTAssertNil(offset())
        event.flags = []
        event.gesture = .changed
        XCTAssertNil(offset())
        event.gesture = []
        event.momentum = .changed
        XCTAssertNil(offset())
        event.momentum = []
        event.point.x += button.bounds.width
        XCTAssertNil(offset())
        event.point = center
        event.source = nil
        XCTAssertNil(offset())
    }

    func testGesturesAndModifiedEventsSkipTheWindowLookup() throws {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        let event = StatusWheelEvent()
        event.source = try XCTUnwrap(button.window)
        let baseline = event.windowReads

        event.gesture = .changed
        XCTAssertNil(StatusItemScroll.target(for: event, over: button))
        event.gesture = []
        event.momentum = .changed
        XCTAssertNil(StatusItemScroll.target(for: event, over: button))
        event.momentum = []
        event.flags = .control
        XCTAssertNil(StatusItemScroll.target(for: event, over: button))
        XCTAssertEqual(event.windowReads, baseline)
    }

    func testPreciseScrollAccumulatesOnlyOnTheSameDisplayAndInTheSameDirection() {
        let first = Monitor.ID(displayId: 1)
        let second = Monitor.ID(displayId: 2)
        let halfStep = niriWheelScrollTickAmount / 2
        var wheel = StatusItemScroll()
        XCTAssertNil(wheel.offset(for: halfStep, precise: true, on: first))
        XCTAssertNil(wheel.offset(for: halfStep, precise: true, on: second))
        XCTAssertEqual(wheel.offset(for: halfStep, precise: true, on: second), 1)
        XCTAssertNil(wheel.offset(for: halfStep, precise: true, on: second))
        XCTAssertNil(wheel.offset(for: -halfStep, precise: true, on: second))
        XCTAssertEqual(wheel.offset(for: -halfStep, precise: true, on: second), -1)
        XCTAssertNil(wheel.offset(for: halfStep, precise: true, on: first))
        XCTAssertEqual(wheel.offset(for: halfStep, precise: false, on: first), 1)
        XCTAssertNil(wheel.offset(for: halfStep, precise: true, on: first))
    }
}

final class StatusWheelEvent: NSEvent {
    var source: NSWindow?
    private(set) var windowReads = 0
    var point = CGPoint.zero
    var x: CGFloat = 0
    var y: CGFloat = 1
    var inverted = false
    var precise = false
    var flags: ModifierFlags = []
    var gesture: Phase = []
    var momentum: Phase = []

    override var type: EventType {
        .scrollWheel
    }

    override var hasPreciseScrollingDeltas: Bool {
        precise
    }

    override var window: NSWindow? {
        windowReads += 1
        return source
    }

    override var locationInWindow: CGPoint {
        point
    }

    override var scrollingDeltaX: CGFloat {
        x
    }

    override var scrollingDeltaY: CGFloat {
        y
    }

    override var isDirectionInvertedFromDevice: Bool {
        inverted
    }

    override var modifierFlags: ModifierFlags {
        flags
    }

    override var phase: Phase {
        gesture
    }

    override var momentumPhase: Phase {
        momentum
    }
}
