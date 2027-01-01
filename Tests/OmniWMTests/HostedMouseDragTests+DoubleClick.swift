// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

extension HostedMouseDragTests {
    func doubleClick(at point: CGPoint, in drag: Drag) async -> Bool {
        var taken = false
        for clickCount: Int64 in 1 ... 2 {
            drag.handler.pressedMouseButtonsProvider = { MouseEventHandler.MouseButton.left.pressedMask }
            taken = drag.handler.dispatchAuthoritativeTap(
                type: .leftMouseDown, location: point, modifiers: [], buttonNumber: 0, scrollPayload: nil,
                clickCount: clickCount
            )
            drag.handler.pressedMouseButtonsProvider = { 0 }
            _ = drag.handler.dispatchAuthoritativeTap(
                type: .leftMouseUp, location: point, modifiers: [], buttonNumber: 0, scrollPayload: nil,
                clickCount: clickCount
            )
        }
        await drag.settle()
        return taken
    }

    func testATitleBarDoubleClickTakesAnOwnWindowToFullWidthAndBack() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout, windows: 2)
            let clicked = try drag.instance(drag.order()[0])
            drag.mouseReaches(clicked.token.windowId)
            try drag.hosted.select(clicked)
            await drag.settle()
            let before = try drag.frames()
            let widthOfBoth = before.values.reduce(0) { $0 + $1.width }

            let first = await doubleClick(at: drag.grip(clicked).grab, in: drag)
            XCTAssertTrue(first, "\(layout): the double click went to the window")
            XCTAssertGreaterThan(clicked.window.frame.width, widthOfBoth, "\(layout)")

            let second = await doubleClick(at: drag.grip(clicked).grab, in: drag)
            XCTAssertTrue(second, "\(layout)")
            XCTAssertEqual(try drag.frames(), before, "\(layout)")
            try drag.assertWindowsStandInTheirPlaces("\(layout)")
        }
    }

    func testADoubleClickThatMissesTheFreeTitleBarBelongsToTheWindow() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout, windows: 2)
            let clicked = try drag.instance(drag.order()[0])
            let window = clicked.window
            drag.mouseReaches(clicked.token.windowId)
            let before = try drag.frames()
            let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
            let bar = window.convertToScreen(window.contentLayoutRect).maxY
            let belowTheBar = CGPoint(x: window.frame.midX, y: bar - 1)
            XCTAssertGreaterThan(belowTheBar.y, window.frame.maxY - NiriLayoutEngine.doubleClickTitleBarDepth)

            for point in [window.convertToScreen(close.convert(close.bounds, to: nil)).center, belowTheBar] {
                let taken = await doubleClick(at: point, in: drag)
                XCTAssertFalse(taken, "\(layout) \(point)")
            }
            let covering = try XCTUnwrap(drag.instances.first { $0.token != clicked.token }).token.windowId
            drag.mouseReaches(covering)
            let covered = await doubleClick(at: drag.grip(clicked).grab, in: drag)
            XCTAssertFalse(covered, "\(layout): another window covers the title bar")
            XCTAssertEqual(try drag.frames(), before, "\(layout)")
        }
    }
}
