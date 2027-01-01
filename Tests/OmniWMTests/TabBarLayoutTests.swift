// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class TabBarLayoutTests: XCTestCase {
    private let height = TabBarMetrics.height

    func testTabsShareTheWidthEvenly() throws {
        let width: CGFloat = 800
        let layout = TabBarLayout(tabCount: 4, width: width, height: height)
        XCTAssertEqual(layout.tabWidth, width / 4)
        XCTAssertEqual(try XCTUnwrap(layout.tabRect(at: 2)).minX, width / 4 * 2)
        XCTAssertNil(layout.tabRect(at: 4))
        XCTAssertNil(layout.tabRect(at: -1))
    }

    func testCrowdedTabsDropTheirTitles() {
        let titled = TabBarMetrics.minimumTitledTabWidth
        XCTAssertTrue(TabBarLayout(tabCount: 3, width: titled * 3, height: height).showsTitles)
        let crowded = TabBarLayout(tabCount: 30, width: titled * 3, height: height)
        XCTAssertEqual(crowded.tabWidth, titled / 10, accuracy: 0.001)
        XCTAssertFalse(crowded.showsTitles)
    }

    func testHitTestingFindsTheTabUnderThePoint() {
        let width: CGFloat = 700
        let layout = TabBarLayout(tabCount: 7, width: width, height: height)
        let midY = height / 2
        XCTAssertEqual(layout.index(at: CGPoint(x: 0, y: midY)), 0)
        XCTAssertEqual(layout.index(at: CGPoint(x: width / 7 * 3 + 1, y: midY)), 3)
        XCTAssertEqual(layout.index(at: CGPoint(x: width - 0.001, y: midY)), 6)
    }

    func testHitTestingRejectsPointsOutsideTheBar() {
        let width: CGFloat = 300
        let layout = TabBarLayout(tabCount: 3, width: width, height: height)
        let midY = height / 2
        XCTAssertNil(layout.index(at: CGPoint(x: -1, y: midY)))
        XCTAssertNil(layout.index(at: CGPoint(x: width, y: midY)))
        XCTAssertNil(layout.index(at: CGPoint(x: 10, y: -1)))
        XCTAssertNil(layout.index(at: CGPoint(x: 10, y: height)))
        XCTAssertNil(layout.index(at: CGPoint(x: 10, y: height + 1)))
        XCTAssertNil(TabBarLayout(tabCount: 0, width: width, height: height).index(at: CGPoint(x: 10, y: midY)))
    }
}
