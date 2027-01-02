// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class ScratchpadBackdropTests: XCTestCase {
    func testTheBackdropBelongsRightAboveTheFirstWindowBehindTheScratchpad() {
        let (front, back, backdrop, overlay, other): (CGWindowID, CGWindowID, CGWindowID, CGWindowID, CGWindowID)
            = (1, 2, 3, 4, 5)
        let cases: [(stack: [CGWindowID], expected: ScratchpadBackdropPlacement)] = [
            ([], .unknown),
            ([other, backdrop, overlay], .unknown),
            ([front], .above(nil)),
            ([front, overlay], .above(nil)),
            ([front, backdrop], .settled),
            ([front, other, backdrop], .above(other)),
            ([front, backdrop, other], .settled),
            ([other, front, other, back, backdrop, other], .settled),
            ([front, backdrop, back, other], .above(other)),
            ([front, back, other, backdrop], .above(other)),
            ([front, overlay, backdrop, other], .settled),
            ([front, overlay, other, backdrop], .above(other)),
            ([front, backdrop, overlay, other], .above(other)),
            ([front, other, overlay, backdrop], .above(other))
        ]
        let members = [back, front].map { WindowToken(pid: 1, windowId: Int($0)) }
        for test in cases {
            XCTAssertEqual(
                ScratchpadBackdropPlacement(
                    of: backdrop, members: members, frontToBack: test.stack, isOverlay: { $0 == overlay }
                ),
                test.expected, "\(test.stack)"
            )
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

    func testValidationKeepsValuesInRangeAndReplacesUnusableOnes() {
        let (blur, dim) = (ScratchpadBackdropSettings.blurRange, ScratchpadBackdropSettings.dimRange)
        let defaults = ScratchpadBackdropSettings.default
        let cases: [(ScratchpadBackdropSettings, ScratchpadBackdropSettings)] = [
            (
                .init(enabled: true, blur: blur.upperBound.nextUp, dim: dim.lowerBound.nextDown),
                .init(enabled: true, blur: blur.upperBound, dim: dim.lowerBound)
            ),
            (
                .init(blur: blur.lowerBound.nextDown, dim: dim.upperBound.nextUp),
                .init(blur: blur.lowerBound, dim: dim.upperBound)
            ),
            (.init(blur: .nan, dim: .infinity), .init(blur: defaults.blur, dim: defaults.dim))
        ]
        for (value, expected) in cases { XCTAssertEqual(value.validated, expected) }
    }
}
