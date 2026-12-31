// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class WindowSwitcherVisibilityTests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let window = CGRect(x: 100, y: 100, width: 400, height: 400)

    private func part(_ x: CGFloat, _ width: CGFloat) -> CGRect {
        CGRect(x: window.minX + window.width * x, y: window.minY, width: window.width * width, height: window.height)
    }

    private func isEnough(_ window: CGRect, behind others: [CGRect] = []) -> Bool {
        var visibility = WindowSwitcherVisibility(of: window, on: display)
        for other in others { visibility.cover(with: other) }
        return visibility.isEnough
    }

    func testHalfOfTheWindowIsEnough() {
        XCTAssertTrue(isEnough(window))
        XCTAssertTrue(isEnough(window, behind: [part(0, 0.5)]))
        XCTAssertFalse(isEnough(window, behind: [part(0, 0.51)]))
        XCTAssertFalse(isEnough(window, behind: [window]))
        XCTAssertTrue(isEnough(window.offsetBy(dx: display.maxX - window.midX, dy: 0)))
        XCTAssertFalse(isEnough(window.offsetBy(dx: display.maxX - window.minX - 1, dy: 0)))
        XCTAssertFalse(isEnough(window.offsetBy(dx: display.width, dy: 0)))
    }

    func testWhatIsOutsideTheDisplayAndWhatIsCoveredAddUp() {
        let shifted = window.offsetBy(dx: display.maxX - window.minX - window.width * 0.6, dy: 0)
        XCTAssertTrue(isEnough(shifted))
        let cover = CGRect(x: shifted.minX, y: shifted.minY, width: shifted.width * 0.45, height: shifted.height)
        XCTAssertFalse(isEnough(shifted, behind: [cover]))
        XCTAssertTrue(isEnough(window, behind: [part(0, 0.45)]))
    }

    func testTwoWindowsOverTheSamePartCountOnce() {
        XCTAssertTrue(isEnough(window, behind: [part(0, 0.3), part(0, 0.3)]))
        XCTAssertTrue(isEnough(window, behind: [part(0, 0.3), part(0.1, 0.3)]))
        XCTAssertFalse(isEnough(window, behind: [part(0, 0.3), part(0.7, 0.3)]))
    }

    func testAHoleInTheMiddleLeavesTheRest() {
        let middle = window.insetBy(dx: window.width * 0.25, dy: window.height * 0.25)
        XCTAssertTrue(isEnough(window, behind: [middle]))
        XCTAssertFalse(isEnough(window, behind: [middle, part(0, 0.25), part(0.75, 0.25)]))
    }

    func testAWindowLargerThanTheDisplayCountsByTheDisplay() {
        let wide = display.insetBy(dx: -display.width, dy: 0)
        XCTAssertTrue(isEnough(wide))
        XCTAssertFalse(isEnough(wide, behind: [CGRect(x: 0, y: 0, width: display.width * 0.6, height: display.height)]))
    }
}
