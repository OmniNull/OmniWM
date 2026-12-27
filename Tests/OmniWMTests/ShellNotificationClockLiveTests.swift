// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    final class ShellNotificationClockLiveTests: XCTestCase {
        private final class BarView: NSView {
            private(set) var hitTests = 0

            override func hitTest(_ point: NSPoint) -> NSView? {
                hitTests += 1
                return super.hitTest(point)
            }
        }

        func testAWorkerNeverEntersTheViewsOfABarAtThatPoint() async throws {
            let application = NSApplication.shared
            application.setActivationPolicy(.accessory)
            if !application.isRunning { application.finishLaunching() }
            let screen = try XCTUnwrap(NSScreen.main)
            let content = BarView()
            let bar = WorkspaceBarPanel.defaultPanel()
            defer { bar.close() }
            bar.level = .screenSaver
            bar.contentView = content
            bar.setFrame(CGRect(origin: screen.frame.origin, size: CGSize(width: 24, height: 24)), display: true)
            bar.orderFrontRegardless()
            try await LiveRouteWatch.clicks(at: bar.frame.center, reach: bar)

            let point = ScreenCoordinateSpace.toWindowServer(rect: bar.frame).center
            let (notificationPID, menuPID) = try XCTUnwrap(ShellNotificationsController.nativeProcesses())
            let route = await Task.detached {
                XCTAssertFalse(Thread.isMainThread)
                let session = ShellNotificationAccessibility.Session(notificationPID: notificationPID, menuPID: menuPID)
                return session.route(to: session.menu, at: point)
            }.value
            XCTAssertEqual(route, .undecided)
            XCTAssertEqual(content.hitTests, 0)
        }
    }

#endif
