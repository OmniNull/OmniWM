// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceSwipeBackdropTests: XCTestCase {
    func testNativeBlackCaptureTakesPrecedenceOverValidWallpaperFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(NSBitmapImageRep(cgImage: makeImage()).representation(using: .png, properties: [:]))
            .write(to: url)
        let wallpaper = OverviewWallpaperCache()
        wallpaper.desktopImageURL = { _ in url }
        let black = try makeImage(color: CGColor(gray: 0, alpha: 1))
        wallpaper.captureWallpaper = { _ in black }
        let backdrop = WorkspaceSwipeBackdrop(wallpaperCache: wallpaper)

        let image = try XCTUnwrap(backdrop.image(for: monitor))
        let pixel = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
        XCTAssertEqual(pixel.redComponent, 0)
        XCTAssertEqual(pixel.greenComponent, 0)
        XCTAssertEqual(pixel.blueComponent, 0)
        XCTAssertEqual(pixel.alphaComponent, 1)
    }

    func testMissingWallpaperFileUsesAndCachesRealDesktopImage() throws {
        let wallpaper = OverviewWallpaperCache()
        wallpaper.desktopImageURL = { _ in URL(fileURLWithPath: "/nonexistent/swipe-wallpaper.png") }
        let image = try makeImage()
        var captures = 0
        wallpaper.captureWallpaper = { _ in
            captures += 1
            return image
        }
        let backdrop = WorkspaceSwipeBackdrop(wallpaperCache: wallpaper)

        XCTAssertTrue(backdrop.image(for: monitor) === image)
        XCTAssertTrue(backdrop.image(for: monitor) === image)
        XCTAssertEqual(captures, 1)
    }

    func testMissingOrCroppedDesktopImageCannotBecomeBackdrop() throws {
        let missingCache = OverviewWallpaperCache()
        missingCache.desktopImageURL = { _ in nil }
        missingCache.captureWallpaper = { _ in nil }
        XCTAssertNil(WorkspaceSwipeBackdrop(wallpaperCache: missingCache).image(for: monitor))

        let croppedImage = try makeImage(width: 1)
        let croppedCache = OverviewWallpaperCache()
        croppedCache.desktopImageURL = { _ in nil }
        croppedCache.captureWallpaper = { _ in croppedImage }
        XCTAssertNil(WorkspaceSwipeBackdrop(wallpaperCache: croppedCache).image(for: monitor))
    }

    func testWallpaperSelectionExcludesBackstopOtherDisplaysAndAppWindows() throws {
        let frame = CGRect(x: 0, y: 0, width: 4, height: 3)
        let desktop = CGWindowLevelForKey(.desktopWindow)
        let wallpaperId: UInt32 = 4
        let windows = [
            window(1, level: desktop - 3, frame: frame),
            window(2, level: desktop - 1, frame: frame.offsetBy(dx: frame.width, dy: 0)),
            window(3, level: 0, frame: frame),
            window(wallpaperId, level: desktop - 1, frame: frame)
        ]
        let wallpaper = try makeImage()
        let captured = SkyLight.captureWallpaper(in: windows, frame: frame) { id in
            XCTAssertEqual(id, wallpaperId)
            return wallpaper
        }
        XCTAssertTrue(captured === wallpaper)
        XCTAssertNil(SkyLight.captureWallpaper(in: Array(windows.prefix(3)), frame: frame) { _ in wallpaper })
    }

    func testCaptureSkipsAnAlmostTransparentDesktopLayerAndKeepsAnOpaqueLiveWallpaper() throws {
        let frame = monitor.frame
        let desktop = CGWindowLevelForKey(.desktopWindow)
        let front: UInt32 = 1
        let back: UInt32 = 2
        let windows = [window(front, level: desktop + 1, frame: frame), window(back, level: desktop, frame: frame)]
        let transparent = try makeImage(color: CGColor(gray: 1, alpha: 0.01))
        let black = try makeImage(color: CGColor(gray: 0, alpha: 1))
        for (top, expected) in [(transparent, [front, back]), (black, [front])] {
            var captures: [UInt32] = []
            let image = SkyLight.captureWallpaper(in: windows, frame: frame) { id in
                captures.append(id)
                return id == front ? top : black
            }
            XCTAssertTrue(image === black)
            XCTAssertEqual(captures, expected)
        }
        XCTAssertNil(SkyLight.captureWallpaper(in: windows, frame: frame) { _ in transparent })
    }

    func testLiveWallpaperAboveTheDesktopIsPreferredAndCropped() throws {
        let frame = CGRect(x: 0, y: 0, width: 4, height: 3)
        let live = frame.insetBy(dx: -1, dy: -1)
        let desktop = CGWindowLevelForKey(.desktopWindow)
        let icons = CGWindowLevelForKey(.desktopIconWindow)
        let liveId: UInt32 = 2
        let windows = [
            window(1, level: icons, frame: frame),
            window(liveId, level: desktop + 1, frame: live),
            window(3, level: desktop - 1, frame: frame)
        ]
        let image = try makeImage(width: 12, height: 10)
        let pixelsPerPoint = CGFloat(image.width) / live.width
        let croppedWidth = Int(frame.width * pixelsPerPoint)
        let croppedHeight = Int(frame.height * pixelsPerPoint)
        let captured = SkyLight.captureWallpaper(in: windows, frame: frame) { id in
            XCTAssertEqual(id, liveId)
            return image
        }
        let cropped = try XCTUnwrap(captured)
        XCTAssertEqual(cropped.width, croppedWidth)
        XCTAssertEqual(cropped.height, croppedHeight)
        XCTAssertTrue(SkyLight.crop(image, from: frame, to: frame) === image)

        let fractional = CGRect(origin: CGPoint(x: -0.25, y: -0.25), size: live.size)
        let offset = try XCTUnwrap(SkyLight.crop(image, from: fractional, to: frame))
        XCTAssertEqual(offset.width, croppedWidth)
        XCTAssertEqual(offset.height, croppedHeight)

        let clipped = try makeImage(width: croppedWidth, height: croppedHeight)
        XCTAssertTrue(SkyLight.crop(clipped, from: live, to: frame) === clipped)
        XCTAssertNil(SkyLight.crop(
            try makeImage(width: croppedWidth - 1, height: croppedHeight),
            from: live,
            to: frame
        ))
    }

    func testFullWindowCaptureIsCroppedWhenDisplayHasSameAspectRatio() throws {
        for scale in [1, 2] {
            let image = try makeCoordinateImage(width: 8 * scale, height: 6 * scale)
            let source = NSBitmapImageRep(cgImage: image)
            for origin in [CGPoint.zero, CGPoint(x: -8, y: 11)] {
                let windowFrame = CGRect(origin: origin, size: CGSize(width: 8, height: 6))
                let frame = CGRect(x: origin.x + 2, y: origin.y + 1, width: 4, height: 3)

                let cropped = try XCTUnwrap(SkyLight.crop(image, from: windowFrame, to: frame))

                XCTAssertEqual(cropped.width, 4 * scale)
                XCTAssertEqual(cropped.height, 3 * scale)
                let pixels = NSBitmapImageRep(cgImage: cropped)
                for (x, y) in [(0, 0), (4 * scale - 1, 3 * scale - 1)] {
                    XCTAssertEqual(pixels.colorAt(x: x, y: y), source.colorAt(x: x + 2 * scale, y: y + scale))
                }
            }
        }
    }

    func testAlreadyClippedWallpaperCaptureKeepsItsScale() throws {
        let windowFrame = CGRect(x: -1, y: -1, width: 6, height: 5)
        let frame = CGRect(x: 0, y: 0, width: 4, height: 3)
        for scale in [1, 2] {
            let clipped = try makeImage(width: 4 * scale, height: 3 * scale)
            XCTAssertTrue(SkyLight.crop(clipped, from: windowFrame, to: frame) === clipped)
            let invalid = try makeImage(width: 4 * scale, height: 3 * scale + 1)
            XCTAssertNil(SkyLight.crop(invalid, from: windowFrame, to: frame))
        }
    }

    func testCaptureBridgeRejectsMalformedResultsAndRetainsImage() throws {
        XCTAssertNil(SkyLight.firstCapturedImage(in: [] as CFArray))
        XCTAssertNil(SkyLight.firstCapturedImage(in: ["not an image"] as CFArray))
        let image = try autoreleasepool {
            try XCTUnwrap(SkyLight.firstCapturedImage(in: [try makeImage()] as CFArray))
        }
        XCTAssertEqual(image.width, 4)
        XCTAssertEqual(image.height, 3)
    }

    private var monitor: Monitor {
        let frame = CGRect(x: 0, y: 0, width: 4, height: 3)
        return Monitor(
            id: .init(displayId: 999), displayId: 999, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Backdrop test"
        )
    }

    private func window(_ id: UInt32, level: Int32, frame: CGRect) -> [String: Any] {
        [
            kCGWindowNumber as String: id,
            kCGWindowLayer as String: level,
            kCGWindowBounds as String: frame.dictionaryRepresentation
        ]
    }

    private func makeCoordinateImage(width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for y in 0 ..< height {
            for x in 0 ..< width {
                context.setFillColor(CGColor(
                    red: CGFloat(x) / CGFloat(width), green: CGFloat(y) / CGFloat(height), blue: 0, alpha: 1
                ))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func makeImage(
        width: Int = 4,
        height: Int = 3,
        color: CGColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    ) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}
