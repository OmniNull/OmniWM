// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class TabRailDragPassThroughTests: XCTestCase {
    private final class EventRecorder: NSResponder {
        var dragged = 0
        var released = 0

        override func mouseDragged(with _: NSEvent) {
            dragged += 1
        }

        override func mouseUp(with _: NSEvent) {
            released += 1
        }
    }

    private func mouseEvent(_ type: NSEvent.EventType) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: NSPoint(x: 10, y: 10),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
    }

    func testATabRailPassesDragsAndReleasesOnWhenItTakesNoDrags() throws {
        for acceptsDrags in [false, true] {
            let views: [any TabRailContentView] = [
                TabRailView(frame: NSRect(x: 0, y: 0, width: 40, height: 200), motionPolicy: MotionPolicy()),
                TabBarView(frame: NSRect(x: 0, y: 0, width: 200, height: TabBarMetrics.height))
            ]
            for view in views {
                let recorder = EventRecorder()
                view.nextResponder = recorder
                view.acceptsDrags = { acceptsDrags }

                view.mouseDragged(with: try mouseEvent(.leftMouseDragged))
                view.mouseUp(with: try mouseEvent(.leftMouseUp))

                XCTAssertEqual(recorder.dragged, acceptsDrags ? 0 : 1, "\(type(of: view)) \(acceptsDrags)")
                XCTAssertEqual(recorder.released, acceptsDrags ? 0 : 1, "\(type(of: view)) \(acceptsDrags)")
            }
        }
    }
}
