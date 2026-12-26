// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import Synchronization
import XCTest

final class HiddenBarIconCaptureTests: XCTestCase {
    private final class Calls: Sendable {
        let allowed = Atomic<Int>(0)
        let requests = Atomic<Int>(0)
    }

    private let displayFrame = CGRect(x: 2560, y: -1080, width: 1920, height: 1080)
    private let hostFrame = CGRect(x: 2560, y: -1080, width: 1920, height: 30)
    private let itemBounds = CGRect(x: 4000, y: -1077, width: 100, height: 24)

    private func matches(
        bundleIdentifier: String? = "com.apple.MenuBarAgent",
        layer: Int = Int(CGWindowLevelForKey(.mainMenuWindow)),
        frame: CGRect? = nil,
        bounds: CGRect? = nil
    ) -> Bool {
        HiddenBarIconCaptureService.isMenuBarHostingWindow(
            bundleIdentifier: bundleIdentifier,
            layer: layer,
            frame: frame ?? hostFrame,
            displayFrame: displayFrame,
            itemBounds: bounds ?? itemBounds
        )
    }

    private func item(_ ordinal: Int, bounds: CGRect) -> ResolvedMenuBarItem {
        ResolvedMenuBarItem(key: MenuBarItemKey(bundleID: "com.example.app", ordinal: ordinal), pid: 1, bounds: bounds)
    }

    private func menuBarPicture(painting items: [CGRect], scale: CGFloat) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(hostFrame.width * scale), height: Int(hostFrame.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        for item in items {
            context.fill(CGRect(
                x: (item.minX - hostFrame.minX) * scale, y: (hostFrame.maxY - item.maxY) * scale,
                width: item.width * scale, height: item.height * scale
            ))
        }
        return try XCTUnwrap(context.makeImage())
    }

    func testACaptureCancelledBeforeItStartsTakesNoPicture() async {
        for cancelledWhileStarting in [false, true] {
            let calls = Calls()
            let icons = await Task { [items = [item(0, bounds: itemBounds)], hostFrame] in
                if !cancelledWhileStarting { withUnsafeCurrentTask { $0?.cancel() } }
                return await HiddenBarIconCaptureService.captureVisible(items, allowed: {
                    calls.allowed.add(1, ordering: .relaxed)
                    if cancelledWhileStarting { withUnsafeCurrentTask { $0?.cancel() } }
                    return true
                }, host: { _ in
                    calls.requests.add(1, ordering: .relaxed)
                    return MenuBarHost(token: WindowToken(pid: 2, windowId: 3), frame: hostFrame)
                }, picture: { _ in
                    calls.requests.add(1, ordering: .relaxed)
                    return nil
                })
            }.value
            let label = "cancelled while starting \(cancelledWhileStarting)"
            XCTAssertTrue(icons.isEmpty, label)
            XCTAssertEqual(calls.allowed.load(ordering: .relaxed), cancelledWhileStarting ? 1 : 0, label)
            XCTAssertEqual(calls.requests.load(ordering: .relaxed), 0, label)
        }
    }

    func testOnePictureOfTheHostYieldsEveryPaintedIconAtThePicturesScale() async throws {
        let shown = [itemBounds, itemBounds.offsetBy(dx: itemBounds.width, dy: 0)]
        let empty = itemBounds.offsetBy(dx: -itemBounds.width, dy: 0)
        let items = (shown + [empty]).enumerated().map { item($0.offset, bounds: $0.element) }
        let host = MenuBarHost(token: WindowToken(pid: 2, windowId: 3), frame: hostFrame)
        for scale in [CGFloat(1), 2] {
            let calls = Calls()
            let picture = try menuBarPicture(painting: shown, scale: scale)
            let icons = await HiddenBarIconCaptureService.captureVisible(items, allowed: { true }, host: { bounds in
                XCTAssertEqual(bounds, items.reduce(CGRect.null) { $0.union($1.bounds) })
                return host
            }, picture: { token in
                calls.requests.add(1, ordering: .relaxed)
                return token == host.token ? picture : nil
            })
            XCTAssertEqual(calls.requests.load(ordering: .relaxed), 1)
            XCTAssertEqual(Set(icons.keys), Set(items.prefix(shown.count).map(\.key)))
            for icon in icons.values {
                XCTAssertEqual(icon.scale, scale)
                XCTAssertEqual(icon.image.width, Int(itemBounds.width * scale))
                XCTAssertEqual(icon.image.height, Int(itemBounds.height * scale))
            }
        }
    }

    func testMissingHostTakesNoPicture() async {
        let calls = Calls()
        let icons = await HiddenBarIconCaptureService.captureVisible(
            [item(0, bounds: itemBounds)], allowed: { true }, host: { _ in nil }, picture: { _ in
                calls.requests.add(1, ordering: .relaxed)
                return nil
            }
        )
        XCTAssertTrue(icons.isEmpty)
        XCTAssertEqual(calls.requests.load(ordering: .relaxed), 0)
    }

    func testAcceptsHostOnDisplayAbovePrimary() {
        XCTAssertTrue(matches())
        XCTAssertTrue(matches(bounds: hostFrame))
    }

    func testRejectsOtherOwnersAndWindowLayers() {
        XCTAssertFalse(matches(bundleIdentifier: nil))
        XCTAssertFalse(matches(bundleIdentifier: "com.example.StatusItem"))
        XCTAssertFalse(matches(layer: Int(CGWindowLevelForKey(.statusWindow))))
        XCTAssertFalse(matches(layer: Int(CGWindowLevelForKey(.normalWindow))))
    }

