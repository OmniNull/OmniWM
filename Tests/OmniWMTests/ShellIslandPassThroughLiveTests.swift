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

            let passThrough = MousePassThrough(at: ScreenCoordinateSpace.toWindowServer(point: region.center))
            try await LiveRouteWatch.clicks(at: region.center, reach: panel, false)
            let during = try await clockIsHit()
            XCTAssertTrue(during, "Transparent pixels must stay click-through while a painted spot is open")
            passThrough.end()
            try await LiveRouteWatch.clicks(at: region.center, reach: panel)
            let after = try await clockIsHit()
            XCTAssertTrue(after, "Transparent pixels must stay click-through after restore")
            XCTAssertEqual(panel.alphaValue, opacity)
        }

        func testAnOpenSpotFollowsWhatTheIslandPaints() async throws {
            NSApplication.shared.setActivationPolicy(.accessory)
            let widget = try ShellRenderedWidget(name: "island", source: """
            function render(ctx)
                return ui.box{ w = ctx.data.vars.width, h = 30, fill = "accent" }
            end
            """)
            let monitor = try XCTUnwrap(Monitor.current().first { $0.displayId == CGMainDisplayID() })
            let size = CGSize(width: 400, height: 60)
            let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator(scene: SurfaceScene()))
            let island = ShellIsland(surface: widget.surface, monitor: monitor, size: size, registry: registry)
            defer { island.close() }
            func paint(width: CGFloat) {
                widget.set("vars") { writer in
                    writer.map(1)
                    writer.key("width")
                    writer.number(width)
                }
                widget.render(ShellBarData())
                island.layoutSurface()
            }
            paint(width: 100)
            island.update(monitor: monitor, size: size, visible: true, level: .popUpMenu)
            let frame = island.panel.frame
            let row = try XCTUnwrap(island.regions.first).midY
            let spot = CGPoint(x: frame.minX + 20, y: row)
            let edge = CGPoint(x: frame.minX + 90, y: row)
            try await LiveRouteWatch.clicks(at: edge, reach: island.panel)

            let passThrough = MousePassThrough(at: ScreenCoordinateSpace.toWindowServer(point: spot))
            defer { passThrough.end() }
            try await LiveRouteWatch.clicks(at: spot, reach: island.panel, false)
            paint(width: 300)
            try await LiveRouteWatch.clicks(at: CGPoint(x: frame.minX + 290, y: row), reach: island.panel)
            paint(width: 50)
            try await LiveRouteWatch.clicks(at: edge, reach: island.panel, false)
            XCTAssertNotEqual(
                NSWindow.windowNumber(at: spot, belowWindowWithWindowNumber: 0),
                island.panel.windowNumber
            )
            passThrough.end()
            try await LiveRouteWatch.clicks(at: spot, reach: island.panel)
        }

        private func verifyPaintedIsland(
            _ panel: ShellIslandPanel, over clockFrame: CGRect, clockIsHit: () async throws -> Bool
        ) async throws {
            let opacity = panel.alphaValue
            let clock = ScreenCoordinateSpace.toAppKit(rect: clockFrame).center
            try await LiveRouteWatch.clicks(at: clock, reach: panel)
            let covered = try await clockIsHit()
            XCTAssertFalse(covered, "The painted island must cover the clock")

            let passThrough = MousePassThrough(at: clockFrame.center)
            defer { passThrough.end() }
            try await LiveRouteWatch.clicks(at: clock, reach: panel, false)
            let duringPassThrough = try await clockIsHit()
            XCTAssertTrue(duringPassThrough, "The clock must be found through the island")
            passThrough.end()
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
