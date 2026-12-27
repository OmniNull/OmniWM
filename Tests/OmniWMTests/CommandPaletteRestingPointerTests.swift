// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import XCTest

@MainActor
final class CommandPaletteRestingPointerTests: XCTestCase {
    private struct Row {
        let surface: ShellWidgetSurface
        let center: CGPoint
        let selection: CommandPaletteSelectionID
    }

    private func secondRow(_ fixture: CommandPaletteFocusFixture) throws -> Row {
        let palette = fixture.palette
        let shell = try XCTUnwrap(palette.presentation.shell)
        let item = try XCTUnwrap(palette.filteredClipboardItems.dropFirst().first)
        let id = palette.cachedShellRow(item).id
        let surface = shell.surface
        try awaitPaletteTree(shell) {
            shell.drawsPublishedList() && surface.layout.handle(forKey: id) != nil
        }
        let row = try XCTUnwrap(surface.layout.handle(forKey: id))
        let frame = CGRect(surface.layout.core.absoluteFrame(of: row))
        return Row(surface: surface, center: CGPoint(x: frame.midX, y: frame.midY), selection: .clipboard(item.id))
    }

    func testPointerAwayFromThePaletteStaysVisible() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.openExpanded = true
        let panel = try fixture.show()
        XCTAssertFalse(panel.frame.contains(fixture.pointer.location))
        XCTAssertEqual(fixture.pointer.hideRequests, 0)
    }

    func testPointerRestingOverThePaletteHidesUntilItMoves() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        let pointer = fixture.pointer
        let panel = try fixture.show()
        XCTAssertEqual(pointer.hideRequests, 0)
        pointer.rest(over: panel)
        fixture.palette.toggle(wmController: fixture.controller)
        _ = try fixture.show()
        XCTAssertEqual(pointer.hideRequests, 1)
        fixture.palette.expandResults()
        XCTAssertEqual(pointer.hideRequests, 1)
    }

    func testARestingPointerDoesNotMoveTheSelectionUntilItMoves() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        let panel = try fixture.show()
        let collapsed = panel.frame
        fixture.palette.expandResults()
        let row = try secondRow(fixture)
        let location = panel.convertPoint(toScreen: row.surface.view.convert(row.center, to: nil))
        XCTAssertFalse(collapsed.contains(location))
        XCTAssertTrue(panel.frame.contains(location))
        fixture.palette.toggle(wmController: fixture.controller)

        let next = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { next.cleanup() }
        next.pointer.location = location
        next.controller.settings.commandPalette.openExpanded = true
        let expanded = try next.show()
        let shell = try XCTUnwrap(next.palette.presentation.shell)
        let item = try XCTUnwrap(next.palette.filteredClipboardItems.dropFirst().first)
        XCTAssertNil(shell.surface.layout.handle(forKey: next.palette.cachedShellRow(item).id))
        shell.surface.hover(at: row.center, screenLocation: location)
        let delivered = try secondRow(next)
        XCTAssertEqual(delivered.center, row.center)
        XCTAssertEqual(next.pointer.hideRequests, 1)
        XCTAssertNil(delivered.surface.hoverIntent)
        XCTAssertNil(delivered.surface.pointer)
        XCTAssertNotEqual(next.palette.selectedItemID, delivered.selection)
        let pixel = 1 / expanded.backingScaleFactor
        delivered.surface.hover(
            at: CGPoint(x: delivered.center.x + pixel, y: delivered.center.y),
            screenLocation: CGPoint(x: location.x + pixel, y: location.y)
        )
        XCTAssertEqual(next.palette.selectedItemID, delivered.selection)
    }

    func testALateHideReportKeepsARestingPointerFromSelecting() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        fixture.keepKeyboardFromOtherProcesses()
        fixture.controller.settings.commandPalette.openExpanded = true
        let panel = try fixture.show()
        let first = try secondRow(fixture)
        fixture.pointer.location = panel.convertPoint(toScreen: first.surface.view.convert(first.center, to: nil))
        fixture.palette.toggle(wmController: fixture.controller)
        _ = try fixture.show()
        let row = try secondRow(fixture)
        row.surface.setVisible(false)
        row.surface.setVisible(true)
        row.surface.hover(at: row.center, screenLocation: fixture.pointer.location)
        XCTAssertNotEqual(fixture.palette.selectedItemID, row.selection)
        let pixel = 1 / panel.backingScaleFactor
        row.surface.hover(
            at: CGPoint(x: row.center.x + pixel, y: row.center.y),
            screenLocation: CGPoint(x: fixture.pointer.location.x + pixel, y: fixture.pointer.location.y)
        )
        XCTAssertEqual(fixture.palette.selectedItemID, row.selection)
    }

    func testEachOpeningWaitsForItsOwnPointerMove() throws {
        let fixture = CommandPaletteFocusFixture(initialMode: .clipboard)
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.openExpanded = true
        let panel = try fixture.show()
        let first = try secondRow(fixture)
        first.surface.hover(at: first.center)
        XCTAssertEqual(fixture.palette.selectedItemID, first.selection)
        fixture.pointer.location = panel.convertPoint(toScreen: first.surface.view.convert(first.center, to: nil))
        fixture.palette.toggle(wmController: fixture.controller)
        _ = try fixture.show()
        let second = try secondRow(fixture)
        second.surface.hover(at: second.center, screenLocation: fixture.pointer.location)
        XCTAssertNil(second.surface.hoverIntent)
        XCTAssertNotEqual(fixture.palette.selectedItemID, second.selection)
        XCTAssertEqual(fixture.pointer.hideRequests, 1)
        fixture.palette.toggle(wmController: fixture.controller)
        XCTAssertNil(second.surface.restingPointer)
    }
}
