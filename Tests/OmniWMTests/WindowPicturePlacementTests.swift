// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class WindowPicturePlacementTests: XCTestCase {
    private let active = WindowOutline(size: CGSize(width: 900, height: 700), margins: .activeWindow)
    private var inactive: WindowOutline {
        WindowOutline(size: active.size, margins: WindowShadowMargins(left: 23, top: 16, right: 23, bottom: 30))
    }

    private var bare: WindowOutline {
        WindowOutline(size: active.size, margins: WindowShadowMargins(left: 0, top: 0, right: 0, bottom: 0))
    }

    func testMarginsAreTheRoomBetweenTheWindowAndItsShadow() {
        let window = CGRect(x: 100, y: 50, width: 300, height: 200)
        let margins = active.margins
        let frame = CGRect(
            origin: CGPoint(x: window.minX - margins.left, y: window.minY - margins.top),
            size: margins.whole(around: window.size)
        )
        XCTAssertEqual(WindowShadowMargins(around: window, within: frame), margins)
        XCTAssertEqual(WindowShadowMargins(around: window, within: window), bare.margins)
        XCTAssertEqual(WindowShadowMargins(around: window, within: .zero).left, window.minX)
    }

    func testAnExactPictureKeepsTheWindowsOwnPixelsWhateverItsShadow() {
        let scale: CGFloat = 2
        let placement = WindowPicturePlacement(of: inactive, naturalScale: scale)
        for window in [active, inactive, bare] {
            XCTAssertEqual(placement.rect(of: window), CGRect(
                x: window.margins.left * scale, y: window.margins.top * scale,
                width: window.size.width * scale, height: window.size.height * scale
            ))
        }
        XCTAssertEqual(placement, WindowPicturePlacement(of: active, naturalScale: scale))
    }

    func testAnExactPictureShrinksOnlyWhenItsWindowOutgrowsIt() {
        let scale: CGFloat = 2
        let placement = WindowPicturePlacement(of: active, naturalScale: scale)
        let grown = WindowOutline(
            size: CGSize(width: active.size.width * 2, height: active.size.height), margins: active.margins
        )
        let whole = grown.margins.whole(around: grown.size)
        XCTAssertEqual(
            placement.rect(of: grown).width, placement.requestedPixels.width / whole.width * grown.size.width
        )
    }

    func testASmallPictureAlwaysHasAtLeastTheWantedPixels() {
        let wanted = CGSize(width: 180, height: 140)
        for start in [active, inactive, bare] {
            let placement = WindowPicturePlacement(of: start, fitting: wanted)
            for window in [active, inactive, bare] {
                let rect = placement.rect(of: window)
                XCTAssertGreaterThanOrEqual(rect.width, wanted.width)
                XCTAssertGreaterThanOrEqual(rect.height, wanted.height)
                XCTAssertEqual(rect.width / rect.height, window.size.width / window.size.height, accuracy: 1e-9)
                XCTAssertLessThanOrEqual(rect.maxX, placement.requestedPixels.width)
                XCTAssertLessThanOrEqual(rect.maxY, placement.requestedPixels.height)
            }
        }
    }

    func testAnUnusuallyLargeShadowGetsItsOwnRoom() {
        let large = WindowShadowMargins(left: 200, top: 10, right: 80, bottom: 300)
        let placement = WindowPicturePlacement(
            of: WindowOutline(size: active.size, margins: large), naturalScale: 1
        )
        XCTAssertEqual(placement.requestedPixels, large.enlarged(to: .activeWindow).whole(around: active.size))
        XCTAssertEqual(large.enlarged(to: .activeWindow).top, WindowShadowMargins.activeWindow.top)
    }
}
