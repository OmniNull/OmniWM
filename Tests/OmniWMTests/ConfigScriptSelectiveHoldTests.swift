// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class ConfigScriptSelectiveHoldTests: XCTestCase {
    func testSidedTransferSuppressesTheOldHoldAndLeavesAnotherOwnerHeld() throws {
        let center = HotkeyCenter()
        let before = try binding("recipe:before", "LeftShift+H", .focus(.left))
        let after = try binding("user:after", "LeftShift+H", .focus(.left))
        let survivor = try binding("other:survivor", "LeftShift+J", .focus(.right))
        let firstKey = try XCTUnwrap(before.binding.chordBinding)
        let secondKey = try XCTUnwrap(survivor.binding.chordBinding)
        center.updateBindings([before, survivor])
        center.heldTapKeys.record(firstKey, command: before.command, source: .sided, onRelease: true)
        center.heldTapKeys.record(secondKey, command: survivor.command, source: .sided, onRelease: true)
        var delivered: [HotkeyCommand] = []
        center.onCommand = { delivered.append($0.command) }

        center.retireHeldBindings(bindingIDs: [before.id], namedModeIDs: [])
        center.updateBindings([after, survivor], preservingRegistrations: true)
        XCTAssertTrue(center.releaseSuppressedKey(firstKey.keyCode))
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertTrue(center.releaseSuppressedKey(secondKey.keyCode))
        XCTAssertEqual(delivered, [survivor.command])
    }

    func testCarbonRetirementSuppressesOnlyTheOldOwnersHeldRelease() throws {
        let center = HotkeyCenter()
        let retired = try binding("recipe:before", "Control+H", .focus(.left))
        let survivor = try binding("other:survivor", "Control+J", .focus(.right))
        center.updateBindings([retired, survivor])
        let registrations = center.commandRegistrationPlan.registrations
        let retiredRegistration = try XCTUnwrap(registrations.first { $0.command == retired.command })
        let survivorRegistration = try XCTUnwrap(registrations.first { $0.command == survivor.command })
        let retiredID = retiredRegistration.binding.keyCode
        let survivorID = survivorRegistration.binding.keyCode
        for registration in registrations {
            let id = registration.binding.keyCode
            center.carbonRegistrations.recordRegistration(registration, id: id)
            center.handleCarbonHotkey(id: id, kind: UInt32(kEventHotKeyPressed))
        }
        var delivered: [HotkeyCommand] = []
        center.onCommand = { delivered.append($0.command) }

        center.retireHeldBindings(bindingIDs: [retired.id], namedModeIDs: [])
        center.handleCarbonHotkey(id: retiredID, kind: UInt32(kEventHotKeyReleased))
        XCTAssertTrue(delivered.isEmpty)
        center.handleCarbonHotkey(id: survivorID, kind: UInt32(kEventHotKeyReleased))
        XCTAssertEqual(delivered, [survivor.command])
    }

    func testJoinedChangeKeepsCarbonRegistrationsForUnchangedChords() throws {
        let center = HotkeyCenter()
        let before = try binding("recipe:before", "Control+H", .focus(.left))
        let after = try binding("user:after", "Control+H", .focus(.down))
        let survivor = try binding("other:survivor", "Control+J", .focus(.right))
        center.carbonRegistrations.syntheticRegistrationCounts = .init()
        center.updateBindings([before, survivor])
        center.start()
        defer { center.stop() }
        let oldCount = center.commandRegistrationPlan.registrations.count
        XCTAssertEqual(center.carbonRegistrations.syntheticRegistrationCounts?.registered, oldCount)

        center.retireHeldBindings(bindingIDs: [before.id], namedModeIDs: [])
        center.updateBindings([after, survivor], preservingRegistrations: true)
        XCTAssertEqual(center.carbonRegistrations.registeredCommands, [after.command, survivor.command])
        XCTAssertEqual(center.carbonRegistrations.syntheticRegistrationCounts?.registered, oldCount)
        XCTAssertEqual(center.carbonRegistrations.syntheticRegistrationCounts?.unregistered, 0)
    }

    private func binding(_ id: String, _ chord: String, _ command: HotkeyCommand) throws -> HotkeyBinding {
        HotkeyBinding(
            id: id, command: command, trigger: .chord(try XCTUnwrap(KeySymbolMapper.fromHumanReadable(chord))),
            onRelease: true
        )
    }
}
