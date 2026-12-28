// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

final class ShellNotificationClockTests: XCTestCase {
    private let controlCenter: pid_t = 101
    private let menuBarAgent: pid_t = 102
    private let otherApp: pid_t = 103

    func testABarOfOursOverTheClockIsWaitedForWithoutAskingAnyone() {
        XCTAssertEqual(route([getpid()], asking: false), .undecided)
        XCTAssertEqual(route([getpid(), menuBarAgent, otherApp], asking: false), .undecided)
    }

    func testTheClockIsFoundWhicheverAppIsFrontmost() {
        XCTAssertEqual(route([controlCenter, menuBarAgent, otherApp], asking: true), .clock)
        XCTAssertEqual(route([controlCenter, menuBarAgent, getpid()], asking: true), .clock)
    }

    func testAnotherAppAtThatPointIsNotAsked() {
        XCTAssertEqual(route([otherApp], asking: false), .elsewhere)
        XCTAssertEqual(route([controlCenter, otherApp], asking: false), .elsewhere)
    }

    func testAnUnknownReceiverIsWaitedForWithoutAskingAnyone() {
        XCTAssertEqual(route([], asking: false), .undecided)
        XCTAssertEqual(route([nil, menuBarAgent, otherApp], asking: false), .undecided)
    }

    func testTheMenuBarWithoutTheClockAtThatPointIsUndecided() {
        XCTAssertEqual(route([controlCenter, menuBarAgent, otherApp], asking: true, showsClock: false), .undecided)
    }

    private func route(
        _ receivers: [pid_t?], asking: Bool, showsClock: Bool = true, line: UInt = #line
    ) -> ShellNotificationAccessibility.Session.ClockRoute {
        var asked = false
        let route = ShellNotificationAccessibility.Session.route(
            through: receivers, menuBarAgent: menuBarAgent
        ) {
            asked = true
            return showsClock
        }
        XCTAssertEqual(asked, asking, line: line)
        return route
    }
}
