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
            guard AXIsProcessTrusted() else {
                throw MissingTestPrerequisite("Hit-testing the menu bar clock needs Accessibility")
            }
            let (notificationPID, menuPID) = try XCTUnwrap(ShellNotificationsController.nativeProcesses())
            let session = ShellNotificationAccessibility.Session(notificationPID: notificationPID, menuPID: menuPID)
            let clockFrame = try XCTUnwrap(AXAttributeValue.rectValue(try session.copy(session.clock(), "AXFrame")))
            let clockPoint = clockFrame.center
            NSApplication.shared.setActivationPolicy(.accessory)
            func clockReachable(_ expected: Bool) async -> Bool {
                await Self.waitForClock(
                    reachable: expected, at: clockPoint, notificationPID: notificationPID, menuPID: menuPID
                )
            }
            guard await clockReachable(true) else {
                throw MissingTestPrerequisite("Start with the macOS menu bar clock visible and uncovered")
            }

            let (panel, content) = makePaintedIsland(covering: clockFrame)
            defer { panel.close() }
            let frame = panel.frame
            guard await !clockReachable(false) else {
                throw MissingTestPrerequisite("The painted test island needs to cover the menu bar clock")
            }

            let covering = ShellFocusPanel.beginMousePassThrough(at: clockPoint)
            XCTAssertTrue(covering.contains { $0 === panel })
            let duringPassThrough = await clockReachable(true)
            covering.forEach { $0.endMousePassThrough() }
            XCTAssertTrue(duringPassThrough, "AX hit testing must skip the island while it is alpha 0")
            XCTAssertEqual(panel.alphaValue, 1, accuracy: 0.001)
            let paintedAfterRestore = await clockReachable(false)
            XCTAssertFalse(paintedAfterRestore, "Painted island pixels must cover the clock again after restore")

            content.painted = CGRect(x: 0, y: 0, width: 20, height: content.bounds.height)
            panel.paintedRegions = { [CGRect(x: frame.minX, y: frame.minY, width: 20, height: frame.height)] }
            panel.display()
            let transparentBefore = await clockReachable(true)
            XCTAssertTrue(transparentBefore, "Transparent island pixels must let the clock through")

            let skipped = ShellFocusPanel.beginMousePassThrough(at: clockPoint)
            XCTAssertFalse(skipped.contains { $0 === panel }, "A transparent island point must not blink the island")
            XCTAssertEqual(panel.alphaValue, 1, accuracy: 0.001)
            skipped.forEach { $0.endMousePassThrough() }

            panel.beginMousePassThrough()
            try await Task.sleep(for: .milliseconds(100))
            panel.endMousePassThrough()
            let transparentAfter = await clockReachable(true)
            XCTAssertTrue(transparentAfter, "Transparent island pixels must stay click-through after restore")
        }

        private func makePaintedIsland(covering quartzRect: CGRect) -> (ShellIslandPanel, PaintedView) {
            let content = PaintedView()
            let panel = ShellIslandPanel(content: content)
            let frame = ScreenCoordinateSpace.toAppKit(rect: quartzRect.insetBy(dx: -40, dy: 0))
            panel.level = .popUpMenu
            panel.setEnvelope(frame)
            content.painted = content.bounds
            panel.paintedRegions = { [frame] }
            panel.orderFrontRegardless()
            panel.display()
            return (panel, content)
        }

        private nonisolated static func waitForClock(
            reachable expected: Bool,
            at point: CGPoint,
            notificationPID: pid_t,
            menuPID: pid_t
        ) async -> Bool {
            await Task.detached {
                let session = ShellNotificationAccessibility.Session(notificationPID: notificationPID, menuPID: menuPID)
                let clock = try? session.clock(checkCancellation: false)
                let systemWide = AXUIElementCreateSystemWide()
                let deadline = ProcessInfo.processInfo.systemUptime + 1
                var reachable = false
                repeat {
                    var element: AXUIElement?
                    reachable = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element)
                        == .success && element.map { hit in clock.map { CFEqual(hit, $0) } ?? false } == true
                    if reachable == expected { break }
                    try? await Task.sleep(for: .milliseconds(20))
                } while ProcessInfo.processInfo.systemUptime < deadline
                return reachable
            }.value
        }
    }

#endif
