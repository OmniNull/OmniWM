// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteKeyboardLossTests: XCTestCase {
    private static let subtypeField: UInt32 = 64

    private func sessionGivesWindowsTheKeyboard() throws -> Bool {
        try !XCTUnwrap(LockScreenObserver.currentSessionScreenIsLocked())
    }

    private func deliverKeyboardLoss(at time: TimeInterval) throws {
        let record = try XCTUnwrap(CGEvent(source: nil))
        record.type = try XCTUnwrap(CGEventType(rawValue: UInt32(CommandPaletteController.processNotification)))
        record.timestamp = CGEventTimestamp(time * TimeInterval(NSEC_PER_SEC))
        record.setIntegerValueField(
            try XCTUnwrap(CGEventField(rawValue: Self.subtypeField)),
            value: Int64(CommandPaletteController.keyboardLoss)
        )
        NSApp.sendEvent(try XCTUnwrap(NSEvent(cgEvent: record)))
    }

    func testAKeyboardLossFromBeforeItOpenedLeavesThePaletteOpen() throws {
        let hasKeyboard = try sessionGivesWindowsTheKeyboard()
        let fixture = CommandPaletteFocusFixture(keepsKeyboard: false)
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let taken = ProcessInfo.processInfo.systemUptime
        fixture.palette.toggle(wmController: fixture.controller)
        XCTAssertFalse(fixture.palette.isVisible)

        let panel = try fixture.show()
        XCTAssertEqual(panel.isKeyWindow, hasKeyboard)
        try deliverKeyboardLoss(at: taken)
        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertEqual(panel.isKeyWindow, hasKeyboard)
    }

    func testAKeyboardLossFromBeforeAPromptEndedLeavesThePaletteOpen() throws {
        let hasKeyboard = try sessionGivesWindowsTheKeyboard()
        let fixture = CommandPaletteFocusFixture(keepsKeyboard: false)
        defer { fixture.cleanup() }
        let panel = try fixture.show()
        let asked = ProcessInfo.processInfo.systemUptime
        fixture.palette.restoreKeyWindowAfterModalPrompt()
        try deliverKeyboardLoss(at: asked)
        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertEqual(panel.isKeyWindow, hasKeyboard)
    }

    func testAKeyboardLossWhileItIsOpenClosesThePalette() throws {
        let hasKeyboard = try sessionGivesWindowsTheKeyboard()
        let fixture = CommandPaletteFocusFixture(keepsKeyboard: false)
        defer { fixture.cleanup() }
        let panel = try fixture.show()
        XCTAssertEqual(panel.isKeyWindow, hasKeyboard)
        try deliverKeyboardLoss(at: ProcessInfo.processInfo.systemUptime)
        XCTAssertEqual(fixture.palette.isVisible, !hasKeyboard)
        XCTAssertFalse(panel.isKeyWindow)
    }
}
