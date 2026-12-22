// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class ShellNotificationClockTests: XCTestCase {
    func testClockHitRunsOnMainFromTheNotificationQueue() async throws {
        func probe(on _: isolated ShellNotificationAccessibility) throws {
            XCTAssertFalse(Thread.isMainThread)
            let point = CGPoint(x: 80, y: 12)
            let hit = ShellNotificationAccessibility.Session.clockHit(at: point) { location in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(location, point)
                return AXUIElementCreateApplication(getpid())
            }
            var pid: pid_t = 0
            XCTAssertEqual(AXUIElementGetPid(try XCTUnwrap(hit), &pid), .success)
            XCTAssertEqual(pid, getpid())
            XCTAssertFalse(Thread.isMainThread)
        }
        try await probe(on: ShellNotificationAccessibility())
    }

    func testMissingClockHitOnMainReturnsNil() {
        XCTAssertNil(ShellNotificationAccessibility.Session.clockHit(at: .zero) { _ in nil })
    }
}
