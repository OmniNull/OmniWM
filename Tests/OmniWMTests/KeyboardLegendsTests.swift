// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class KeyboardLegendsTests: XCTestCase {
    private func layout(_ name: String, modifiers: Int = 0) throws -> [UInt16: UInt16] {
        let filter = [kTISPropertyInputSourceID: "com.apple.keylayout.\(name)"] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        return try KeyboardLayoutKeyCode.charactersByKeyCode(
            of: XCTUnwrap(sources?.first, name), modifiers: UInt32(modifiers)
        )
    }

    private func legends(_ name: String) throws -> KeyboardLegends {
        try KeyboardLegends(layout(name))
    }

    private func using(_ legends: KeyboardLegends, _ test: () throws -> Void) rethrows {
        let kept = KeyboardLegends.now
        defer { KeyboardLegends.use(kept) }
        KeyboardLegends.use(legends)
        try test()
    }

    func testLettersSitWhereTheKeyboardPrintsThem() throws {
        let german = try legends("German"), french = try legends("French")
        for (legends, standard, place) in [
            (german, kVK_ANSI_Z, kVK_ANSI_Y), (german, kVK_ANSI_Y, kVK_ANSI_Z), (german, kVK_ANSI_W, kVK_ANSI_W),
            (french, kVK_ANSI_Z, kVK_ANSI_W), (french, kVK_ANSI_W, kVK_ANSI_Z),
            (french, kVK_ANSI_M, kVK_ANSI_Semicolon)
        ] {
            XCTAssertEqual(legends.letters?.code(ofLetterAt: UInt32(standard)), UInt32(place))
        }
        for name in ["US", "British", "Spanish-ISO", "Russian", "Greek", "Hebrew"] {
            XCTAssertNil(try legends(name).letters, name)
        }
    }

    func testAKeyShowsWhatIsPrintedOnIt() throws {
        let german = try legends("German"), french = try legends("French")
        XCTAssertEqual(german.label(of: UInt32(kVK_ANSI_Y)), "Z")
        XCTAssertEqual(german.label(of: UInt32(kVK_ANSI_Minus)), "ß")
        XCTAssertEqual(french.label(of: UInt32(kVK_ANSI_Q)), "A")
        for legends in [german, french] {
            for code in ActionCatalog.digitCodes + [kVK_Return, kVK_Tab, kVK_LeftArrow, kVK_Space].map(UInt32.init) {
                XCTAssertNil(legends.label(of: code))
            }
        }
        XCTAssertNil(try legends("Russian").label(of: UInt32(kVK_ANSI_Z)))
    }

    func testCapsUseWordsForKeysWithoutALetter() throws {
        let hold = UInt32(controlKey | optionKey)
        for (code, cap) in [
            (kVK_ANSI_P, "P"), (kVK_LeftArrow, "←"), (kVK_ANSI_Equal, "="), (kVK_ANSI_Grave, "`"),
            (kVK_Return, "Return"), (kVK_Tab, "Tab"), (kVK_ANSI_KeypadMinus, "Keypad Minus"), (kVK_F5, "F5")
        ] {
            XCTAssertEqual(KeyBinding(keyCode: UInt32(code), modifiers: hold).caps, ["Control", "Option", cap])
        }
        try using(legends("Swedish-Pro")) {
            XCTAssertEqual(
                HotkeySet().trigger(for: "resizeContainerPrimarySpan.shrink").caps, ["Control", "Option", "+"]
            )
        }
    }

    func testTheFileNamesTheKeyOfEveryLetter() throws {
        for (name, keys) in [("German", "ABCDEFGHIJKLMNOPQRSTUVWXZY"), ("French", "QBCDEFGHIJKL;NOPARSTUVZXYW")] {
            let letters = try XCTUnwrap(legends(name).letters)
            let data = try JSONEncoder().encode(letters)
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: data), keys)
            XCTAssertEqual(try JSONDecoder().decode(KeyboardLetters.self, from: data), letters)
        }
        let standard = KeyboardLetters.alphabet.joined()
        for wrong in [
            "",
            String(standard.dropLast()),
            standard.replacing("Z", with: "A"),
            standard.replacing("Z", with: "1"),
            standard.replacing("Z", with: "↩")
        ] {
            XCTAssertThrowsError(
                try JSONDecoder().decode(KeyboardLetters.self, from: JSONEncoder().encode(wrong)),
                wrong
            )
        }
    }

    func testEveryAppleKeyboardGetsADifferentKeyForEveryShortcut() throws {
        let filter = [kTISPropertyInputSourceType: kTISTypeKeyboardLayout as Any] as CFDictionary
        let sources = try XCTUnwrap(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        XCTAssertFalse(sources.isEmpty)
        for source in sources {
            let legends = KeyboardLegends(KeyboardLayoutKeyCode.charactersByKeyCode(of: source))
            for directions in HotkeySet.Directions.allCases {
                let set = HotkeySet(directions: directions).printed(on: legends)
                let chords = HotkeyBindingRegistry.defaults().compactMap { set.trigger(for: $0.id).chordBinding }
                XCTAssertEqual(Set(chords).count, chords.count)
            }
        }
    }

    func testASetIsStillASetOnAnotherKeyboard() throws {
        let hyper = try XCTUnwrap(HyperKeyModifiers(carbonMask: KeySymbolMapper.hyperModifiers))
        defer { KeySymbolMapper.setHyperKeyModifiers(hyper) }
        let german = try legends("German"), french = try legends("French"), american = KeyboardLegends()
        for (before, now) in [(american, german), (german, american), (french, german)] {
            let set = HotkeySet().printed(on: before)
            let next = HotkeySet(directions: .vim, hold: .option).printed(on: now)
            let rows = HotkeyBindingRegistry.defaults(in: set)
            XCTAssertNotEqual(rows, HotkeyBindingRegistry.defaults(in: set.printed(on: now)))
            try using(now) {
                var held = rows
                KeySymbolMapper.setHyperKeyModifiers(.default)
                for flags in [controlKey | optionKey | shiftKey, controlKey | optionKey] {
                    held = try HotkeyBindingRegistry.retargetingHyperChords(
                        held, in: set, to: XCTUnwrap(HyperKeyModifiers(carbonMask: UInt32(flags)))
                    )
                }
                XCTAssertEqual(held, rows)

                let change = HotkeySetChange(rows, from: set, to: next)
                XCTAssertEqual(change.rows.filter(\.isOwn).map(\.id), [])
                XCTAssertEqual(change.changed, HotkeyBindingRegistry.defaults(in: next))
            }
        }
    }

    func testAnOwnKeyThatFitsAnotherKeyboardStaysAnOwnKey() throws {
        let german = try legends("German"), set = HotkeySet()
        var rows = HotkeyBindingRegistry.defaults(in: set)
        let undo = try XCTUnwrap(rows.firstIndex { $0.id == "undo" })
        rows[undo].binding = set.printed(on: german).trigger(for: "undo")

        let change = HotkeySetChange(rows, from: set, to: HotkeySet(directions: .vim).printed(on: german))

        XCTAssertEqual(change.rows.filter(\.isOwn).map(\.id), ["undo"])
        XCTAssertEqual(change.changed[undo].binding, rows[undo].binding)
    }

    func testSetupAndResetUseTheKeyboardInFrontOfYou() throws {
        let german = try legends("German"), french = try legends("French")
        var settings = SettingsExport.newSetup()
        XCTAssertEqual(settings.hotkeySet, HotkeySet())
        for legends in [german, french] {
            using(legends) {
                XCTAssertEqual(SettingsExport.newSetup().hotkeySet, HotkeySet().printed(on: legends))
                let chosen = WelcomeShortcuts(set: HotkeySet(directions: .vim))
                chosen.apply(to: &settings)
                XCTAssertEqual(settings.hotkeySet, chosen.set.printed(on: legends))
                XCTAssertEqual(
                    settings.hotkeyBindings, HotkeyBindingRegistry.defaults(in: chosen.set.printed(on: legends))
                )
            }
        }
        let fixture = SettingsControlFixture(prefix: "LettersReset")
        defer { fixture.close() }
        let store = fixture.settings
        XCTAssertNil(store.hotkeySet?.letters)
        using(german) { store.resetHotkeysToDefaults() }
        XCTAssertEqual(store.hotkeySet, HotkeySet().printed(on: german))
        XCTAssertEqual(
            store.hotkeyBindings.first { $0.id == "undo" }?.binding.humanReadableString, "Control+Option+Y"
        )
    }

    func testOptionAloneNamesTheSignsItTakes() throws {
        let option = HotkeySet(directions: .vim, hold: .option)
        func lost(_ name: String, _ set: HotkeySet) throws -> [String] {
            let typed = try Dictionary(uniqueKeysWithValues: [0, shiftKey, optionKey, optionKey | shiftKey].map {
                try (UInt32($0), layout(name, modifiers: $0))
            })
            return try set.printed(on: legends(name)).lostSigns { typed[$0] ?? [:] }
        }

        XCTAssertEqual(try lost("German", option), ["@", "[", "\\", "]", "{", "|", "}"])
        XCTAssertEqual(try lost("Spanish-ISO", option), ["#", "@", "|"])
        XCTAssertEqual(try lost("US", option), [])
        XCTAssertEqual(try lost("German", HotkeySet()), [])
    }
}
