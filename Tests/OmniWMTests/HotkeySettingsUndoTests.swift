// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class HotkeySettingsUndoTests: XCTestCase {
    func testASetAndTheSwitchWorkAtOnceAndCanBeUndone() {
        let fixture = SettingsControlFixture(prefix: "ShortcutSet")
        defer { fixture.close() }
        let settings = fixture.settings, context = fixture.context(), set = HotkeySet(directions: .vim, hold: .option)
        settings.hotkeySet = nil
        settings.hotkeyBindings = settings.withDynamicHotkeys(HotkeyBindingRegistry.defaults())
        let before = settings.toExport()

        context.useShortcutSet(set)
        XCTAssertEqual(settings.hotkeySet, set)
        XCTAssertEqual(
            settings.hotkeyBindings, settings.withDynamicHotkeys(HotkeyBindingRegistry.defaults(in: set))
        )
        XCTAssertEqual(
            context.controller.hotkeys.configuration.bindings.first { $0.command == .focus(.left) }?.binding,
            set.trigger(for: "focus.left")
        )
        fixture.undo.undo()
        XCTAssertEqual(settings.toExport(), before)

        guard case let .toggle(shortcuts) = context.keyboard(.shortcuts) else { return XCTFail("No switch") }
        context.choose(false, in: shortcuts)
        XCTAssertFalse(settings.hotkeysEnabled)
        XCTAssertFalse(context.controller.desiredHotkeysEnabled)
        fixture.undo.undo()
        XCTAssertTrue(settings.hotkeysEnabled)
        XCTAssertTrue(context.controller.desiredHotkeysEnabled)
    }

    func testUndoCannotTakeBackAMouseButtonNowUsedByOverview() throws {
        let fixture = SettingsControlFixture(prefix: "ShortcutTakenByOverview")
        defer { fixture.close() }
        let settings = fixture.settings
        let button = try XCTUnwrap(SystemHyperTrigger.selectableMouseButtons.first)
        try settings.setSystemHyperTrigger(.mouseButton(button))
        let context = fixture.context().control(.hyperTrigger)
        let trigger = context.hotkeyConfiguration(field: .init(.generalSystemHyperTrigger)).map(\.trigger)
        context.choose(.none, in: trigger)
        XCTAssertNotNil(fixture.undo.current)
        try settings.setOverviewMouseButton(button)
        XCTAssertNil(fixture.undo.current)
        fixture.undo.undo()
        XCTAssertEqual(settings.systemHyperTrigger, .none)
        XCTAssertEqual(settings.overview.mouseButton, button)
        context.choose(.mouseButton(button), in: trigger)
        XCTAssertEqual(settings.systemHyperTrigger, .none)
    }

    func testUndoCannotRestoreACommandOnTheNewHyperButton() throws {
        let fixture = SettingsControlFixture(prefix: "ShortcutTakenByHyper")
        defer { fixture.close() }
        let settings = fixture.settings
        let command = try XCTUnwrap(settings.hotkeyBindings.first { $0.command == .focus(.right) })
        let button = try XCTUnwrap(SystemHyperTrigger.selectableMouseButtons.first)
        let mouse = try XCTUnwrap(MouseButtonBinding(button: button, modifiers: 0))
        settings.updateTrigger(for: command.id, newTrigger: .mouseButton(mouse))
        let recorder = SettingsShortcutRecorder(id: command.id, context: fixture.context())
        recorder.clear()
        XCTAssertNotNil(fixture.undo.current)
        try settings.setSystemHyperTrigger(.mouseButton(button))
        XCTAssertNil(fixture.undo.current)
        fixture.undo.undo()
        XCTAssertEqual(settings.systemHyperTrigger, .mouseButton(button))
        XCTAssertEqual(settings.hotkeyBindings.first { $0.id == command.id }?.binding, .unassigned)
    }
}
