// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

final class PaletteShortcutsTests: XCTestCase {
    private let defaults = HotkeyBindingRegistry.defaults()

    private func spec(_ command: HotkeyCommand) throws -> ActionSpec {
        try XCTUnwrap(ActionCatalog.spec(for: command))
    }

    private func action(
        for chord: KeyBinding, in shortcuts: PresentationShortcuts = .defaults, mode: CommandPaletteMode?
    ) -> PaletteShortcut? {
        shortcuts.paletteAction(
            keyCode: UInt16(chord.keyCode),
            modifiers: NSEvent
                .ModifierFlags(rawValue: UInt(ModifierFlagMask.independentFlags(carbon: chord.modifiers))),
            mode: mode
        )
    }

    func testModeAndUnifiedTopHitDefaultsShareChordsAcrossContexts() throws {
        let picker = PaletteShortcut.mode(try XCTUnwrap(CommandPaletteMode.allCases.first))
        let hit = PaletteShortcut.topHit(try XCTUnwrap((0 ..< UnifiedSearch.topHitLimit).first))
        let pickerChords = PresentationShortcuts.defaults.chords(for: .paletteShortcut(picker))
        let hitChords = PresentationShortcuts.defaults.chords(for: .paletteShortcut(hit))
        XCTAssertEqual(pickerChords, hitChords)
        XCTAssertEqual(pickerChords.first, try spec(.paletteShortcut(picker)).defaultBinding)
        XCTAssertTrue(pickerChords.contains { $0.keyCode == UInt32(kVK_ANSI_Keypad1) })
        for chord in pickerChords {
            XCTAssertEqual(action(for: chord, mode: .files), picker)
            XCTAssertEqual(action(for: chord, mode: nil), hit)
        }
    }

    func testShippedLetterShortcutsFollowTypedLettersButExplicitChordsStayPhysical() throws {
        let typedBy: [(PaletteShortcut, Unicode.Scalar, Int, CommandPaletteMode)] = [
            (.togglePreview, "y", kVK_ANSI_Z, .files), (.reveal, "r", kVK_ANSI_X, .applications),
            (.applicationActions, "k", kVK_ANSI_V, .applications),
            (.nextResult, "n", kVK_ANSI_F, .windows), (.previousResult, "p", kVK_ANSI_G, .windows)
        ]
        for (shortcut, letter, movedKey, mode) in typedBy {
            let command = HotkeyCommand.paletteShortcut(shortcut)
            let definition = try spec(command)
            let original = definition.defaultBinding
            let moved = KeyBinding(keyCode: UInt32(movedKey), modifiers: original.modifiers)
            let layout = [
                UInt16(movedKey): KeyboardLayoutKeyCode.letter(letter),
                UInt16(original.keyCode): KeyboardLayoutKeyCode.letter("a")
            ]
            let resolved = PresentationShortcuts(bindings: defaults, layout: layout)
            XCTAssertEqual(action(for: moved, in: resolved, mode: mode), shortcut)
            XCTAssertNil(action(for: original, in: resolved, mode: mode))
            XCTAssertTrue(resolved.paletteChords.contains(moved))
            XCTAssertEqual(resolved.paletteLabel(for: shortcut), original.displayString)
            XCTAssertEqual(action(for: original, mode: mode), shortcut)

            let bindings = defaults.map { row in
                row.command == command ? HotkeyBinding(id: row.id, command: command, binding: original) : row
            }
            let recorded = PresentationShortcuts(bindings: bindings, layout: layout)
            XCTAssertEqual(action(for: original, in: recorded, mode: mode), shortcut)
            XCTAssertNil(action(for: moved, in: recorded, mode: mode))
        }
    }

    func testApplicationActionsContextsAndConfiguration() throws {
        let command = HotkeyCommand.paletteShortcut(.applicationActions)
        let definition = try spec(command)
        let original = KeyBinding(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey))
        XCTAssertEqual(definition.id, "palette.applicationActions")
        XCTAssertEqual(definition.defaultBinding, original)
        XCTAssertEqual(PaletteShortcut.applicationActions.title, "Application Actions")

