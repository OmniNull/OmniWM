// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class SkyLightWindowOrderTests: XCTestCase {
    @MainActor
    func testCoverageRequiresEligibleWindowAboveTargetWithPartialOverlap() {
        let target = windowInfo(id: 100, frame: CGRect(x: 8, y: 38, width: 1424, height: 854))
        let floating = windowInfo(id: 101, frame: CGRect(x: 258, y: 0, width: 740, height: 900))
        let distant = windowInfo(id: 101, frame: CGRect(x: 1600, y: 38, width: 200, height: 200))
        let edge = windowInfo(id: 101, frame: CGRect(x: 1428, y: 38, width: 200, height: 200))

        XCTAssertEqual(isCovered(100, among: [101], in: [floating, target]), true)
        XCTAssertEqual(isCovered(100, among: [101], in: [target, floating]), false)
        XCTAssertEqual(isCovered(100, among: [102], in: [floating, target]), false)
        XCTAssertEqual(isCovered(100, among: [101], in: [distant, target]), false)
        XCTAssertEqual(isCovered(100, among: [101], in: [edge, target]), false)
    }

    @MainActor
    func testCoverageRequiresReadableTargetAndCandidateFrames() {
        let target = windowInfo(id: 100, frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let unreadable: [String: Any] = [kCGWindowNumber as String: UInt32(101)]

        XCTAssertNil(isCovered(100, among: [101], in: []))
        XCTAssertNil(isCovered(101, among: [100], in: [target, unreadable]))
        XCTAssertNil(isCovered(100, among: [101], in: [unreadable, target]))
    }

    private func windowInfo(id: UInt32, frame: CGRect) -> [String: Any] {
        [
            kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid_t(1), kCGWindowLayer as String: Int32(0),
            kCGWindowBounds as String: frame.dictionaryRepresentation
        ]
    }

    @MainActor
    private func isCovered(_ target: UInt32, among candidates: Set<UInt32>, in rows: [[String: Any]]) -> Bool? {
        SkyLight.hasOverlappingWindowsAbove(target, among: candidates) { OnScreenWindow.visit(rows, $0) }
    }

    func testOrderingModesMatchSkyLightContract() {
        XCTAssertEqual(SkyLightWindowOrder.above.rawValue, 1)
        XCTAssertEqual(SkyLightWindowOrder.out.rawValue, 0)
        XCTAssertEqual(SkyLightWindowOrder.below.rawValue, -1)
    }
}
