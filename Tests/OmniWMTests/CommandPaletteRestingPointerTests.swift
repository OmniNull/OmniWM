// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteRestingPointerTests: XCTestCase {
    private func unselectedRow(
        _ palette: CommandPaletteController
    ) throws -> (id: String, selection: CommandPaletteSelectionID) {
        let data = palette.shellData(size: CGSize(
            width: CommandPalettePanel.width,
            height: 4 * CommandPalettePanel.expandedHeight
        ))
        let row = try XCTUnwrap(data.rows.first {
            palette.shellSelection(for: $0.id).map { selection in selection != palette.selectedItemID } == true
        })
        return (row.id, try XCTUnwrap(palette.shellSelection(for: row.id)))
    }

    func testPointerAwayFromThePaletteStaysVisible() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }

        _ = try fixture.show()

        XCTAssertEqual(fixture.pointer.hideRequests, 0)
    }

    func testPointerRestingOverThePaletteHidesUntilItMoves() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        let pointer = fixture.pointer

        let panel = try fixture.show()
        XCTAssertEqual(pointer.hideRequests, 0)

        fixture.palette.toggle(wmController: fixture.controller)
        pointer.rest(over: panel)
        _ = try fixture.show()

        XCTAssertEqual(pointer.hideRequests, 1)
    }

    func testARestingPointerDoesNotMoveTheSelectionUntilItMoves() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        let palette = fixture.palette

        _ = try fixture.show()
        let row = try unselectedRow(palette)
        palette.performShellCommand("highlight " + row.id)
        XCTAssertNotEqual(palette.selectedItemID, row.selection)

        fixture.pointer.move()
        palette.performShellCommand("highlight " + row.id)

        XCTAssertEqual(palette.selectedItemID, row.selection)
    }

    func testEachOpeningWaitsForItsOwnPointerMove() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        let palette = fixture.palette

        _ = try fixture.show()
        fixture.pointer.move()
        let first = try unselectedRow(palette)
        palette.performShellCommand("highlight " + first.id)
        XCTAssertEqual(palette.selectedItemID, first.selection)

        fixture.palette.toggle(wmController: fixture.controller)
        _ = try fixture.show()
        let second = try unselectedRow(palette)
        palette.performShellCommand("highlight " + second.id)

        XCTAssertNotEqual(palette.selectedItemID, second.selection)
    }
}
