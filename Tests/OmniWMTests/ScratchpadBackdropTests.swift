// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class ScratchpadBackdropTests: XCTestCase {
    func testLowestMemberHasNoOtherMemberBelowIt() {
        let stack: [CGWindowID] = [5, 1, 7, 2, 9]
        let below: (CGWindowID) -> [CGWindowID]? = { window in
            stack.firstIndex(of: window).map { Array(stack[($0 + 1)...]) }
        }

        XCTAssertEqual(ScratchpadBackdropOrder.lowest(of: [1, 2], windowsBelow: below), 2)
        XCTAssertEqual(ScratchpadBackdropOrder.lowest(of: [2, 5], windowsBelow: below), 2)
        XCTAssertNil(ScratchpadBackdropOrder.lowest(of: [42], windowsBelow: below))
    }

    func testAnchorKeepsOwnedSurfacesAboveTheBackdropAndSkipsNeedlessReorders() {
        let isOwned: (CGWindowID) -> Bool = { $0 == 50 }
        func anchor(_ below: [CGWindowID]) -> CGWindowID? {
            ScratchpadBackdropOrder.anchor(below: 1, backdrop: 99, windowsBelow: below, isOwned: isOwned)
        }

        XCTAssertNil(anchor([99, 7]))
        XCTAssertNil(anchor([50, 99, 7]))
        XCTAssertEqual(anchor([99, 50, 7]), 50)
        XCTAssertEqual(anchor([7, 99]), 1)
        XCTAssertEqual(anchor([50, 7, 99]), 50)
        XCTAssertEqual(anchor([]), 1)
    }

    func testRegionLeavesOutTheMembers() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let holes = [
            CGRect(x: 100, y: 100, width: 300, height: 300), CGRect(x: 300, y: 300, width: 900, height: 200)
        ]
        let rects = ScratchpadBackdropRegion.rects(of: display, excluding: holes)

        for x in stride(from: 5.0, to: 1000, by: 10) {
            for y in stride(from: 5.0, to: 800, by: 10) {
                let point = CGPoint(x: x, y: y)
                let covered = holes.contains { $0.contains(point) }
                XCTAssertEqual(rects.count(where: { $0.contains(point) }), covered ? 0 : 1, "\(point)")
            }
        }
    }

    func testSettingsRoundTripAndStayOutOfDefaultFiles() throws {
        let defaults = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(.defaults()))
        XCTAssertNil(defaults.scratchpads.backdrop)

        var export = SettingsExport.defaults()
        export.scratchpads.backdrop = ScratchpadBackdropSettings(enabled: true, blur: 12, dim: 0.5)
        XCTAssertEqual(try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(export)), export)

        let partial = Data("return { scratchpads = { backdrop = { enabled = true } } }".utf8)
        XCTAssertEqual(
            try SettingsLuauFixture.decode(partial).scratchpads.backdrop, ScratchpadBackdropSettings(enabled: true)
        )
    }

    func testValidationClampsValues() {
        let value = ScratchpadBackdropSettings(enabled: true, blur: 900, dim: -1).validated
        XCTAssertEqual(value, ScratchpadBackdropSettings(enabled: true, blur: 100, dim: 0))
    }
}
