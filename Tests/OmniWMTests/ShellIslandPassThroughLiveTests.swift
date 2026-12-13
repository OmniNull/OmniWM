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
            func target() async throws -> Hit {
                try await Self.hit(at: clockPoint, notificationPID: notificationPID, menuPID: menuPID)
            }
            guard try await target() == .clock else {
                throw MissingTestPrerequisite("Start with the macOS menu bar clock visible and uncovered")
            }

            let content = PaintedView()
            let panel = ShellIslandPanel(content: content)
            defer { panel.close() }
            let frame = ScreenCoordinateSpace.toAppKit(rect: clockFrame.insetBy(dx: -clockFrame.width, dy: 0))
            panel.level = .popUpMenu
            panel.setEnvelope(frame)
            let opacity = panel.alphaValue
            await display(panel) {
                content.painted = content.bounds
                panel.paintedRegions = { [frame] }
                panel.orderFrontRegardless()
            }
            try await verifyPaintedIsland(panel, at: clockPoint, target: target)

            await display(panel) {
                content.painted = content.bounds.divided(atDistance: clockFrame.width, from: .minXEdge).slice
                let region = frame.divided(atDistance: clockFrame.width, from: .minXEdge).slice
                panel.paintedRegions = { [region] }
            }
            let transparent = try await target()
            XCTAssertEqual(transparent, .clock, "Transparent island pixels must let the clock through")
            let skipped = ShellFocusPanel.beginMousePassThrough(at: clockPoint)
            XCTAssertFalse(skipped.contains { $0 === panel }, "A transparent point must not blink the island")
            XCTAssertEqual(panel.alphaValue, opacity)
            skipped.forEach { $0.endMousePassThrough() }

            await display(panel) { panel.beginMousePassThrough() }
            XCTAssertEqual(panel.alphaValue, 0)
            await display(panel) { panel.endMousePassThrough() }
            let after = try await target()
            XCTAssertEqual(after, .clock, "Transparent pixels must stay click-through after restore")
        }

        private func verifyPaintedIsland(
            _ panel: ShellIslandPanel, at clockPoint: CGPoint, target: () async throws -> Hit
        ) async throws {
            let opacity = panel.alphaValue
            let island = Hit.window(try XCTUnwrap(CGWindowID(exactly: panel.windowNumber)))
            let covered = try await target()
            XCTAssertEqual(covered, island, "The painted island must cover the clock")

            var covering: [ShellFocusPanel] = []
            defer { covering.forEach { $0.endMousePassThrough() } }
            await display(panel) { covering = ShellFocusPanel.beginMousePassThrough(at: clockPoint) }
            XCTAssertTrue(covering.contains { $0 === panel })
            let duringPassThrough = try await target()
            XCTAssertEqual(duringPassThrough, .clock, "AX hit testing must skip the transparent island")
            await display(panel) {
                covering.forEach { $0.endMousePassThrough() }
                covering.removeAll()
            }
            XCTAssertEqual(panel.alphaValue, opacity)
            let restored = try await target()
            XCTAssertEqual(restored, island, "Painted island pixels must cover the clock again after restore")
        }

        private func display(_ panel: ShellIslandPanel, changing update: () -> Void) async {
            let committed = expectation(description: "Island display transaction completed")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { committed.fulfill() }
            update()
            panel.display()
            CATransaction.commit()
            CATransaction.flush()
            await fulfillment(of: [committed], timeout: failureBound)
        }

        private enum Hit: Equatable, Sendable {
            case clock
            case window(CGWindowID)
        }

        private nonisolated static func hit(
            at point: CGPoint,
            notificationPID: pid_t,
            menuPID: pid_t
        ) async throws -> Hit {
            try await Task.detached { () throws -> Hit in
                let session = ShellNotificationAccessibility.Session(notificationPID: notificationPID, menuPID: menuPID)
                let clock = try session.clock(checkCancellation: false)
                var element: AXUIElement?
                let result = AXUIElementCopyElementAtPosition(
                    AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element
                )
                XCTAssertEqual(result, .success)
                let hit = try XCTUnwrap(element)
                if CFEqual(hit, clock) { return .clock }
                return .window(try XCTUnwrap(getWindowId(from: hit)))
            }.value
        }
    }

#endif
