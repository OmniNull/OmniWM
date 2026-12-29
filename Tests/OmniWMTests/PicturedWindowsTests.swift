// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import Synchronization
import XCTest

@_silgen_name("CGEventGetWindowLocation")
private func CGEventGetWindowLocation(_ event: CGEvent) -> CGPoint

final class PicturedWindowsTests: XCTestCase {
    private static let panel = PicturedWindows.Panel(id: 9, area: CGRect(x: 0, y: 0, width: 900, height: 400))
    private static let left = place(1, x: 20)
    private static let right = place(2, x: left.frame.maxX + 20)
    private static let point = CGPoint(x: 30, y: 40)
    private static let leftButton: Int64 = 0
    private static let rightButton: Int64 = 1

    private static func place(_ windowId: UInt32, x: CGFloat, height: CGFloat = 0) -> PicturedWindows.Place {
        .init(
            windowId: windowId, frame: CGRect(x: x, y: 20, width: 400, height: 300), height: height, panel: panel.id
        )
    }

    private static func location(in place: PicturedWindows.Place) -> CGPoint {
        CGPoint(x: place.frame.minX + point.x, y: place.frame.minY + point.y)
    }

    private func show(_ places: [PicturedWindows.Place], in windows: PicturedWindows) {
        var shown = PicturedWindows.Shown(panels: [Self.panel], places: places)
        windows.exchange(&shown)
    }

    private func windows(_ places: [PicturedWindows.Place] = [left, right]) -> PicturedWindows {
        let windows = PicturedWindows { panel, _ in panel == Self.panel.id }
        show(places, in: windows)
        return windows
    }

    func testAPressNamesTheWindowInThePicture() {
        let presses: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        for press in presses {
            for place in [Self.left, Self.right] {
                XCTAssertEqual(
                    windows().route(press, button: Self.leftButton, at: Self.location(in: place)),
                    .window(place.windowId, at: Self.point)
                )
            }
        }
    }

    func testTheUpperOfTwoPicturesGetsThePress() {
        let upper = Self.place(3, x: Self.left.frame.midX, height: 1)
        let level = Self.place(4, x: Self.left.frame.midX)
        for (places, shown) in [
            ([Self.left, Self.right, upper], upper), ([upper, Self.left, Self.right], upper),
            ([Self.left, level], level), ([level, Self.left], Self.left)
        ] {
            let location = Self.location(in: upper)
            XCTAssertEqual(
                windows(places).route(.leftMouseDown, button: Self.leftButton, at: location).windowId,
                Int(shown.windowId)
            )
        }
    }

    func testAClickBetweenPicturesReachesNoHiddenWindow() {
        let windows = windows()
        let gap = CGPoint(x: (Self.left.frame.maxX + Self.right.frame.minX) / 2, y: Self.left.frame.midY)
        for type in [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            XCTAssertEqual(windows.route(type, button: Self.leftButton, at: gap), .nowhere)
        }
        XCTAssertEqual(windows.route(.leftMouseUp, button: Self.leftButton, at: gap), .unchanged)
    }

    func testAPictureReachingPastThePanelTakesNoClicksThere() {
        let outside = Self.place(3, x: Self.panel.area.maxX - Self.point.x)
        XCTAssertEqual(
            windows([outside]).route(.leftMouseDown, button: Self.leftButton, at: Self.location(in: outside)),
            .unchanged
        )
    }

    func testAnythingAboveThePicturesKeepsItsClicks() {
        let asked = Mutex<[CGPoint]>([])
        let windows = PicturedWindows { _, location in
            asked.withLock { $0.append(location) }
            return false
        }
        show([Self.left], in: windows)
        let location = Self.location(in: Self.left)
        for type in [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            XCTAssertEqual(windows.route(type, button: Self.leftButton, at: location), .unchanged)
        }
        XCTAssertEqual(asked.withLock { $0 }, [location])
    }

