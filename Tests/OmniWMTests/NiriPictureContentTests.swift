// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class NiriPictureContentTests: XCTestCase {
    private final class Panel: NiriEdgePictureWindow {
        override func orderIn() {}
    }

    func testPanelUsesSurfaceAndCropDirectlyAndStillResetsCrop() throws {
        let panel = Panel()
        defer { panel.destroy() }
        let size = CGSize(width: 80, height: 60)
        let crop = CGRect(origin: CGPoint(x: size.width / 4, y: size.height / 4), size: CGSize(
            width: size.width / 2, height: size.height / 2
        ))
        let preview = try makeOverviewPreviewFrame(width: Int(size.width), height: Int(size.height), contentRect: crop)
        let frame = CGRect(origin: .zero, size: size)
        let geometry = try XCTUnwrap(NiriEdgePictureGeometry(frame: frame, displayFrame: frame))
        panel.update(geometry: geometry, content: .preview(preview), activate: {})
        let layer = try XCTUnwrap(panel.contentView?.layer?.sublayers?.first)
        XCTAssertTrue(layer.contents as AnyObject? === preview.surface)
        XCTAssertEqual(layer.contentsRect, CGRect(
            x: crop.minX / size.width, y: crop.minY / size.height,
            width: crop.width / size.width, height: crop.height / size.height
        ))
        let image = try image(size: size)
        panel.setContent(.image(image))
        XCTAssertTrue(layer.contents as AnyObject? === image)
        XCTAssertEqual(layer.contentsRect, CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
    }

    func testTallStillKeepsItsAspectWhenThePanelClipsAtTheTop() throws {
        let panel = Panel()
        defer { panel.destroy() }
        let tileSize = CGSize(width: 64, height: 128)
        let imageSize = CGSize(width: tileSize.width, height: tileSize.height * 2)
        let image = try image(size: imageSize)
        let display = CGRect(origin: .zero, size: tileSize)
        let tile = display.offsetBy(dx: 0, dy: tileSize.height / 2)
        let visibleTile = tile.intersection(display)
        let geometry = try XCTUnwrap(NiriEdgePictureGeometry(
            frame: tile, displayFrame: display, clipsToSourceDisplay: true
        ))

        panel.update(geometry: geometry, content: .image(image), activate: {})

        let layer = try XCTUnwrap(panel.contentView?.layer?.sublayers?.first)
        let selectedHeight = tileSize.height / imageSize.height
        XCTAssertEqual(layer.contentsRect, CGRect(
            x: 0, y: (1 - selectedHeight) / 2, width: 1, height: selectedHeight
        ))
        XCTAssertEqual(layer.frame, tile.offsetBy(dx: -visibleTile.minX, dy: -visibleTile.minY))
        XCTAssertEqual(panel.frame, visibleTile)
    }

    func testLiveCropFillsTheLogicalTileAndUpdatesWhenItResizes() throws {
        let panel = Panel()
        defer { panel.destroy() }
        let surfaceSize = CGSize(width: 128, height: 256)
        let source = CGRect(
            x: surfaceSize.width / 4, y: surfaceSize.height / 8,
            width: surfaceSize.width / 2, height: surfaceSize.height / 2
        )
        let preview = try makeOverviewPreviewFrame(
            width: Int(surfaceSize.width), height: Int(surfaceSize.height), contentRect: source
        )
        let display = CGRect(origin: .zero, size: surfaceSize)
        let tile = CGRect(origin: .zero, size: CGSize(width: source.width, height: source.width))
        let initial = try XCTUnwrap(NiriEdgePictureGeometry(frame: tile, displayFrame: display))
        let resized = try XCTUnwrap(NiriEdgePictureGeometry(
            frame: CGRect(origin: .zero, size: source.size), displayFrame: display
        ))

        panel.update(geometry: initial, content: .preview(preview), activate: {})

        let layer = try XCTUnwrap(panel.contentView?.layer?.sublayers?.first)
        XCTAssertTrue(layer.contents as AnyObject? === preview.surface)
        XCTAssertEqual(layer.contentsRect, CGRect(
            x: source.minX / surfaceSize.width,
            y: 1 - (source.midY + tile.height / 2) / surfaceSize.height,
            width: source.width / surfaceSize.width, height: tile.height / surfaceSize.height
        ))

        panel.update(geometry: resized, content: .preview(preview), activate: {})

        XCTAssertEqual(layer.contentsRect, CGRect(
            x: source.minX / surfaceSize.width, y: 1 - source.maxY / surfaceSize.height,
            width: source.width / surfaceSize.width, height: source.height / surfaceSize.height
        ))
    }

    func testPanelForwardsOnlyItsOcclusionNotificationsAndClearsObserverOnReuse() {
        let panel = Panel()
        let other = Panel()
        defer { panel.destroy()
            other.destroy()
        }
        var changes = 0
        panel.observeVisibility { changes += 1 }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: other)
        XCTAssertEqual(changes, 0)
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        XCTAssertEqual(changes, 1)
        panel.hide()
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        XCTAssertEqual(changes, 1)
    }

    private func image(size: CGSize) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }
}
