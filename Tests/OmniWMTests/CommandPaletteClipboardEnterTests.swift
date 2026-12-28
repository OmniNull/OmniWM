// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteClipboardEnterTests: XCTestCase {
    func testPasteOnEnterSwapsOnlyTheKeyboardTriggersOfClipboardRows() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        let manager = fixture.controller.workspaceManager
        let workspaceId = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        _ = manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(92_200), windowId: 92_201),
            pid: 92_200,
            windowId: 92_201,
            to: workspaceId
        )
        _ = try fixture.show()
        let itemID = try XCTUnwrap(fixture.palette.filteredClipboardItems.first?.id)
        fixture.palette.selectedItemID = .clipboard(itemID)

        XCTAssertFalse(fixture.controller.settings.commandPalette.clipboardPasteOnEnter)
        XCTAssertEqual(fixture.palette.keyboardSelectionTrigger(for: .primary), .primary)
        XCTAssertEqual(fixture.palette.keyboardSelectionTrigger(for: .alternate), .alternate)

        fixture.controller.settings.commandPalette.clipboardPasteOnEnter = true
        XCTAssertEqual(fixture.palette.keyboardSelectionTrigger(for: .primary), .alternate)
        XCTAssertEqual(fixture.palette.keyboardSelectionTrigger(for: .alternate), .primary)
        XCTAssertEqual(fixture.palette.keyboardSelectionTrigger(for: .reveal), .reveal)

        fixture.palette.selectMode(.windows)
        let token = try XCTUnwrap(fixture.palette.filteredWindowItems.first?.id)
        fixture.palette.selectedItemID = .window(token)

        XCTAssertEqual(fixture.palette.keyboardSelectionTrigger(for: .primary), .primary)
        XCTAssertEqual(fixture.palette.keyboardSelectionTrigger(for: .alternate), .alternate)
    }

    func testPasteOnEnterPastesOnReturnAndCopiesOnShiftReturn() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.clipboardPasteOnEnter = true
        _ = try fixture.show()
        let itemID = try XCTUnwrap(fixture.palette.filteredClipboardItems.first?.id)
        fixture.palette.selectedItemID = .clipboard(itemID)
        let palette = fixture.palette

        XCTAssertTrue(isPaste(palette.resolvedSelectionAction(for: palette.keyboardSelectionTrigger(for: .primary))))
        XCTAssertTrue(isCopy(palette.resolvedSelectionAction(for: palette.keyboardSelectionTrigger(for: .alternate))))
        XCTAssertTrue(isCopy(palette.resolvedSelectionAction(for: .primary)), "A row click still copies")
        XCTAssertTrue(isPaste(palette.resolvedSelectionAction(for: .alternate)), "The Paste button still pastes")
    }

    private func isCopy(_ action: CommandPaletteActionExecutor.Action?) -> Bool {
        if case .copyClipboard? = action { true } else { false }
    }

    private func isPaste(_ action: CommandPaletteActionExecutor.Action?) -> Bool {
        if case .pasteClipboard? = action { true } else { false }
    }
}