        let replacement = KeyBinding(keyCode: UInt32(kVK_F6), modifiers: UInt32(cmdKey))
        for trigger in [HotkeyTrigger.presentationDefault, .chord(replacement), .unassigned] {
            let bindings = defaults.map { row in
                row.command == command ? HotkeyBinding(id: row.id, command: command, trigger: trigger) : row
            }
            let shortcuts = PresentationShortcuts(bindings: bindings)
            let active = trigger == .presentationDefault ? original : replacement
            let expected: PaletteShortcut? = trigger.isUnassigned ? nil : .applicationActions
            XCTAssertEqual(action(for: active, in: shortcuts, mode: .applications), expected)
            XCTAssertEqual(action(for: active, in: shortcuts, mode: nil), expected)
            for mode in CommandPaletteMode.allCases where mode != .applications {
                XCTAssertNil(action(for: active, in: shortcuts, mode: mode))
            }
            if trigger != .presentationDefault {
                XCTAssertNil(action(for: original, in: shortcuts, mode: .applications))
                XCTAssertNil(action(for: original, in: shortcuts, mode: nil))
            }
        }
    }

    func testRebindingAndClearingRevealRemoveItsDefaultAliases() throws {
        let command = HotkeyCommand.paletteShortcut(.reveal)
        let definition = try spec(command)
        let replacement = KeyBinding(keyCode: UInt32(kVK_F6), modifiers: definition.defaultBinding.modifiers)
        let shipped = PresentationShortcuts.defaults.chords(for: command)
        for alias in [kVK_Return, kVK_ANSI_KeypadEnter] {
            XCTAssertTrue(shipped.contains { $0.keyCode == UInt32(alias) })
        }
        for trigger in [HotkeyTrigger.chord(replacement), .unassigned] {
            let bindings = defaults.map { row in
                row.command == command ? HotkeyBinding(id: row.id, command: command, trigger: trigger) : row
            }
            let shortcuts = PresentationShortcuts(bindings: bindings)
            for chord in shipped {
                XCTAssertNil(action(for: chord, in: shortcuts, mode: .applications))
                XCTAssertFalse(shortcuts.paletteChords.contains(chord))
            }
            XCTAssertEqual(
                action(for: replacement, in: shortcuts, mode: .applications),
                trigger.isUnassigned ? nil : .reveal
            )
        }
    }

    func testAmbiguousLocalChordIsInactiveAndReportsTheConflict() throws {
        let first = HotkeyCommand.paletteShortcut(.nextResult)
        let second = HotkeyCommand.paletteShortcut(.previousResult)
        let chord = try spec(first).defaultBinding
        let bindings = defaults.map { row in
            row.command == second ? HotkeyBinding(id: row.id, command: second, binding: chord) : row
        }
        let shortcuts = PresentationShortcuts(bindings: bindings)
        XCTAssertNil(action(for: chord, in: shortcuts, mode: .files))
        XCTAssertNil(action(for: chord, in: shortcuts, mode: nil))
        XCTAssertFalse(shortcuts.paletteChords.contains(chord))
        let other = try XCTUnwrap(bindings.first { $0.command == second })
        XCTAssertFalse(shortcuts.notes(for: other, globalBindings: []).isEmpty)
        XCTAssertEqual(
            PresentationShortcuts.overlappingLocals(
                for: other.binding,
                command: other.command,
                in: bindings,
                layout: [:]
            ).map(\.command),
            [first]
        )
    }

    func testGlobalAndLocalOverlapWarnsButNeverRegistersTheLocalAction() throws {
        let local = try spec(.paletteShortcut(.togglePreview))
        let chord = local.defaultBinding.settingSide(.right)
        let global = HotkeyBinding(id: "fixture.global", command: .focus(.right), binding: chord)
        let bindings = defaults.filter { $0.id == local.id } + [global]
        let plan = HotkeyCenter.registrationPlan(for: bindings)
        XCTAssertEqual(plan.sideSpecificRegistrations.map(\.command), [global.command])
        XCTAssertTrue(plan.registrations.isEmpty)
        XCTAssertNil(local.ipcCommandName)
        XCTAssertFalse(PresentationShortcuts.defaults.notes(for: global, globalBindings: []).isEmpty)
    }
}
