// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class AppRulePassThroughEditorTests: XCTestCase {
    func testAddSaveReopenAndRemovePassThroughShortcuts() throws {
        let bundle = "com.example.Editor"
        let chords = ["Option+H", "Shift+F18", "Hyper+J", "Left Option+L"]
        let bindings = try chords.map { try XCTUnwrap(KeySymbolMapper.fromHumanReadable($0)) }

        var settings = SettingsExport.defaults()
        let initial = try SettingsLuauDocument.initialSource(settings)
        var draft = AppRuleDraft(bundleId: bundle)
        XCTAssertFalse(draft.makeRule().hasEffect)

        for binding in bindings {
            XCTAssertTrue(draft.addPassThroughShortcut(.chord(binding)))
        }
        XCTAssertTrue(draft.isValid)
        XCTAssertTrue(draft.makeRule().hasEffect)
        XCTAssertFalse(draft.makeRule().hasWindowManagementEffect)

        let saved = draft.makeRule()
        settings.appRules = [saved]
        let source = try SettingsLuauFixture.editing(initial, to: settings)
        let loaded = try XCTUnwrap(SettingsLuauFixture.decode(source).appRules.first)
        XCTAssertEqual(loaded, saved)

        draft = AppRuleDraft(rule: loaded)
        XCTAssertEqual(draft.passThroughShortcuts, chords)
        XCTAssertEqual(draft.makeRule(), loaded)

        draft.removePassThroughShortcut(at: chords.startIndex)
        XCTAssertEqual(draft.passThroughShortcuts, Array(chords.dropFirst()))
        XCTAssertNotEqual(draft.makeRule(), loaded)
        XCTAssertTrue(draft.isValid)

        for _ in chords.dropFirst() {
            draft.removePassThroughShortcut(at: chords.startIndex)
        }
        XCTAssertTrue(draft.passThroughShortcuts.isEmpty)
        XCTAssertFalse(draft.isValid)
        XCTAssertFalse(draft.makeRule().hasEffect)

        draft.layoutAction = .tile
        XCTAssertTrue(draft.isValid)
        let cleared = draft.makeRule()
        settings.appRules = [cleared]
        let edited = try SettingsLuauFixture.editing(source, to: settings)
        XCTAssertFalse(String(decoding: edited, as: UTF8.self).contains("passThrough"))
        let reopened = try XCTUnwrap(SettingsLuauFixture.decode(edited).appRules.first)
        XCTAssertEqual(reopened.id, saved.id)
        XCTAssertEqual(reopened.passThrough, .unspecified)
        XCTAssertTrue(AppRuleDraft(rule: reopened).passThroughShortcuts.isEmpty)
    }

    func testRecorderRejectsAssignmentsOutsideTheRuleLimitOrChordSyntax() throws {
        let chord = "Option+H"
        let binding = try XCTUnwrap(KeySymbolMapper.fromHumanReadable(chord))
        var draft = AppRuleDraft(bundleId: "com.example.Editor")
        XCTAssertFalse(draft.addPassThroughShortcut(.unassigned))
        let unsupported = KeyBinding(keyCode: KeyBinding.unassigned.keyCode - 1, modifiers: 0)
        XCTAssertFalse(draft.addPassThroughShortcut(.chord(unsupported)))

        let limit = AppRuleShortcutPassThrough.maximumCount
        for _ in 0 ..< limit {
            XCTAssertTrue(draft.addPassThroughShortcut(.chord(binding)))
        }
        XCTAssertFalse(draft.canAddPassThroughShortcut)
        XCTAssertFalse(draft.addPassThroughShortcut(.chord(binding)))
        XCTAssertEqual(draft.passThroughShortcuts, Array(repeating: chord, count: limit))
    }

    func testKeyboardOnlyRecorderSkipsMouseButtonsAndCapturesAKeyboardChord() throws {
        let recorder = KeyRecorderNSView()
        recorder.allowsBareKeys = true
        recorder.allowsMouseButtons = false
        var captured: [HotkeyTrigger] = []
        var cancelled = false
        recorder.onCapture = { captured.append($0) }
        recorder.onCancel = { cancelled = true }

        let mouseDown = try XCTUnwrap(CGEvent(
            mouseEventSource: nil,
            mouseType: .otherMouseDown,
            mouseCursorPosition: .zero,
            mouseButton: .center
        ))
        mouseDown.setIntegerValueField(.mouseEventButtonNumber, value: MouseButtonBinding.supportedButtons.lowerBound)
        recorder.otherMouseDown(with: try XCTUnwrap(NSEvent(cgEvent: mouseDown)))
        XCTAssertTrue(captured.isEmpty)

        let bindings = try ["H", "Option+H", "Hyper+H"].map {
            try XCTUnwrap(KeySymbolMapper.fromHumanReadable($0))
        }
        for binding in bindings {
            XCTAssertTrue(recorder.performKeyEquivalent(with: try keyDown(binding)))
        }
        XCTAssertEqual(captured, bindings.map(HotkeyTrigger.chord))

        let escape = try XCTUnwrap(KeySymbolMapper.fromHumanReadable("Escape"))
        XCTAssertTrue(recorder.performKeyEquivalent(with: try keyDown(escape)))
        XCTAssertTrue(cancelled)
        XCTAssertEqual(captured, bindings.map(HotkeyTrigger.chord))
    }

    private func keyDown(_ binding: KeyBinding) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(
            keyboardEventSource: nil,
            virtualKey: CGKeyCode(binding.keyCode),
            keyDown: true
        ))
        event.flags = CGEventFlags(rawValue: ModifierFlagMask.independentFlags(carbon: binding.modifiers))
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }
}
