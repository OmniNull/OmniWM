// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class MenuAnywhereNavigationTapTests: XCTestCase {
    private let next = KeyBinding(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey))
    private let previous = KeyBinding(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey))

    private func binding(_ action: PaletteShortcut, _ trigger: HotkeyTrigger) -> HotkeyBinding {
        HotkeyBinding(id: String(describing: action), command: .paletteShortcut(action), trigger: trigger)
    }

    private func key(_ code: Int, _ flags: CGEventFlags, type: CGEventType = .keyDown) throws -> CGEvent {
        let event = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: type == .keyDown)
        )
        event.flags = flags
        return event
    }

    func testResultChordsBecomeArrowKeysAndKeepRepeat() throws {
        let keys = MenuNavigationKeys(next: next, previous: previous)
        let cases = try [(key(kVK_ANSI_J, .maskControl), kVK_DownArrow), (key(kVK_ANSI_K, .maskControl), kVK_UpArrow)]
        var registration: (CGEventTapCallBack, UnsafeMutableRawPointer)?
        var delivered = 0
        keys.duringMenu(create: { _, _, _, _, callback, context in
            guard let context else { return nil }
            registration = (callback, context)
            return CFMachPortCreate(kCFAllocatorDefault, nil, nil, nil)
        }, present: {
            guard let (callback, context) = registration else { return XCTFail("Missing menu tap callback") }
            let unusedProxy = OpaquePointer(context)
            for (event, arrow) in cases {
                let repeating = Int64(1)
                event.setIntegerValueField(.keyboardEventAutorepeat, value: repeating)
                let result = callback(unusedProxy, event.type, event, context)
                XCTAssertTrue(result?.takeUnretainedValue() === event)
                XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), Int64(arrow))
                XCTAssertEqual(event.flags, [])
                XCTAssertEqual(event.getIntegerValueField(.keyboardEventAutorepeat), repeating)
                delivered += 1
            }
        })
        XCTAssertEqual(delivered, cases.count)
    }

    func testOtherKeysAndReleasesPassThrough() throws {
        let keys = MenuNavigationKeys(next: next)
        for event in try [
            key(kVK_ANSI_L, .maskControl), key(kVK_ANSI_J, .maskCommand), key(kVK_ANSI_J, []),
            key(kVK_ANSI_J, [.maskControl, .maskShift]), key(kVK_ANSI_J, .maskControl, type: .keyUp),
            key(kVK_ANSI_K, .maskControl), key(kVK_ANSI_P, .maskControl), key(kVK_UpArrow, []), key(kVK_Escape, [])
        ] {
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            keys.translate(event.type, event: event)
            XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), code)
            XCTAssertEqual(event.flags, flags)
        }
    }

    func testNativeUnassignedAndConflictingShortcutsSkipRegistration() throws {
        let defaults = HotkeyBindingRegistry.defaults()
        let layout = [UInt16(kVK_ANSI_J): UInt16(("n" as Unicode.Scalar).value)]
        let nativeNext = try XCTUnwrap(ActionCatalog.spec(for: .paletteShortcut(.nextResult))).defaultBinding
        let nativePrevious = try XCTUnwrap(ActionCatalog.spec(for: .paletteShortcut(.previousResult))).defaultBinding
        let shortcuts = [
            PresentationShortcuts.defaults,
            PresentationShortcuts(bindings: defaults, layout: layout),
            PresentationShortcuts(bindings: [
                binding(.nextResult, .chord(nativeNext)), binding(.previousResult, .chord(nativePrevious))
            ]),
            PresentationShortcuts(bindings: [binding(.nextResult, .unassigned), binding(.previousResult, .unassigned)]),
            PresentationShortcuts(bindings: [
                binding(.nextResult, .chord(next)),
                binding(.previousResult, .chord(next))
            ])
        ]
        var presentations = 0
        for shortcut in shortcuts {
            XCTAssertEqual(shortcut.menuNavigation, MenuNavigationKeys())
            shortcut.menuNavigation.duringMenu(create: { _, _, _, _, _, _ in
                XCTFail("Native menu navigation should not install a tap")
                return nil
            }, present: { presentations += 1 })
        }
        XCTAssertEqual(presentations, shortcuts.count)
    }

    func testRecordedKeysFollowPhysicalPositionsAcrossLayoutChanges() throws {
        let controlN = try XCTUnwrap(ActionCatalog.spec(for: .paletteShortcut(.nextResult))).defaultBinding
        let controlP = try XCTUnwrap(ActionCatalog.spec(for: .paletteShortcut(.previousResult))).defaultBinding
        let bindings = [binding(.nextResult, .chord(controlN)), binding(.previousResult, .chord(controlP))]
        let cache = PresentationShortcutCache(bindings: bindings, layout: [:])
        let remapped = [
            UInt16(controlN.keyCode): KeyboardLayoutKeyCode.letter("a"),
            UInt16(controlP.keyCode): KeyboardLayoutKeyCode.letter("я"),
            UInt16(next.keyCode): KeyboardLayoutKeyCode.letter("N"),
            UInt16(previous.keyCode): KeyboardLayoutKeyCode.letter("P")
        ]
        XCTAssertEqual(cache.shortcuts.menuNavigation, MenuNavigationKeys())
        XCTAssertTrue(cache.updateLayout(remapped))
        XCTAssertEqual(cache.shortcuts.menuNavigation, MenuNavigationKeys(next: controlN, previous: controlP))
        XCTAssertTrue(cache.updateLayout([:]))
        XCTAssertEqual(cache.shortcuts.menuNavigation, MenuNavigationKeys())

        let native = [
            UInt16(controlN.keyCode): KeyboardLayoutKeyCode.letter("N"),
            UInt16(controlP.keyCode): KeyboardLayoutKeyCode.letter("P")
        ]
        XCTAssertEqual(PresentationShortcuts(bindings: bindings, layout: native).menuNavigation, MenuNavigationKeys())
    }

    func testSwappedNativeChordsStillTranslate() throws {
        let controlN = try XCTUnwrap(ActionCatalog.spec(for: .paletteShortcut(.nextResult))).defaultBinding
        let controlP = try XCTUnwrap(ActionCatalog.spec(for: .paletteShortcut(.previousResult))).defaultBinding
        let keys = PresentationShortcuts(bindings: [
            binding(.nextResult, .chord(controlP)), binding(.previousResult, .chord(controlN))
        ]).menuNavigation
        XCTAssertEqual(keys, MenuNavigationKeys(next: controlP, previous: controlN))
    }

    func testCacheTracksChangesAndIgnoresConflictsOutsideMenuMode() {
        let cache = PresentationShortcutCache(bindings: [], layout: [:])
        let custom = [binding(.nextResult, .chord(next)), binding(.togglePreview, .chord(next))]
        XCTAssertTrue(cache.updateBindings(custom, effectiveBindings: []))
        XCTAssertNil(cache.shortcuts.paletteAction(keyCode: UInt16(next.keyCode), modifiers: .control, mode: .files))
        XCTAssertEqual(cache.shortcuts.menuNavigation, MenuNavigationKeys(next: next))
        let conflict = custom + [binding(.reveal, .chord(next)), binding(.previousResult, .chord(previous))]
        XCTAssertTrue(cache.updateBindings(conflict, effectiveBindings: []))
        XCTAssertEqual(cache.shortcuts.menuNavigation, MenuNavigationKeys(previous: previous))
        XCTAssertTrue(cache.updateBindings([], effectiveBindings: []))
        XCTAssertEqual(cache.shortcuts.menuNavigation, MenuNavigationKeys())
    }

    func testFailedRegistrationStillPresentsTheMenuOnce() {
        let keys = MenuNavigationKeys(previous: previous)
        var attempts = 0
        var presentations = 0
        keys.duringMenu(create: { _, _, _, _, _, _ in
            attempts += 1
            return nil
        }, present: { presentations += 1 })
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(presentations, 1)
    }
}
