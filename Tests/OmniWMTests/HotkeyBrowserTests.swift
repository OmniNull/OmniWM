// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class HotkeyBrowserTests: XCTestCase {
    func testToolbarCommandsSelectTheSameRowIncludingLayoutHistory() {
        let bindings = HotkeyBindingRegistry.defaults()
        let index = HotkeyIndex(bindings)
        for row in bindings {
            let route = SettingsRoute(section: .hotkeys, itemID: row.id)
            XCTAssertEqual(HotkeyPane.destination(route, index: index), .command(row.id))
        }
        for key in [
            SettingsControlKey.shortcuts, .hyperTrigger, .hyperModifiers, .pauseTimeout, .pausePaste, .explainSecure
        ] {
            XCTAssertNotNil(HotkeyPane.destination(key.route(), index: index))
        }
        XCTAssertEqual(HotkeyPane.destination(SettingsControlKey.capsLockTap.route(), index: index), .hyper)
    }

    func testFindingKeysLeavesBindingsAloneAndIncludesLocalAliases() throws {
        let local = try XCTUnwrap(HotkeyBindingRegistry.defaults().first { $0.command == .paletteShortcut(.reveal) })
        let next = try XCTUnwrap(HotkeyBindingRegistry.defaults().first { $0.command == .focus(.right) })
        let free = HotkeyBinding(id: "move.right", command: .move(.right), trigger: .unassigned)
        let rows = [next, local, free]
        let presentation = PresentationShortcuts.defaults
        let index = HotkeyIndex(rows, presentation: presentation) { row in row.id == next.id }
        func ids(_ filter: HotkeyFilter) -> [String] {
            index.matching(filter).flatMap(\.indices).map { index.entries[$0].binding.id }
        }
        let alias = try XCTUnwrap(presentation.chords(for: local.command).last)
        XCTAssertEqual(ids(.init(chord: .chord(alias))), [local.id])
        XCTAssertEqual(ids(.init(chord: next.binding)), [next.id])
        XCTAssertEqual(ids(.init(assignment: .free)), [free.id])
        XCTAssertEqual(ids(.init(paused: true)), [next.id])
        XCTAssertEqual(ids(.init(text: next.command.displayName)), [next.id])
        XCTAssertEqual(index.entries.map(\.binding), rows)
    }

    func testOneCommandStandsForItsDoublesUntilTheyHaveAKey() throws {
        let double = try XCTUnwrap(ActionCatalog.spec(for: "resizeFocusedWindow.grow"))
        let shared = try XCTUnwrap(ActionCatalog.spec(for: XCTUnwrap(double.command.sharedForm)))
        var rows = HotkeyBindingRegistry.defaults()
        func ids(_ filter: HotkeyFilter = .init()) -> Set<String> {
            let index = HotkeyIndex(rows)
            return Set(index.matching(filter).flatMap(\.indices).map { index.entries[$0].binding.id })
        }
        for filter in [HotkeyFilter(), .init(text: shared.title), .init(assignment: .free)] {
            XCTAssertFalse(ids(filter).contains(double.id))
        }
        XCTAssertTrue(ids().contains(shared.id))
        XCTAssertEqual(ids(.init(text: double.title)), [shared.id, double.id])
        let row = try XCTUnwrap(rows.firstIndex { $0.id == double.id })
        rows[row].binding = .chord(KeyBinding(
            keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(controlKey | optionKey)
        ))
        XCTAssertTrue(ids().contains(double.id))
    }

    func testChangingHyperAndResetRestoreTheAffectedBindingsTogether() throws {
        let fixture = SettingsControlFixture(prefix: "HyperSettings")
        defer { fixture.close() }
        let context = fixture.context().control(.hyperModifiers)
        let settings = context.settings
        let command = try XCTUnwrap(settings.hotkeyBindings.first { $0.command == .focus(.right) })
        let key = try XCTUnwrap(KeySymbolMapper.fromHumanReadable("Hyper+Minus"))
        settings.updateBinding(for: command.id, newBinding: key)
        let initial = settings.hotkeyBindings
        let modifiers = settings.hyperKeyModifiers
        let next = try XCTUnwrap(modifiers.setting(UInt32(shiftKey), included: false))
        context.choose(next, in: context.hyperModifiers)
        let changed = settings.hotkeyBindings
        XCTAssertNotEqual(changed, initial)
        XCTAssertEqual(settings.hyperKeyModifiers, next)
        context.resetShortcuts()
        XCTAssertEqual(settings.hyperKeyModifiers, SettingsStore.defaultExport.hyperKeyModifiers)
        context.undo.undo()
        XCTAssertEqual(settings.hotkeyBindings, changed)
        XCTAssertEqual(settings.hyperKeyModifiers, next)
        context.undo.undo()
        XCTAssertEqual(settings.hotkeyBindings, initial)
        XCTAssertEqual(settings.hyperKeyModifiers, modifiers)
    }

    func testReplacingAnOutdatedConflictDoesNotClearAnotherCommand() throws {
        let fixture = SettingsControlFixture(prefix: "ChangedConflict")
        defer { fixture.close() }
        let settings = fixture.settings
        let target = try XCTUnwrap(settings.hotkeyBindings.first { $0.command == .focus(.right) })
        let taken = try XCTUnwrap(settings.hotkeyBindings.first { $0.command == .focus(.left) })
        let other = try XCTUnwrap(settings.hotkeyBindings.first { $0.command == .focus(.up) })
        let recorder = SettingsShortcutRecorder(id: target.id, context: fixture.context())
        recorder.capture(taken.binding)
        let pending = try XCTUnwrap(recorder.conflict)
        settings.clearBinding(for: taken.id)
        settings.updateTrigger(for: other.id, newTrigger: taken.binding)
        let outside = settings.hotkeyBindings
        recorder.replaceConflict(pending)
        XCTAssertNotNil(recorder.rejection)
        XCTAssertEqual(settings.hotkeyBindings, outside)
        XCTAssertNil(fixture.undo.current)
    }
}
