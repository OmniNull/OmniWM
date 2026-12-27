// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
@testable import OmniWM
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    final class ShellIslandPassThroughLiveTests: XCTestCase {
        private final class PaintedView: NSView {
            var painted: CGRect = .zero {
                didSet { needsDisplay = true }
            }

            override func draw(_: NSRect) {
                NSColor.systemPink.setFill()
                painted.fill()
            }
        }

        func testIslandPassThroughReachesTheClockAndKeepsTransparentPixelsClickThrough() async throws {
            guard AccessibilityAccess.isGranted else {
                throw MissingTestPrerequisite("Hit-testing the menu bar clock needs Accessibility")
            }
            let (notificationPID, menuPID) = try XCTUnwrap(ShellNotificationsController.nativeProcesses())
            let session = ShellNotificationAccessibility.Session(notificationPID: notificationPID, menuPID: menuPID)
            let clockFrame = try XCTUnwrap(AXAttributeValue.rectValue(try session.copy(session.clock(), "AXFrame")))
            NSApplication.shared.setActivationPolicy(.accessory)
            func clockIsHit() async throws -> Bool {
                try await Self.clockIsHit(
                    at: clockFrame.center, notificationPID: notificationPID, menuPID: menuPID
                )
            }
            guard try await clockIsHit() else {
                throw MissingTestPrerequisite("Start with the macOS menu bar clock visible and uncovered")
            }

            let content = PaintedView()
            let panel = ShellIslandPanel(content: content)
            defer { panel.close() }
            let frame = ScreenCoordinateSpace.toAppKit(rect: clockFrame.insetBy(dx: -clockFrame.width, dy: 0))
            let clock = ScreenCoordinateSpace.toAppKit(rect: clockFrame).center
            panel.level = .popUpMenu
            panel.setEnvelope(frame)
            let opacity = panel.alphaValue
            content.painted = content.bounds
            panel.paintedRegions = { [frame] }
            panel.orderFrontRegardless()
            try await verifyPaintedIsland(panel, over: clockFrame, clockIsHit: clockIsHit)

            let region = frame.divided(atDistance: clockFrame.width, from: .minXEdge).slice
            content.painted = content.bounds.divided(atDistance: clockFrame.width, from: .minXEdge).slice
            panel.paintedRegions = { [region] }
            try await LiveRouteWatch.clicks(at: clock, reach: panel, false)
            let transparent = try await clockIsHit()
            XCTAssertTrue(transparent, "Transparent island pixels must let the clock through")
            let skipped = ShellFocusPanel.beginMousePassThrough(at: clockFrame.center)
            XCTAssertFalse(skipped.contains { $0 === panel }, "A transparent point must not blink the island")
            XCTAssertEqual(panel.alphaValue, opacity)
            skipped.forEach { $0.endMousePassThrough() }

            panel.beginMousePassThrough()
            XCTAssertEqual(panel.alphaValue, 0)
            try await LiveRouteWatch.clicks(at: region.center, reach: panel, false)
            panel.endMousePassThrough()
            try await LiveRouteWatch.clicks(at: region.center, reach: panel)
            let after = try await clockIsHit()
            XCTAssertTrue(after, "Transparent pixels must stay click-through after restore")
        }

        private func verifyPaintedIsland(
            _ panel: ShellIslandPanel, over clockFrame: CGRect, clockIsHit: () async throws -> Bool
        ) async throws {
            let opacity = panel.alphaValue
            let clock = ScreenCoordinateSpace.toAppKit(rect: clockFrame).center
            try await LiveRouteWatch.clicks(at: clock, reach: panel)
            let covered = try await clockIsHit()
            XCTAssertFalse(covered, "The painted island must cover the clock")

            var covering = ShellFocusPanel.beginMousePassThrough(at: clockFrame.center)
            defer { covering.forEach { $0.endMousePassThrough() } }
            XCTAssertTrue(covering.contains { $0 === panel })
            try await LiveRouteWatch.clicks(at: clock, reach: panel, false)
            let duringPassThrough = try await clockIsHit()
            XCTAssertTrue(duringPassThrough, "The clock must be found through the transparent island")
            covering.forEach { $0.endMousePassThrough() }
            covering.removeAll()
            XCTAssertEqual(panel.alphaValue, opacity)
            try await LiveRouteWatch.clicks(at: clock, reach: panel)
            let restored = try await clockIsHit()
            XCTAssertFalse(restored, "The painted island must cover the clock again after restore")
        }

        private nonisolated static func clockIsHit(
            at point: CGPoint, notificationPID: pid_t, menuPID: pid_t
        ) async throws -> Bool {
            try await Task.detached {
                let session = ShellNotificationAccessibility.Session(notificationPID: notificationPID, menuPID: menuPID)
                let clock = try session.clock(checkCancellation: false)
                return session.route(to: clock, at: point) == .clock
            }.value
        }
    }

#endif
