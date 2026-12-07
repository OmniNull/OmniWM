// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import SwiftUI
import XCTest

final class StatusMenuKeyboardPolicyTests: XCTestCase {
    func testPlainControlKeysAndShiftTabAreAccepted() {
        XCTAssertTrue(StatusMenuKeyboardPolicy.acceptsModifiers([]))
        XCTAssertTrue(StatusMenuKeyboardPolicy.acceptsModifiers([], allowingShift: true))
        XCTAssertTrue(StatusMenuKeyboardPolicy.acceptsModifiers(.shift, allowingShift: true))
        XCTAssertFalse(StatusMenuKeyboardPolicy.acceptsModifiers(.shift))
    }

    func testOnlyShortcutModifiersBlockMenuKeys() {
        let shortcutModifiers: EventModifiers = [.command, .control, .option, .shift]
        var bit = 1
        while bit <= EventModifiers.all.rawValue {
            let flag = EventModifiers(rawValue: bit)
            if EventModifiers.all.contains(flag) {
                XCTAssertEqual(
                    StatusMenuKeyboardPolicy.acceptsModifiers(flag), !shortcutModifiers.contains(flag), "flag \(bit)"
                )
            }
            bit <<= 1
        }
        let keyStateFlags = EventModifiers.all.subtracting(shortcutModifiers)
        XCTAssertTrue(StatusMenuKeyboardPolicy.acceptsModifiers(keyStateFlags))
        XCTAssertTrue(StatusMenuKeyboardPolicy.acceptsModifiers(keyStateFlags.union(.shift), allowingShift: true))
        XCTAssertFalse(StatusMenuKeyboardPolicy.acceptsModifiers(keyStateFlags.union(.command)))
    }

    func testModifiedShortcutsPassThroughForActionsAndTraversal() {
        let shortcuts: [EventModifiers] = [
            .command, .control, .option,
            [.command, .shift], [.control, .shift], [.option, .shift],
            [.command, .control, .option]
        ]
        for modifiers in shortcuts {
            XCTAssertFalse(StatusMenuKeyboardPolicy.acceptsModifiers(modifiers))
            XCTAssertFalse(StatusMenuKeyboardPolicy.acceptsModifiers(modifiers, allowingShift: true))
        }
    }
}
