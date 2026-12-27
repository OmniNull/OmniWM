// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteKeyboardLossTests: XCTestCase {
    private static let subtypeField: UInt32 = 64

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
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let taken = ProcessInfo.processInfo.systemUptime
        fixture.palette.toggle(wmController: fixture.controller)
        XCTAssertFalse(fixture.palette.isVisible)

        let panel = try fixture.show()
        XCTAssertTrue(panel.isKeyWindow)
        try deliverKeyboardLoss(at: taken)
        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertTrue(panel.isKeyWindow)
    }

    func testAKeyboardLossFromBeforeAPromptEndedLeavesThePaletteOpen() throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let panel = try fixture.show()
        let asked = ProcessInfo.processInfo.systemUptime
        fixture.palette.restoreKeyWindowAfterModalPrompt()
        try deliverKeyboardLoss(at: asked)
        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertTrue(panel.isKeyWindow)
    }

    func testAKeyboardLossWhileItIsOpenClosesThePalette() throws {
        let fixture = CommandPaletteFocusFixture()
        defer { fixture.cleanup() }
        let panel = try fixture.show()
        XCTAssertTrue(panel.isKeyWindow)
        try deliverKeyboardLoss(at: ProcessInfo.processInfo.systemUptime)
        XCTAssertFalse(fixture.palette.isVisible)
        XCTAssertFalse(panel.isKeyWindow)
    }
}
