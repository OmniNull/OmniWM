// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class StatusBarScrollTests: XCTestCase {
    func testOnlyVerticalWheelEventsOverOurButtonNavigateInPhysicalWheelDirection() throws {
        let item = NSStatusBar.system.statusItem(withLength: 24)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        let event = StatusWheelEvent()
        event.source = try XCTUnwrap(button.window)
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        event.point = center

        func offset() -> Int? {
            StatusBarController.scrollOffset(for: event, over: button)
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
}

private final class StatusWheelEvent: NSEvent {
    var source: NSWindow?
    var point = CGPoint.zero
    var x: CGFloat = 0
    var y: CGFloat = 1
    var inverted = false
    var flags: ModifierFlags = []
    var gesture: Phase = []
    var momentum: Phase = []

    override var window: NSWindow? {
        source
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