    func testRejectsOtherDisplayAndNonMenuBarFrames() {
        XCTAssertFalse(matches(frame: CGRect(x: 0, y: 0, width: 2560, height: 30)))
        XCTAssertFalse(matches(frame: hostFrame.offsetBy(dx: 0, dy: 30)))
        XCTAssertFalse(matches(frame: CGRect(x: 2560, y: -1080, width: 1800, height: 30)))
        XCTAssertFalse(matches(frame: displayFrame))
        XCTAssertFalse(matches(frame: CGRect(x: 2560, y: -1080, width: 1920, height: 0)))
    }

    func testRejectsHostThatDoesNotContainAllRequestedItems() {
        XCTAssertFalse(matches(bounds: CGRect(x: 4470, y: -1077, width: 24, height: 24)))
        XCTAssertFalse(matches(bounds: CGRect(x: 4000, y: -1055, width: 24, height: 24)))
    }

    func testCropsRelativeToHostInsteadOfRequestedItems() {
        XCTAssertEqual(
            HiddenBarIconCaptureService.cropRects(bounds: [itemBounds], union: hostFrame, scale: 1),
            [CGRect(x: 1440, y: 3, width: 100, height: 24)]
        )
        XCTAssertEqual(
            HiddenBarIconCaptureService.cropRects(bounds: [itemBounds], union: hostFrame, scale: 2),
            [CGRect(x: 2880, y: 6, width: 200, height: 48)]
        )
        let union = CGRect(x: 100, y: 10, width: 90, height: 24)
        let bounds = [
            CGRect(x: 100, y: 10, width: 30, height: 24),
            CGRect(x: 160, y: 10, width: 30, height: 24)
        ]
        XCTAssertEqual(
            HiddenBarIconCaptureService.cropRects(bounds: bounds, union: union, scale: 1),
            [
                CGRect(x: 0, y: 0, width: 30, height: 24),
                CGRect(x: 60, y: 0, width: 30, height: 24)
            ]
        )
        XCTAssertEqual(
            HiddenBarIconCaptureService.cropRects(bounds: bounds, union: union, scale: 2),
            [
                CGRect(x: 0, y: 0, width: 60, height: 48),
                CGRect(x: 120, y: 0, width: 60, height: 48)
            ]
        )
    }

    func testFractionalItemBoundsExpandToWholePixels() {
        let bounds = CGRect(x: 3000.25, y: -1077.75, width: 24.25, height: 20.25)
        XCTAssertEqual(
            HiddenBarIconCaptureService.cropRects(bounds: [bounds], union: hostFrame, scale: 2),
            [CGRect(x: 880, y: 4, width: 49, height: 41)]
        )
    }

    func testCroppedIconEqualityIgnoresPixelsOutsideBounds() throws {
        let original = try capturedIcon(iconRed: 1, neighborGreen: 0)
        let neighborChanged = try capturedIcon(iconRed: 1, neighborGreen: 1)
        let iconChanged = try capturedIcon(iconRed: 0.5, neighborGreen: 0)

        XCTAssertTrue(HiddenBarIconCache.isVisuallyEqual(original, neighborChanged))
        XCTAssertFalse(HiddenBarIconCache.isVisuallyEqual(original, iconChanged))
        XCTAssertEqual(original.image.bytesPerRow, original.image.width * 4)
        let bytes = try XCTUnwrap(original.image.dataProvider?.data)
        XCTAssertEqual(CFDataGetLength(bytes), original.image.width * original.image.height * 4)
    }

    #if OMNIWM_LIVE_CHECKS
        func testLivePictureOfTheMenuBarCoversItAtTheDisplaysScale() async throws {
            let display = CGDisplayBounds(CGMainDisplayID())
            let mode = try XCTUnwrap(CGDisplayCopyDisplayMode(CGMainDisplayID()))
            let scale = CGFloat(mode.pixelWidth) / CGFloat(mode.width)
            let corner = CGRect(origin: display.origin, size: CGSize(width: 1, height: 1))
            guard PrivacyAccess.allowsScreenCapture,
                  let host = HiddenBarIconCaptureService.menuBarHost(containing: corner)
            else { throw MissingTestPrerequisite("Screen Recording access and a menu bar on the main display") }
            let captured = await HiddenBarIconCaptureService.windowPicture(of: host.token)
            let picture = try XCTUnwrap(captured)
            XCTAssertEqual(host.frame.width, display.width)
            XCTAssertEqual(CGFloat(picture.width), host.frame.width * scale)
            XCTAssertEqual(CGFloat(picture.height), host.frame.height * scale)
        }
    #endif

    private func capturedIcon(iconRed: CGFloat, neighborGreen: CGFloat) throws -> CapturedIcon {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 100,
            height: 24,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let iconRect = CGRect(x: 20, y: 0, width: 24, height: 24)
        context.setFillColor(CGColor(red: iconRed, green: 0, blue: 0, alpha: 1))
        context.fill(iconRect)
        context.setFillColor(CGColor(red: 0, green: neighborGreen, blue: 0, alpha: 1))
        context.fill(CGRect(x: 80, y: 0, width: 20, height: 24))
        let composite = try XCTUnwrap(context.makeImage())
        let image = try XCTUnwrap(HiddenBarIconCaptureService.isolatedCrop(composite, to: iconRect))
        return CapturedIcon(image: image, scale: 2)
    }
}
