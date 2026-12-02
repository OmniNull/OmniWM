// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class HotkeyPaletteYieldTests: XCTestCase {
    private let commandOne = KeyBinding(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey))
    private let hyperJ = KeyBinding(
        keyCode: UInt32(kVK_ANSI_J),
        modifiers: UInt32(controlKey | optionKey | cmdKey)
    )

    private let pauseButton = MouseButtonBinding.supportedButtons.lowerBound

    private func makeCenter(extra: [HotkeyBinding] = []) -> HotkeyCenter {
        let center = HotkeyCenter()
        center.updateBindings(
            [
                HotkeyBinding(id: "focus.left", command: .focus(.left), binding: commandOne),
                HotkeyBinding(id: "focus.right", command: .focus(.right), binding: hyperJ)
            ] + extra,
            systemHyperTrigger: .none
        )
        return center
    }

    private func registered(_ center: HotkeyCenter) -> Set<HotkeyCommand> {
        center.carbonRegistrations.registeredCommands
    }

    private let both: Set<HotkeyCommand> = [.focus(.left), .focus(.right)]

    func testCollidingGlobalShortcutYieldsOnlyWhilePaletteShortcutsAreActive() {
        let center = makeCenter()
        center.start()
        defer { center.stop() }
        XCTAssertEqual(registered(center), both)

        center.setPaletteShortcutChords([commandOne])
        XCTAssertEqual(registered(center), [.focus(.right)])

        center.setPaletteShortcutChords([])
        XCTAssertEqual(registered(center), both)
    }

    func testYieldPersistsWhenBindingsReloadWhilePaletteIsOpen() {
        let center = makeCenter()
        center.start()
        defer { center.stop() }

        center.setPaletteShortcutChords([commandOne])
        center.updateBindings(center.configuration.bindings, systemHyperTrigger: .none, force: true)
        XCTAssertEqual(registered(center), [.focus(.right)])

        center.setPaletteShortcutChords([])
        XCTAssertEqual(registered(center), both)
    }

    func testClosingPaletteDuringPauseLeavesShortcutsPausedUntilResume() throws {
        let center = makeCenter(extra: [
            HotkeyBinding(
                id: "toggleShortcutPause",
                command: .keyboardMode(.togglePause),
                trigger: .mouseButton(try XCTUnwrap(MouseButtonBinding(button: pauseButton, modifiers: 0)))
            )
        ])
        center.start()
        defer { center.stop() }

        XCTAssertTrue(center.dispatchMouseButton(pauseButton, flags: []))
        XCTAssertEqual(registered(center), [])
        center.setPaletteShortcutChords([commandOne])
        center.setPaletteShortcutChords([])
        XCTAssertEqual(registered(center), [])

        center.setPaletteShortcutChords([commandOne])
        XCTAssertTrue(center.dispatchMouseButton(pauseButton, flags: []))
        XCTAssertEqual(registered(center), [.focus(.right)])

        center.setPaletteShortcutChords([])
        XCTAssertEqual(registered(center), both)
    }

    func testBothYieldSourcesOnlyChangeTheEffectiveRegistrations() {
        let chords = [commandOne]
        for ruleFirst in [true, false] {
            let center = makeCenter()
            let registry = center.carbonRegistrations
            registry.syntheticRegistrationCounts = .init()
            center.reserveRuleShortcutChords(chords.count)
            center.start()
            defer { center.stop() }
            registry.syntheticRegistrationCounts = .init()

            let first = ruleFirst ? center.setRuleShortcutChords : center.setPaletteShortcutChords
            let second = ruleFirst ? center.setPaletteShortcutChords : center.setRuleShortcutChords
            first(chords)
            second(chords)
            first([])
            second(chords)
            XCTAssertEqual(registered(center), [.focus(.right)])
            XCTAssertEqual(registry.syntheticRegistrationCounts?.unregistered, both.count - registered(center).count)
            XCTAssertEqual(registry.syntheticRegistrationCounts?.registered, 0)

            second([])
            XCTAssertEqual(registered(center), both)
            XCTAssertEqual(
                registry.syntheticRegistrationCounts?.registered,
                registry.syntheticRegistrationCounts?.unregistered
            )
        }
    }

    func testSurfaceReservationsReleaseOnlyTheirOwnChords() {
        let center = makeCenter()
        let registry = center.carbonRegistrations
        registry.syntheticRegistrationCounts = .init()
        center.start()
        defer { center.stop() }

        center.setPaletteShortcutChords([commandOne])
        center.setOverviewShortcutChords([commandOne, hyperJ])
        center.setRuleShortcutChords([hyperJ])
        XCTAssertTrue(registered(center).isEmpty)

        center.setPaletteShortcutChords([])
        XCTAssertTrue(registered(center).isEmpty)
        center.setOverviewShortcutChords([])
        XCTAssertEqual(registered(center), [.focus(.left)])
        center.setRuleShortcutChords([])
        XCTAssertEqual(registered(center), both)
    }

    func testRuleYieldSurvivesBindingRebuildAndPauseExit() throws {
        let pauseBinding = HotkeyBinding(
            id: "toggleShortcutPause",
            command: .keyboardMode(.togglePause),
            trigger: .mouseButton(try XCTUnwrap(MouseButtonBinding(button: pauseButton, modifiers: 0)))
        )
        let center = makeCenter(extra: [pauseBinding])
        let registry = center.carbonRegistrations
        registry.syntheticRegistrationCounts = .init()
        center.setRuleShortcutChords([commandOne])
        center.start()
        defer { center.stop() }
        let expected: Set<HotkeyCommand> = [.focus(.right)]
        XCTAssertEqual(registered(center), expected)
        registry.syntheticRegistrationCounts = .init()

        center.updateBindings(center.configuration.bindings, systemHyperTrigger: .none, force: true)
        XCTAssertEqual(registered(center), expected)
        XCTAssertEqual(registry.syntheticRegistrationCounts?.registered, expected.count)
        XCTAssertEqual(registry.syntheticRegistrationCounts?.unregistered, expected.count)

        XCTAssertTrue(center.dispatchMouseButton(pauseButton, flags: []))
        XCTAssertTrue(registered(center).isEmpty)
        registry.syntheticRegistrationCounts = .init()
        XCTAssertTrue(center.dispatchMouseButton(pauseButton, flags: []))
        XCTAssertEqual(registered(center), expected)
        XCTAssertEqual(registry.syntheticRegistrationCounts?.registered, expected.count)
        XCTAssertEqual(registry.syntheticRegistrationCounts?.unregistered, 0)
    }

    func testSuspendedHotkeysStayUnregisteredWhenPaletteCloses() {
        let center = makeCenter()
        center.start()
        defer { center.stop() }

        center.setPaletteShortcutChords([commandOne])
        center.setCommandHotkeysSuspended(true)
        center.setPaletteShortcutChords([])
        XCTAssertEqual(registered(center), [])

        center.setCommandHotkeysSuspended(false)
        XCTAssertEqual(registered(center), both)
    }
}
