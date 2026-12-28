// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

#if OMNIWM_LIVE_CHECKS
    @MainActor
    final class WorkspaceSwipeCaptureLiveTests: XCTestCase {
        func testCombinedPictureUsesWindowOrderAndOmitsTheSwipePanel() async throws {
            guard PrivacyAccess.allowsScreenCapture else {
                throw MissingTestPrerequisite("Screen Recording permission is required")
            }
            _ = NSApplication.shared
            let screen = try XCTUnwrap(NSScreen.main)
            let size = CGSize(width: 96, height: 48)
            let frame = CGRect(
                x: screen.visibleFrame.midX.rounded(), y: screen.visibleFrame.midY.rounded(),
                width: size.width, height: size.height
            )
            let back = panel(frame: frame, color: .blue)
            let front = panel(frame: frame.divided(atDistance: size.width / 2, from: .minXEdge).slice, color: .red)
            let parked = panel(
                frame: frame.offsetBy(dx: size.width - SkyLightSwipeCapture.parkedWindowReveal, dy: 0), color: .green
            )
            defer {
                parked.close()
                front.close()
                back.close()
            }
            back.orderBack(nil)
            front.order(.above, relativeTo: back.windowNumber)
            parked.order(.above, relativeTo: front.windowNumber)
            parked.display()
            back.display()
            front.display()
            CATransaction.flush()
            for window in [back, front, parked] {
                XCTAssertEqual(SkyLight.shared.isWindowOrderedIn(UInt32(window.windowNumber)), true)
            }

            let worker = try XCTUnwrap(SkyLight.shared.workspaceSwipeCapture())
            let rect = ScreenCoordinateSpace.toWindowServer(rect: frame)
            let owned = [UInt32(front.windowNumber), UInt32(back.windowNumber)]
            let listed = await worker.windows(in: rect)
            let windows = listed.filter { owned.contains($0) }
            XCTAssertEqual(windows, owned)
            XCTAssertFalse(listed.contains(UInt32(parked.windowNumber)))
            let scale = screen.backingScaleFactor
            let combined = await worker.image(in: rect, scale: scale, windows: windows)
            let image = try XCTUnwrap(combined)
            XCTAssertEqual(image.width, Int(size.width * scale))
            XCTAssertEqual(image.height, Int(size.height * scale))
            try assertHalves(image, [.red, .blue])
            let registry = OwnedWindowRegistry()
            registry.register(
                front, surfaceId: "test-swipe", policy: SurfacePolicy(
                    kind: .workspaceSwipe, hitTestPolicy: .passthrough,
                    capturePolicy: .excluded, suppressesManagedFocusRecovery: false
                )
            )
            defer { registry.unregister(front) }
            let eligible = await worker.windows(in: rect).filter {
                owned.contains($0) && registry.isCaptureEligible(windowNumber: Int($0))
            }
            XCTAssertEqual(eligible, [UInt32(back.windowNumber)])
            let refreshed = await worker.image(in: rect, scale: 1, windows: eligible)
            let second = try XCTUnwrap(refreshed)
            XCTAssertEqual(second.width, Int(size.width))
            XCTAssertEqual(second.height, Int(size.height))
            try assertHalves(second, [.blue, .blue])
            try assertHalves(image, [.red, .blue])
        }

        private func panel(frame: CGRect, color: NSColor) -> NSPanel {
            let panel = NSPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.ignoresMouseEvents = true
            panel.hasShadow = false
            panel.backgroundColor = color
            return panel
        }

        private enum Channel: Int {
            case red, green, blue
        }

        private func assertHalves(_ image: CGImage, _ expected: [Channel], line: UInt = #line) throws {
            let width = expected.count
            let context = try XCTUnwrap(CGContext(
                data: nil, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: 1))
            let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            for (index, channel) in expected.enumerated() {
                let rgb = data.advanced(by: index * MemoryLayout<UInt32>.size)
                let others = [Channel.red, .green, .blue].filter { $0 != channel }
                for other in others {
                    XCTAssertGreaterThan(rgb[channel.rawValue], rgb[other.rawValue], line: line)
                }
            }
        }
    }
#endif
