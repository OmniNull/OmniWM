// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class QuakeTerminalTabCloseFocusTests: XCTestCase {
    private let tabCount = 4
    private var remaining: Int {
        tabCount - 1
    }

    private var first: Int {
        0
    }

    private var middle: Int {
        tabCount / 2
    }

    private var last: Int {
        tabCount - 1
    }

    func testClosingTheActiveTabFocusesItsRightNeighborByDefault() {
        let rightNeighborAfterRemoval = middle
        XCTAssertEqual(
            QuakeTerminalTabs.activeIndex(
                afterClosing: middle,
                active: middle,
                remaining: remaining,
                towardLeft: false
            ),
            rightNeighborAfterRemoval
        )
    }

    func testClosingTheActiveTabFocusesItsLeftNeighborWhenConfigured() {
        let leftNeighbor = middle - 1
        XCTAssertEqual(
            QuakeTerminalTabs.activeIndex(afterClosing: middle, active: middle, remaining: remaining, towardLeft: true),
            leftNeighbor
        )
    }

    func testClosingTheFirstActiveTabFallsBackToItsRightNeighborWhenConfiguredLeft() {
        let rightNeighborAfterRemoval = first
        XCTAssertEqual(
            QuakeTerminalTabs.activeIndex(afterClosing: first, active: first, remaining: remaining, towardLeft: true),
            rightNeighborAfterRemoval
        )
    }

    func testClosingTheLastActiveTabFocusesItsLeftNeighborEitherWay() {
        let leftNeighbor = last - 1
        for towardLeft in [false, true] {
            XCTAssertEqual(
                QuakeTerminalTabs.activeIndex(
                    afterClosing: last,
                    active: last,
                    remaining: remaining,
                    towardLeft: towardLeft
                ),
                leftNeighbor
            )
        }
    }

    func testClosingAnInactiveTabKeepsTheActiveTabFocused() {
        for towardLeft in [false, true] {
            let activeAfterEarlierRemoval = middle - 1
            XCTAssertEqual(
                QuakeTerminalTabs.activeIndex(
                    afterClosing: first,
                    active: middle,
                    remaining: remaining,
                    towardLeft: towardLeft
                ),
                activeAfterEarlierRemoval
            )
            XCTAssertEqual(
                QuakeTerminalTabs.activeIndex(
                    afterClosing: last,
                    active: middle,
                    remaining: remaining,
                    towardLeft: towardLeft
                ),
                middle
            )
        }
    }
}
