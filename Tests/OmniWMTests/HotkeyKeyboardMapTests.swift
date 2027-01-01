// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import XCTest

final class HotkeyKeyboardMapTests: XCTestCase {
    func testCurrentLayoutNamesTheKeyWithoutChangingItsCommand() {
        let position = UInt16(kVK_ANSI_Q)
        let french = [position: KeyboardLayoutKeyCode.letter("a")]
        let key = KeyBinding(keyCode: UInt32(position), modifiers: UInt32(optionKey))
        let command = HotkeyBinding(id: "focus.left", command: .focus(.left), binding: key)
        let layer = HotkeyKeyboardLayer(bindings: [command], modifiers: key.modifiers)

        let symbol = HotkeyKeyboardLayer.symbol(for: key.keyCode, layout: french)
        XCTAssertEqual(symbol, "A")
        XCTAssertTrue(HotkeyKeyboardLayer.description(for: command, symbol: symbol).hasPrefix("⌥A"))
        XCTAssertEqual(layer.commands[key.keyCode], [command])
        XCTAssertNil(layer.commands[UInt32(kVK_ANSI_A)])
    }

    func testPhysicalRowsIncludeAllArrowsAndNoRepeatedPositions() {
        let positions = HotkeyKeyboardLayer.rows.flatMap { $0 }
        XCTAssertEqual(positions.count, Set(positions).count)
        for arrow in [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow] {
            XCTAssertTrue(positions.contains(UInt32(arrow)))
        }
        let layout = [UInt16(kVK_Tab): KeyboardLayoutKeyCode.letter("\t")]
        XCTAssertEqual(HotkeyKeyboardLayer.symbol(for: UInt32(kVK_Tab), layout: layout), "⇥")
    }

    func testOnlyGlobalChordsWithExactlyTheseModifiersAppear() throws {
        let key = KeyBinding(keyCode: UInt32(kVK_RightArrow), modifiers: UInt32(optionKey))
        let shiftedKey = KeyBinding(keyCode: key.keyCode, modifiers: key.modifiers | UInt32(shiftKey))
        let mouse = try XCTUnwrap(MouseButtonBinding(
            button: MouseButtonBinding.supportedButtons.lowerBound, modifiers: key.modifiers
        ))
        let focus = HotkeyBinding(id: "focus.right", command: .focus(.right), binding: key)
        let move = HotkeyBinding(id: "move.right", command: .move(.right), binding: shiftedKey)
        let modeKey = KeyBinding(keyCode: UInt32(kVK_ANSI_M), modifiers: 0)
        let bindings = [
            focus, move,
            HotkeyBinding(id: "palette", command: .paletteShortcut(.reveal), binding: key),
            HotkeyBinding(id: "overview", command: .overviewShortcut(.nextDisplay), binding: key),
            HotkeyBinding(id: "mode", command: .openSettings, trigger: .unassigned, modeKey: modeKey),
            HotkeyBinding(id: "mouse", command: .openMenuAnywhere, trigger: .mouseButton(mouse))
        ]

        let option = HotkeyKeyboardLayer(bindings: bindings, modifiers: key.modifiers)
        let shifted = HotkeyKeyboardLayer(bindings: bindings, modifiers: shiftedKey.modifiers)
        XCTAssertEqual(option.commands, [key.keyCode: [focus]])
        XCTAssertEqual(shifted.commands, [key.keyCode: [move]])
        XCTAssertTrue(HotkeyKeyboardLayer(bindings: bindings, modifiers: modeKey.modifiers).commands.isEmpty)
    }

    func testBothSidesOfAnExtraKeyRemainSelectable() {
        let key = KeyBinding(keyCode: UInt32(kVK_F5), modifiers: HyperKeyModifiers.default.carbonMask)
        let left = HotkeyBinding(id: "focus.left", command: .focus(.left), binding: key.settingSide(.left))
        let right = HotkeyBinding(id: "focus.right", command: .focus(.right), binding: key.settingSide(.right))
        let bindings = [left, right]
        let layer = HotkeyKeyboardLayer(bindings: bindings, modifiers: key.modifiers)
        XCTAssertEqual(layer.otherKeys, [key.keyCode])
        XCTAssertEqual(layer.commands[key.keyCode], bindings)
        XCTAssertEqual(layer.count, bindings.count)
    }
}
