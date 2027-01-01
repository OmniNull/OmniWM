// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testPriorityListsTheStylesBarWidgetsMostImportantFirst() async throws {
        let fixture = try await priorityFixture(listing: ["volume", "battery"])
        XCTAssertEqual(fixture.editor.priorityOrder, ["volume", "battery", "clock", "weather", "omniwm"])

        fixture.editor.settings.hiddenBar.enabled = true
        let hidden = try XCTUnwrap(fixture.editor.snapshot?.config.hiddenBarWidget)
        XCTAssertEqual(fixture.editor.priorityOrder, ["volume", "battery", "clock", "weather", "omniwm", hidden])
    }

    func testPriorityEditsRewriteTheOrderAndKeepListedWidgetsThatAreNotShown() async throws {
        let fixture = try await priorityFixture(listing: ["volume", "ghost", "battery"])
        XCTAssertEqual(fixture.editor.priorityOrder, ["volume", "battery", "clock", "weather", "omniwm"])

        let undo = SettingsUndo(), before = try source(fixture)
        await fixture.editor.movePriority("clock", to: 1, undo: undo)
        var config = try await fixture.configuration.previewConfig(profile: "lake")
        XCTAssertEqual(config.priority, ["volume", "clock", "battery", "weather", "omniwm", "ghost"])
        await fixture.editor.movePriority("omniwm", to: 0, undo: undo)
        config = try await fixture.configuration.previewConfig(profile: "lake")
        XCTAssertEqual(config.priority, ["omniwm", "volume", "clock", "battery", "weather", "ghost"])
        XCTAssertEqual(config.leading, ["clock", "weather"])
        XCTAssertEqual(config.trailing, ["omniwm", "battery"])

        undo.undo()
        undo.undo()
        await fixture.editor.saves.flush()
        XCTAssertEqual(try source(fixture), before)
        XCTAssertEqual(fixture.editor.priorityOrder, ["volume", "battery", "clock", "weather", "omniwm"])
    }

    func testMovesMadeRightAfterEachOtherBuildOnEachOther() async throws {
        let fixture = try await priorityFixture(listing: ["volume", "battery", "clock", "weather"])
        let undo = SettingsUndo()
        async let first: Void = fixture.editor.movePriority("volume", to: 1, undo: undo)
        async let second: Void = fixture.editor.movePriority("omniwm", to: 3, undo: undo)
        _ = await (first, second)
        let config = try await fixture.configuration.previewConfig(profile: "lake")
        XCTAssertEqual(config.priority, ["battery", "volume", "clock", "omniwm", "weather"])
    }

    private func priorityFixture(listing listed: [String]) async throws -> Fixture {
        let fixture = try await fixture()
        fixture.editor.settings.hiddenBar.enabled = false
        try await fixture.configuration.editBar(profile: "lake") {
            $0.leading = ["clock", "weather"]
            $0.center = ["volume"]
            $0.trailing = ["omniwm", "battery"]
        }
        try await fixture.configuration.editPriority(profile: "lake") { _ in listed }
        await fixture.editor.reload()
        return fixture
    }
}
