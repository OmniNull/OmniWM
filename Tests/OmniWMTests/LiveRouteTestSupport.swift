// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    final class LiveRouteWatch: NSObject {
        private let isReached: @MainActor () -> Bool
        private let reached: XCTestExpectation

        private init(_ reached: XCTestExpectation, isReached: @escaping @MainActor () -> Bool) {
            self.reached = reached
            self.isReached = isReached
        }

        static func clicks(at point: CGPoint, reach window: NSWindow, _ reaches: Bool = true) async throws {
            let screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(point) })
            let reached = XCTestExpectation(description: "Clicks reach the window: \(reaches)")
            let watch = LiveRouteWatch(reached) {
                (NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber) == reaches
            }
            let link = screen.displayLink(target: watch, selector: #selector(frameShown(_:)))
            link.add(to: .main, forMode: .common)
            defer { link.invalidate() }
            let result = await XCTWaiter().fulfillment(of: [reached], timeout: failureBound)
            XCTAssertEqual(result, .completed, "Clicks never changed to reach the window: \(reaches)")
        }

        @objc private func frameShown(_ link: CADisplayLink) {
            guard isReached() else { return }
            link.invalidate()
            reached.fulfill()
        }
    }

#endif
