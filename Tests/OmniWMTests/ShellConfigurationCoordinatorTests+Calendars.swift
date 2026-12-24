// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

extension ShellConfigurationCoordinatorTests {
    func testHiddenCalendarsSurviveOtherEditsAndStyleSwitches() async throws {
        let shell = try fixture()
        defer { try? FileManager.default.removeItem(at: shell) }
        let coordinator = ShellConfigurationCoordinator(shellDirectory: shell)
        try await coordinator.refresh()
        XCTAssertTrue(coordinator.config.hiddenCalendars.isEmpty)
        let unavailable = "unavailable/account"
        let personal = "personal"
        let holidays = "holidays"
        try await coordinator.setCalendar(unavailable, hidden: true)
        async let hidePersonal: Void = coordinator.setCalendar(personal, hidden: true)
        async let hideHolidays: Void = coordinator.setCalendar(holidays, hidden: true)
        _ = try await (hidePersonal, hideHolidays)
        XCTAssertEqual(coordinator.config.hiddenCalendars, [unavailable, personal, holidays])
        let original = coordinator.config.profile
        try await coordinator.selectProfile(ShellDefaults.profile)
        XCTAssertNotEqual(coordinator.config.profile, original)
        XCTAssertEqual(try load(shell).hiddenCalendars, [unavailable, personal, holidays])
        try await coordinator.setCalendar(personal, hidden: false)
        try await coordinator.setCalendar(holidays, hidden: false)
        XCTAssertEqual(coordinator.config.hiddenCalendars, [unavailable])
        try await coordinator.setCalendar(unavailable, hidden: false)
        XCTAssertTrue(try load(shell).hiddenCalendars.isEmpty)
        let document = try ShellLuauDocument.load(at: shell.appendingPathComponent("shell.luau"))
        XCTAssertNil(document.value[ShellConfig.hiddenCalendarsKey])
    }

    func testOnlyPersonalCalendarIDsApplyAndInvalidEditsPreserveTheFile() throws {
        let shell = try fixture()
        defer { try? FileManager.default.removeItem(at: shell) }
        let file = shell.appendingPathComponent("shell.luau")
        let style = try load(shell).profile
        let key = ShellConfig.hiddenCalendarsKey
        let contents = """
        return { profile = "\(style)", \(key) = {}, profiles = { \(style) = { \(key) = { "injected" } } } }
        """
        try Data(contents.utf8).write(to: file)
        var problems: [String] = []
        let config = try XCTUnwrap(ShellConfig.load(shellDirectory: shell, problems: &problems))
        XCTAssertTrue(config.hiddenCalendars.isEmpty)
        XCTAssertTrue(problems.contains { $0.contains(key) })
        let malformed = Data("return { \(key) = { false } }".utf8)
        try malformed.write(to: file)
        XCTAssertThrowsError(try ShellProfiles.setCalendar("work", hidden: true, in: shell))
        XCTAssertEqual(try Data(contentsOf: file), malformed)
    }
}
