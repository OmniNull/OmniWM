// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class MenuAnywhereNavigationTapTests: XCTestCase {
    private let processIdentifier: pid_t = 42
    private var frontmost: pid_t?
    private let next = KeyBinding(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey))
    private let previous = KeyBinding(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey))

    private func makeTap() -> MenuAnywhereNavigationTap {
        MenuAnywhereNavigationTap(
            frontmostProcessIdentifier: { self.processIdentifier },
            createTap: { _, _, _, _, _, _ in
                CFMachPortCreate(kCFAllocatorDefault, nil, nil, nil)
            }
        )
    }

    private func key(_ code: Int, _ flags: CGEventFlags, target: pid_t? = nil, type: CGEventType = .keyDown) throws
        -> CGEvent
    {
        let event = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: type == .keyDown)
        )
        event.type = type
        event.flags = flags
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(target ?? processIdentifier))
        return event
    }

    func testResultChordsBecomeArrowKeys() throws {
        let tap = makeTap()
        defer { tap.stop() }
        tap.start(next: [next], previous: [previous])
        XCTAssertTrue(tap.isActive)

        XCTAssertEqual(tap.arrowKeyCode(for: try key(kVK_ANSI_J, .maskControl)), CGKeyCode(kVK_DownArrow))
        XCTAssertEqual(tap.arrowKeyCode(for: try key(kVK_ANSI_K, .maskControl)), CGKeyCode(kVK_UpArrow))
    }

    func testOtherKeysAndReleasesPassThrough() throws {
        let tap = makeTap()
        defer { tap.stop() }
        tap.start(next: [next], previous: [previous])

        XCTAssertNil(tap.arrowKeyCode(for: try key(kVK_ANSI_L, .maskControl)))
        XCTAssertNil(tap.arrowKeyCode(for: try key(kVK_ANSI_J, .maskCommand)))
        XCTAssertNil(tap.arrowKeyCode(for: try key(kVK_ANSI_J, [])))
        XCTAssertEqual(
            tap.arrowKeyCode(for: try key(kVK_ANSI_J, .maskControl, target: 0)), CGKeyCode(kVK_DownArrow)
        )
        XCTAssertEqual(
            tap.arrowKeyCode(for: try key(kVK_ANSI_J, .maskControl, target: processIdentifier + 1)),
            CGKeyCode(kVK_DownArrow)
        )
        XCTAssertNil(tap.arrowKeyCode(for: try key(kVK_ANSI_J, .maskControl, type: .keyUp)))
    }

    func testFocusChangeStopsRewriting() throws {
        frontmost = processIdentifier
        let tap = MenuAnywhereNavigationTap(
            frontmostProcessIdentifier: { self.frontmost },
            createTap: { _, _, _, _, _, _ in CFMachPortCreate(kCFAllocatorDefault, nil, nil, nil) }
        )
        defer { tap.stop() }
        tap.start(next: [next], previous: [previous])
        let event = try key(kVK_ANSI_J, .maskControl, target: 0)

        XCTAssertEqual(tap.arrowKeyCode(for: event), CGKeyCode(kVK_DownArrow))
        frontmost = processIdentifier + 1
        XCTAssertNil(tap.arrowKeyCode(for: event))
        frontmost = processIdentifier
        XCTAssertNil(tap.arrowKeyCode(for: event))
    }

    func testMissingFrontmostAppLeavesTapClosed() {
        let tap = MenuAnywhereNavigationTap(frontmostProcessIdentifier: { nil })

        tap.start(next: [next], previous: [previous])

        XCTAssertFalse(tap.isActive)
    }

    func testPassThroughEventsReachTheTapUnchanged() throws {
        let tap = makeTap()
        defer { tap.stop() }
        tap.start(next: [next], previous: [previous])
        let event = try key(kVK_ANSI_L, .maskControl)

        let delivered = tap.handle(type: .keyDown, event: event)

        XCTAssertTrue(delivered?.takeUnretainedValue() === event)
        XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), Int64(kVK_ANSI_L))
        XCTAssertEqual(event.flags, .maskControl)
    }

    func testAResultChordIsRewrittenInPlace() throws {
        let tap = makeTap()
        defer { tap.stop() }
        tap.start(next: [next], previous: [previous])
        let event = try key(kVK_ANSI_J, .maskControl)

        let delivered = tap.handle(type: .keyDown, event: event)

        XCTAssertTrue(delivered?.takeUnretainedValue() === event)
        XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), Int64(kVK_DownArrow))
        XCTAssertEqual(event.flags, [])
    }

    func testStoppingEndsTheRewriting() throws {
        let tap = makeTap()
        tap.start(next: [next], previous: [previous])
        XCTAssertEqual(tap.arrowKeyCode(for: try key(kVK_ANSI_J, .maskControl)), CGKeyCode(kVK_DownArrow))

        tap.stop()

        XCTAssertFalse(tap.isActive)
        XCTAssertNil(tap.arrowKeyCode(for: try key(kVK_ANSI_J, .maskControl)))
        XCTAssertNil(tap.arrowKeyCode(for: try key(kVK_ANSI_K, .maskControl)))
    }

    func testNoChordsLeavesTheTapClosed() {
        let tap = makeTap()

        tap.start(next: [], previous: [])

        XCTAssertFalse(tap.isActive)
    }
}
