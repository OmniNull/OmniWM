// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import IOKit.hid
@testable import OmniWM
import XCTest

@MainActor
final class WelcomeButtonsTests: XCTestCase {
    func testTheMainButtonsLeadFromTheFirstStartThroughTheExtrasToThePractice() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let macOS = fixture.permissions
        macOS.accessibility = false
        macOS.features = []
        XCTAssertEqual(macOS.remembered, kIOHIDAccessTypeUnknown)
        let flow = fixture.begin()
        flow.choose(.tiling)
        XCTAssertEqual(flow.stage, .ask)
        try fixture.assertTheWindowFitsItsPage()

        try fixture.pressMainButton()
        XCTAssertEqual(flow.stage, .waiting)
        try fixture.assertTheWindowFitsItsPage()

        macOS.accessibility = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertEqual(flow.step, .extras)
        XCTAssertEqual(macOS.prompts, 0)
        try fixture.assertTheWindowFitsItsPage()

        try fixture.pressMainButton()
        XCTAssertEqual(flow.step, .ready)
        XCTAssertEqual(fixture.starts, 0)
        try fixture.assertTheWindowFitsItsPage()

        try fixture.pressMainButton()
        XCTAssertEqual(flow.step, .focus)
        XCTAssertEqual(fixture.starts, 1)
        XCTAssertTrue(macOS.opened.isEmpty)
    }

    func testTheButtonForBlockedKeysOpensTheirPageAndLeavesTheRestToTheFlow() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let macOS = fixture.permissions
        macOS.listeningEntry = false
        macOS.features = []
        let flow = fixture.begin()
        flow.choose(.scrolling)
        XCTAssertEqual(flow.stage, .shortcutsBlocked)

        try fixture.pressMainButton()

        XCTAssertEqual(macOS.opened, [.inputMonitoring])
        XCTAssertEqual(flow.step, .allow)
        try fixture.assertTheWindowFitsItsPage()

        macOS.listeningEntry = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertEqual(flow.stage, .afterRestart)
        try fixture.assertTheWindowFitsItsPage()

        try fixture.pressMainButton()
        XCTAssertEqual(macOS.restarts, 1)
        XCTAssertEqual(macOS.opened, [.inputMonitoring])

        macOS.startAgain()
        fixture.endLikeAProcess()
        XCTAssertEqual(fixture.begin().step, .extras)
        XCTAssertEqual(macOS.prompts, 0)
        try fixture.assertTheWindowFitsItsPage()
    }

    func testLeavingTheExtrasIsRememberedAndARepairKeepsThePlaceInThem() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let macOS = fixture.permissions
        macOS.features = []
        let flow = fixture.begin()
        flow.choose(.tiling)
        fixture.welcome.extras?.ask(.notifications)

        macOS.accessibility = false
        fixture.endLikeAProcess()
        let returned = fixture.begin()
        XCTAssertEqual(returned.step, .allow)
        macOS.accessibility = true
        returned.permissionsChanged()
        XCTAssertEqual(returned.step, .extras)
        XCTAssertEqual(fixture.welcome.extras?.selected, .notifications)

        returned.next()
        XCTAssertEqual(returned.step, .ready)
        fixture.endLikeAProcess()
        XCTAssertEqual(fixture.begin().step, .ready)
    }

    func testTheWindowFollowsWhenAnObstacleGoesAway() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.obstacles = [.sharedSpaces, .stageManager]
        let flow = fixture.begin()
        flow.choose(.tiling)
        XCTAssertEqual(flow.step, .ready)
        try fixture.assertTheWindowFitsItsPage()

        for left in [[WelcomeObstacle.stageManager], []] {
            fixture.obstacles = left
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            XCTAssertEqual(flow.obstacles, left)
            try fixture.assertTheWindowFitsItsPage()
        }

        try fixture.pressMainButton()
        XCTAssertEqual(fixture.starts, 1)
    }
}
