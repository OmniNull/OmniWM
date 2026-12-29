// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsToolParityTests: XCTestCase {
    private func fixture() -> SettingsControlFixture {
        let fixture = SettingsControlFixture(prefix: "SettingsTools")
        addTeardownBlock { @MainActor in fixture.close() }
        return fixture
    }

    func testChooseATerminalBeforeEnablingIt() throws {
        let fixture = fixture()
        let context = fixture.context()
        let quake = fixture.settings.quakeTerminal
        quake.enabled = false
        quake.provider = .ghostty
        let group = try XCTUnwrap(SettingsTool.terminal.groups.first)
        XCTAssertNil(group.toggle)
        XCTAssertTrue(group.keys.contains(.quakeProvider))
        XCTAssertTrue(context.isActive(.quakeProvider))
        XCTAssertFalse(context.isActive(.quakeWidth))
        guard case let .choice(provider, labels) = context.value(of: .quakeProvider) else {
            return XCTFail("Missing provider")
        }
        context.choose(try XCTUnwrap(labels.firstIndex(of: QuakeTerminalProvider.kitty.displayName)), in: provider)
        XCTAssertEqual(quake.provider, .kitty)
        XCTAssertFalse(quake.enabled)
        fixture.undo.undo()
        XCTAssertEqual(quake.provider, .ghostty)
        XCTAssertFalse(quake.enabled)
    }

    func testUndoOfKittyOpacityKeepsFootAndTheSelectedProgramIntact() {
        let fixture = fixture()
        let context = fixture.context()
        let quake = fixture.settings.quakeTerminal
        quake.provider = .kitty
        let original = QuakeOpacityOverride.defaultOverride
        quake.kitty.opacity = original
        guard case let .toggle(own) = context.value(of: .quakeOwnOpacity) else { return XCTFail("No switch") }
        context.choose(false, in: own)
        XCTAssertNil(quake.kitty.opacity)
        quake.provider = .foot
        let foot = quake.foot
        fixture.undo.undo()
        XCTAssertEqual(quake.kitty.opacity, original)
        XCTAssertEqual(quake.foot, foot)
        XCTAssertEqual(quake.provider, .foot)
    }

    func testResettingTheTerminalPositionCanBeUndone() {
        let fixture = fixture()
        let context = fixture.context()
        let frame = fixture.monitors[0].visibleFrame
        fixture.settings.quakeTerminalUseCustomFrame = true
        fixture.settings.quakeTerminalCustomFrame = frame
        context.resetTerminalPlacement()
        XCTAssertFalse(fixture.settings.quakeTerminalUseCustomFrame)
        XCTAssertNil(fixture.settings.quakeTerminalCustomFrame)
        fixture.undo.undo()
        XCTAssertTrue(fixture.settings.quakeTerminalUseCustomFrame)
        XCTAssertEqual(fixture.settings.quakeTerminalCustomFrame, frame)
    }

    func testPrepareSearchWhileOffAndUndoTheTwoChoicesIndependently() {
        let fixture = fixture()
        let kinds = SettingsPaletteKinds(context: fixture.context())
        let palette = fixture.settings.commandPalette
        palette.unifiedSearch = false
        palette.searchedModes = [.applications, .commands]
        let original = palette.export()
        kinds.setSearched(false, for: .commands)
        XCTAssertEqual(palette.searchedModes, [.applications])
        kinds.setEnabled(false, for: .commands)
        XCTAssertFalse(palette.isModeEnabled(.commands))
        kinds.setSearched(true, for: .commands)
        XCTAssertEqual(palette.searchedModes, [.applications])
        fixture.undo.undo()
        XCTAssertTrue(palette.isModeEnabled(.commands))
        XCTAssertEqual(palette.searchedModes, [.applications])
        fixture.undo.undo()
        XCTAssertEqual(palette.export(), original)
    }
}