    func testAReleaseWithoutTravelStaysWhereThePressWas() {
        let windows = windows()
        let location = Self.location(in: Self.left)
        let pressed = windows.route(.leftMouseDown, button: Self.leftButton, at: location)
        show([Self.place(2, x: 0)], in: windows)
        XCTAssertEqual(windows.route(.leftMouseUp, button: Self.leftButton, at: location), pressed)
        XCTAssertEqual(windows.route(.leftMouseUp, button: Self.leftButton, at: location), .unchanged)
    }

    func testADragFollowsThePictureAndThenTheRealWindow() {
        let windows = windows()
        let start = Self.location(in: Self.right)
        _ = windows.route(.leftMouseDown, button: Self.leftButton, at: start)
        let travel = PicturedWindows.clickTravel * 2
        XCTAssertEqual(
            windows.route(.leftMouseDragged, button: Self.leftButton, at: CGPoint(x: start.x + travel, y: start.y)),
            .window(Self.right.windowId, at: CGPoint(x: Self.point.x + travel, y: Self.point.y))
        )
        let moved = Self.place(Self.right.windowId, x: 0)
        show([moved], in: windows)
        XCTAssertEqual(
            windows.route(.leftMouseDragged, button: Self.leftButton, at: start),
            .window(moved.windowId, at: CGPoint(x: start.x, y: Self.point.y))
        )
        var nothing = PicturedWindows.Shown()
        windows.exchange(&nothing)
        XCTAssertEqual(windows.route(.leftMouseDragged, button: Self.leftButton, at: start), .unchanged)
        XCTAssertEqual(windows.route(.leftMouseUp, button: Self.leftButton, at: start), .unchanged)
    }

    func testEachButtonKeepsItsOwnPress() {
        let windows = windows()
        let (first, second) = (Self.location(in: Self.left), Self.location(in: Self.right))
        _ = windows.route(.leftMouseDown, button: Self.leftButton, at: first)
        _ = windows.route(.rightMouseDown, button: Self.rightButton, at: second)
        XCTAssertEqual(
            windows.route(.leftMouseUp, button: Self.leftButton, at: first), .window(Self.left.windowId, at: Self.point)
        )
        XCTAssertEqual(
            windows.route(.rightMouseUp, button: Self.rightButton, at: second),
            .window(Self.right.windowId, at: Self.point)
        )
    }

    func testAPressElsewhereLeavesTheRestOfItAlone() {
        let windows = windows()
        let inside = Self.location(in: Self.left)
        let below = CGPoint(x: inside.x, y: Self.panel.area.maxY)
        XCTAssertEqual(windows.route(.leftMouseDown, button: Self.leftButton, at: below), .unchanged)
        XCTAssertEqual(windows.route(.leftMouseDragged, button: Self.leftButton, at: inside), .unchanged)
        XCTAssertEqual(windows.route(.leftMouseUp, button: Self.leftButton, at: inside), .unchanged)
    }

    func testTheEventCarriesTheWindowAndThePointInIt() throws {
        let field = try XCTUnwrap(CGEventField(rawValue: 51))
        func event(_ type: CGEventType, at location: CGPoint) throws -> CGEvent {
            try XCTUnwrap(CGEvent(
                mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .left
            ))
        }
        let location = Self.location(in: Self.right)
        let press = try event(.leftMouseDown, at: location)
        let route = windows().route(.leftMouseDown, of: press)
        XCTAssertEqual(route.windowId, Int(Self.right.windowId))
        route.address(press)
        XCTAssertEqual(press.getIntegerValueField(field), Int64(Self.right.windowId))
        XCTAssertEqual(CGEventGetWindowLocation(press), Self.point)
        XCTAssertEqual(press.location, location)

        let untouched = try event(.mouseMoved, at: location)
        let none = windows().route(.mouseMoved, of: untouched)
        XCTAssertEqual(none, .unchanged)
        none.address(untouched)
        XCTAssertEqual(untouched.getIntegerValueField(field), 0)
    }
}
