// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class ConfigScriptModeChordTests: XCTestCase {
    private typealias Fixture = ConfigScriptHeldKeyTests.Fixture
    private typealias Input = ConfigScriptHeldKeyTests.Input
    private typealias Invocation = ConfigScriptHeldKeyTests.Invocation

    private let key = ConfigScriptHeldKeyTests.key
    private let escape = ConfigScriptHeldKeyTests.escape

    func testEveryCombinationOfTheFourModifiersSelectsItsOwnBinding() async throws {
        let fixture = Fixture(for: self)
        let modifiers: [(name: String, flag: CGEventFlags)] = [
            ("Shift", .maskShift), ("Control", .maskControl), ("Option", .maskAlternate), ("Command", .maskCommand)
        ]
        let unmodified: [(names: [String], flags: CGEventFlags)] = [([], [])]
        let combinations = modifiers.reduce(unmodified) { cases, modifier in
            cases + cases.map { ($0.names + [modifier.name], $0.flags.union(modifier.flag)) }
        }
        let bindings = combinations.map { (chord: ($0.names + ["H"]).joined(separator: "+"), flags: $0.flags) }
        let declarations = bindings.map { binding in
            "omniwm.keymap.set('\(binding.chord)', omniwm.act.notify('\(binding.chord)'), { mode = 'pan' })"
        }
        try await fixture.publish((["omniwm.keymap.mode('pan')"] + declarations).joined(separator: "\n"))
        try fixture.selectMode("pan")
        for binding in bindings {
            let flags = binding.flags.union(.maskAlphaShift).rawValue
            fixture.play([.press(key, flags: flags), .release(key)])
        }

        XCTAssertEqual(fixture.invocations, bindings.map { Invocation(.showNotice($0.chord), in: .named) })
        XCTAssertEqual(fixture.center.activeNamedKeyMode?.name, "pan")
        XCTAssertNil(fixture.script.callbackQueue)
    }

    func testUnboundChordsPassThroughAndUnrelatedSidedShortcutStillFires() async throws {
        let fixture = Fixture(for: self)
        try await fixture.publish("""
        omniwm.keymap.mode("pan")
        omniwm.keymap.set("Control+H", omniwm.cmd.focus("left"), { mode = "pan" })
        omniwm.keymap.set("LeftOption+J", omniwm.cmd.focus("right"))
        """)
        let shortcut = try fixture.installSidedRegistration()
        let option = try XCTUnwrap(ModifierFlagMask.all.first { $0.carbon == UInt32(optionKey) })
        try fixture.selectMode("pan")
        let unbound: CGEventFlags = [.maskControl, .maskShift]
        fixture.play([.press(key, flags: unbound.rawValue), .release(key)], consumed: false)
        XCTAssertEqual(fixture.center.activeNamedKeyMode?.name, "pan")
        XCTAssertTrue(fixture.invocations.isEmpty)

        fixture.play([.press(shortcut.keyCode, flags: option.independent | option.left), .release(shortcut.keyCode)])
        XCTAssertEqual(fixture.invocations, [.init(.focus(.right), in: .named)])
        XCTAssertEqual(fixture.center.activeNamedKeyMode?.name, "pan")

        for modifier in [CGEventFlags.maskCommand, .maskControl, .maskAlternate] {
            fixture.play([.press(escape, flags: modifier.rawValue), .release(escape)], consumed: false)
            XCTAssertEqual(fixture.center.activeNamedKeyMode?.name, "pan")
        }
        fixture.play([.press(escape), .release(escape)])
        XCTAssertEqual(fixture.invocations, [.init(.focus(.right), in: .named)])
        XCTAssertEqual(fixture.modeChanges, [.named, .normal])
        XCTAssertEqual(fixture.center.keyboardModeKind, .normal)
    }

    func testOneShotChordKeepsRepeatingAfterItsModifiersAreLifted() async throws {
        let fixture = Fixture(for: self)
        try await fixture.publish("""
        omniwm.keymap.mode("pan", { oneShot = true })
        omniwm.keymap.set("Command+Control+H", omniwm.cmd.focus("left"), { mode = "pan", repeatWhileHeld = true })
        """)
        try fixture.selectMode("pan")
        let modifiers: CGEventFlags = [.maskCommand, .maskControl]
        let press = Input.press(key, flags: modifiers.rawValue)
        let repeats: [Input] = [.repeatPress(key), .repeatPress(key, flags: CGEventFlags.maskShift.rawValue)]
        fixture.play([press])
        XCTAssertEqual(fixture.center.keyboardModeKind, .normal)
        fixture.play(repeats + [.release(key)])
        fixture.play([.repeatPress(key)], consumed: false)

        XCTAssertEqual(fixture.invocations, ([press] + repeats).map {
            Invocation(.focus(.left), in: .normal, repeatPress: $0.isRepeat)
        })
        XCTAssertEqual(fixture.triggers, repeats.map { _ in
            PhysicalHotkeyTrigger(keyCode: key, modifiers: UInt32(cmdKey | controlKey), isRepeat: true)
        })
        XCTAssertEqual(fixture.modeChanges, [.named, .normal])
    }

    func testOneShotChordKeepsItsModifiersUntilTheReleaseAction() async throws {
        let fixture = Fixture(for: self)
        try await fixture.publish("""
        omniwm.keymap.mode("pan", { oneShot = true })
        omniwm.keymap.set("Option+Control+H", omniwm.cmd.focus("left"), { mode = "pan", onRelease = true })
        """)
        try fixture.selectMode("pan")
        let modifiers: CGEventFlags = [.maskAlternate, .maskControl]
        fixture.play([.press(key, flags: modifiers.rawValue), .repeatPress(key)])
        XCTAssertEqual(fixture.center.activeNamedKeyMode?.name, "pan")
        XCTAssertTrue(fixture.invocations.isEmpty)
        fixture.play([.release(key)])
        fixture.play([.release(key)], consumed: false)

        XCTAssertEqual(fixture.invocations, [.init(.focus(.left), in: .normal)])
        XCTAssertEqual(fixture.triggers, [PhysicalHotkeyTrigger(
            keyCode: key, modifiers: UInt32(optionKey | controlKey), isRepeat: false
        )])
        XCTAssertEqual(fixture.modeChanges, [.named, .normal])
        XCTAssertEqual(fixture.center.keyboardModeKind, .normal)
    }
}
