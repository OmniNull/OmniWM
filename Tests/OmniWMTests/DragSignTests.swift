// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class DragSignTests: NiriInteractionTestCase {
    private func words(_ place: DragLanding.Place, refusal: DragLanding.Refusal? = nil) -> String {
        DragLanding(
            token: WindowToken(pid: 1, windowId: 1), workspaceId: WorkspaceDescriptor.ID(), place: place, frame: .zero,
            refusal: refusal
        ).words { "window \($0.windowId)" }
    }

    func testEveryPlaceSaysWhatHappensInPlainWords() {
        let music = WindowToken(pid: 1, windowId: 2), mail = WindowToken(pid: 1, windowId: 3)
        XCTAssertEqual(words(.beside(music, .left)), "Left of window 2")
        XCTAssertEqual(words(.beside(music, .right)), "Right of window 2")
        XCTAssertEqual(words(.beside(music, .up)), "Above window 2")
        XCTAssertEqual(words(.beside(music, .down)), "Below window 2")
        XCTAssertEqual(words(.between(music, mail)), "Between window 2 and window 3")
        XCTAssertEqual(words(.swap(music)), "Swaps with window 2")
        XCTAssertEqual(words(.tab(music)), "As a tab with window 2")
        XCTAssertEqual(words(.side(.left)), "Along the left side")
        XCTAssertEqual(words(.side(.up)), "Along the top")
        XCTAssertEqual(words(.workspace), "On this display")
        XCTAssertEqual(words(.home), DragLanding.putBack)
        XCTAssertEqual(words(.last(.horizontal)), "New column at the end")
        XCTAssertEqual(words(.last(.vertical)), "New row at the end")
        XCTAssertEqual(
            words(.last(.horizontal), refusal: .stackIsFull), "Won’t fit in this stack. New column at the end"
        )
        XCTAssertEqual(words(.swap(music), refusal: .cannotSwap), "Can’t swap here. \(DragLanding.putBack)")
    }

    func testEscapeIsHeldOnlyWhileADragShowsItsSign() {
        let center = HotkeyCenter()
        center.carbonRegistrations.syntheticRegistrationCounts = .init()
        center.setDragEscape(armed: true, holding: .maskAlternate)
        XCTAssertTrue(center.carbonRegistrations.dragEscapeIds.isEmpty)
        center.start()
        defer { center.stop() }
        var cancels = 0
        center.onDragEscape = { cancels += 1 }
        center.setDragEscape(armed: true, holding: .maskAlternate)
        let ids = center.carbonRegistrations.dragEscapeIds
        XCTAssertEqual(ids.count, 2)
        for id in ids {
            center.handleCarbonHotkey(id: id, kind: UInt32(kEventHotKeyPressed))
            center.handleCarbonHotkey(id: id, kind: UInt32(kEventHotKeyReleased))
        }
        XCTAssertEqual(cancels, ids.count)
        center.setDragEscape(armed: false)
        XCTAssertTrue(center.carbonRegistrations.dragEscapeIds.isEmpty)
        for id in ids { center.handleCarbonHotkey(id: id, kind: UInt32(kEventHotKeyPressed)) }
        XCTAssertEqual(cancels, ids.count)
    }

    func testEscapeEndsTheDragEvenWhenThePersonUsesItForSomethingElse() throws {
        let own = HotkeyBinding(
            id: "workspaceBackAndForth", command: .workspace(.backAndForth),
            binding: KeyBinding(keyCode: UInt32(kVK_Escape), modifiers: UInt32(optionKey))
        )
        let center = HotkeyCenter()
        center.carbonRegistrations.syntheticRegistrationCounts = .init()
        center.updateBindings([own])
        center.start()
        defer { center.stop() }
        var cancels = 0, commands: [HotkeyCommand] = []
        center.onDragEscape = { cancels += 1 }
        center.onCommand = { commands.append($0.command) }

        center.setDragEscape(armed: true, holding: .maskAlternate)
        let ids = center.carbonRegistrations.dragEscapeIds
        XCTAssertEqual(ids.count, 2)
        for id in ids { center.handleCarbonHotkey(id: id, kind: UInt32(kEventHotKeyPressed)) }
        XCTAssertEqual(cancels, ids.count)
        XCTAssertTrue(commands.isEmpty)

        center.setDragEscape(armed: false)
        for id in ids {
            center.handleCarbonHotkey(id: id, kind: UInt32(kEventHotKeyReleased))
            center.handleCarbonHotkey(id: id, kind: UInt32(kEventHotKeyPressed))
        }
        XCTAssertEqual(cancels, ids.count)
        XCTAssertEqual(commands, [own.command])
    }
}
