// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    final class MousePassThroughLiveTests: XCTestCase {
        func testOnlyTheClickedSpotOfABarLetsClicksThrough() async throws {
            NSApplication.shared.setActivationPolicy(.accessory)
            let screen = try XCTUnwrap(NSScreen.main)
            let bar = WorkspaceBarPanel.defaultPanel()
            defer { bar.close() }
            bar.level = .screenSaver
            bar.setFrame(CGRect(origin: screen.frame.origin, size: CGSize(width: 96, height: 24)), display: true)
            bar.orderFrontRegardless()
            let clicked = CGPoint(x: bar.frame.minX + bar.frame.width / 4, y: bar.frame.minY + bar.frame.height / 4)
            let widget = bar.frame.center
            let mirrored = CGPoint(x: clicked.x, y: bar.frame.maxY - (clicked.y - bar.frame.minY))
            try await LiveRouteWatch.clicks(at: clicked, reach: bar)

            let passThrough = MousePassThrough(at: ScreenCoordinateSpace.toWindowServer(point: clicked))
            try await LiveRouteWatch.clicks(at: clicked, reach: bar, false)
            for point in [widget, mirrored] {
                XCTAssertEqual(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0), bar.windowNumber)
            }

            var wider = bar.frame
            wider.size.width *= 2
            bar.setFrame(wider, display: true)
            try await LiveRouteWatch.clicks(at: CGPoint(x: wider.maxX - wider.width / 4, y: wider.midY), reach: bar)
            XCTAssertNotEqual(NSWindow.windowNumber(at: clicked, belowWindowWithWindowNumber: 0), bar.windowNumber)
            passThrough.end()
            try await LiveRouteWatch.clicks(at: clicked, reach: bar)
        }
    }

#endif
