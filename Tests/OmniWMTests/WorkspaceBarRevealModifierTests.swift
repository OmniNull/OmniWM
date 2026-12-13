// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import CoreGraphics
@testable import OmniWM
import XCTest

final class WorkspaceBarRevealModifierTests: XCTestCase {
    private let leftOption = CGEventFlags.maskAlternate.rawValue | UInt64(NX_DEVICELALTKEYMASK)
    private let rightOption = CGEventFlags.maskAlternate.rawValue | UInt64(NX_DEVICERALTKEYMASK)
    private let control = CGEventFlags.maskControl.rawValue
    private let command = CGEventFlags.maskCommand.rawValue
    private let shift = CGEventFlags.maskShift.rawValue

    func testNoModifierHeldIsNeverDetected() {
        XCTAssertFalse(ModifierChord.off.isHeld(inRawFlags: leftOption))
        for modifier in ModifierChord.allCases {
            XCTAssertFalse(modifier.isHeld(inRawFlags: 0), "\(modifier) should not be held with no flags")
        }
    }

    func testSingleModifierMatchesEitherSideIndependentFlag() {
        XCTAssertTrue(ModifierChord.option.isHeld(inRawFlags: leftOption))
        XCTAssertTrue(ModifierChord.option.isHeld(inRawFlags: rightOption))
        XCTAssertTrue(ModifierChord.control.isHeld(inRawFlags: control))
        XCTAssertTrue(ModifierChord.command.isHeld(inRawFlags: command))
        XCTAssertTrue(ModifierChord.shift.isHeld(inRawFlags: shift))
    }

    func testComboRequiresAllMembers() {
        let combo = ModifierChord.controlOptionCommand
        XCTAssertFalse(combo.isHeld(inRawFlags: control | leftOption))
        XCTAssertFalse(combo.isHeld(inRawFlags: control | command))
        XCTAssertFalse(combo.isHeld(inRawFlags: leftOption | command))
        XCTAssertTrue(combo.isHeld(inRawFlags: control | leftOption | command))
    }

    func testSupersetModifiersRemainHeld() {
        XCTAssertTrue(
            ModifierChord.controlOptionCommand.isHeld(inRawFlags: control | leftOption | command | shift)
        )
        XCTAssertTrue(ModifierChord.option.isHeld(inRawFlags: leftOption | shift))
    }
}
