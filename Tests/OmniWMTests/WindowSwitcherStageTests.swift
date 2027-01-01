// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class WindowSwitcherStageTests: XCTestCase {
    private typealias Stage = WindowSwitcherStage
    private let display = CGRect(x: 0, y: 0, width: 1512, height: 913)
    private let strip = CGRect(x: 266, y: 16, width: 980, height: 124)

    private func stage(_ place: CGRect?, window: CGSize? = nil, tagWidth: CGFloat = 400) -> Stage {
        Stage(
            place: place, radii: .systemDefault, window: window, tagWidth: tagWidth,
            area: Stage.area(of: display, above: strip)
        )
    }

    func testAWindowOnScreenLightsUpWhereItIs() {
        let place = CGRect(x: 762, y: 360, width: 738, height: 541)
        let stage = stage(place)
        XCTAssertEqual(stage.lit, place)
        XCTAssertEqual(stage.radii, .systemDefault)
        XCTAssertFalse(stage.isPicture)
        XCTAssertEqual(stage.tag.midX, place.midX)
        XCTAssertEqual(stage.tag.minY, place.minY + Stage.tagMargin)
    }

    func testTheNameStaysOnTheDisplayAndAboveTheStrip() {
        let area = Stage.area(of: display, above: strip)
        XCTAssertGreaterThan(area.minY, strip.maxY)
        XCTAssertEqual(area.maxY, display.maxY)
        for place in [
            display, CGRect(x: 0, y: 0, width: 300, height: 200), CGRect(x: 1400, y: 800, width: 500, height: 400),
            CGRect(x: -900, y: 100, width: 1000, height: 700)
        ] {
            for width in [CGFloat(120), 400, 5000] {
                XCTAssertTrue(area.contains(stage(place, tagWidth: width).tag))
            }
        }
    }

    func testAWindowElsewhereAppearsInTheMiddleInItsOwnShape() {
        let area = Stage.area(of: display, above: strip)
        let most = CGSize(width: area.width * Stage.largestShare.width, height: area.height * Stage.largestShare.height)
        let pixel: CGFloat = 1
        for window in [
            CGSize(width: 1492, height: 860),
            CGSize(width: 500, height: 860),
            CGSize(width: 2400, height: 300)
        ] {
            let stage = stage(nil, window: window)
            XCTAssertTrue(stage.isPicture)
            XCTAssertEqual(stage.lit.midX, area.midX, accuracy: pixel)
            XCTAssertEqual(stage.lit.midY, area.midY, accuracy: pixel)
            XCTAssertLessThanOrEqual(stage.lit.width, most.width + pixel)
            XCTAssertLessThanOrEqual(stage.lit.height, most.height + pixel)
            let scale = stage.lit.width / window.width
            XCTAssertEqual(stage.lit.height, window.height * scale, accuracy: pixel)
        }
        let small = CGSize(width: 300, height: 200)
        XCTAssertEqual(stage(nil, window: small).lit.size, small)
        XCTAssertEqual(stage(nil).lit.width, most.width, accuracy: pixel)
        XCTAssertEqual(stage(nil).lit.height, most.height, accuracy: pixel)
    }

    func testAnotherDisplayKeepsItsWholeArea() {
        let other = display.offsetBy(dx: display.width, dy: 0)
        XCTAssertEqual(Stage.area(of: other, above: strip), other)
    }
}
