// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class MenuBarAutohideHoldVisibilityTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func store() -> RuntimeStateStore {
        RuntimeStateStore(directory: directory, deferSaves: false)
    }

    func testOwnBarHideRequestCountsAsHiddenWhenMacOSAutohideIsOff() {
        let menuBar = FakeMenuBarAutohide()
        menuBar.preference = false
        let hold = MenuBarAutohideHold(system: menuBar.system, runtimeState: store())

        XCTAssertFalse(hold.isMenuBarHidden)
        hold.update(hiding: true)
        XCTAssertTrue(hold.isMenuBarHidden)
        XCTAssertTrue(hold.hidesMenuBar)
    }

    func testVisibilityUsesOriginalPreferenceDuringAccessAndRestoresItAfterRelease() {
        let menuBar = FakeMenuBarAutohide()
        menuBar.preference = true
        let hold = MenuBarAutohideHold(system: menuBar.system, runtimeState: store())

        XCTAssertTrue(hold.setMenuAccess(true, for: .statusItems))
        XCTAssertTrue(hold.isMenuBarHidden)
        menuBar.preference = false
        XCTAssertTrue(hold.isMenuBarHidden)
        XCTAssertTrue(hold.setMenuAccess(false, for: .statusItems))
        XCTAssertEqual(menuBar.preference, true)
        XCTAssertTrue(hold.isMenuBarHidden)
    }

    func testFailedMenuAccessDoesNotChangeVisibilityOrAcquireOwner() {
        let menuBar = FakeMenuBarAutohide()
        menuBar.preference = true
        let hold = MenuBarAutohideHold(system: menuBar.system, runtimeState: store())
        menuBar.succeeds = false

        XCTAssertFalse(hold.setMenuAccess(true, for: .notifications))
        XCTAssertTrue(hold.isMenuBarHidden)
        XCTAssertTrue(hold.setMenuAccess(false, for: .notifications))
        menuBar.preference = false
        XCTAssertFalse(hold.isMenuBarHidden)
    }

    func testVisibilityRemainsRevealedUntilAllThreeOwnersRelease() {
        let menuBar = FakeMenuBarAutohide()
        menuBar.preference = true
        let hold = MenuBarAutohideHold(system: menuBar.system, runtimeState: store())

        XCTAssertTrue(hold.setMenuAccess(true, for: .hiddenBar))
        XCTAssertTrue(hold.setMenuAccess(true, for: .statusItems))
        XCTAssertTrue(hold.setMenuAccess(true, for: .notifications))
        XCTAssertTrue(hold.isMenuBarHidden)
        XCTAssertTrue(hold.setMenuAccess(false, for: .hiddenBar))
        XCTAssertTrue(hold.setMenuAccess(false, for: .statusItems))
        XCTAssertTrue(hold.isMenuBarHidden)
        XCTAssertTrue(hold.setMenuAccess(false, for: .notifications))
        XCTAssertTrue(hold.isMenuBarHidden)
        XCTAssertEqual(menuBar.preference, true)
    }

    func testStalePersistedMenuAccessHoldIsRestoredAtInitialization() {
        let menuBar = FakeMenuBarAutohide()
        menuBar.preference = false
        let state = store()
        state.menuBarHideHold = MenuBarHideHold(previous: true, temporarilyVisible: true)

        let hold = MenuBarAutohideHold(system: menuBar.system, runtimeState: state)

        XCTAssertEqual(menuBar.preference, true)
        XCTAssertEqual(menuBar.calls, [true])
        XCTAssertNil(state.menuBarHideHold)
        XCTAssertTrue(hold.isMenuBarHidden)
    }
}
