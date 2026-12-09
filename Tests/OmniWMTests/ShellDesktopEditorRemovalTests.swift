// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    func testReleasingTheShownStyleShowsTheActiveStyle() async throws {
        let fixture = try await fixture()
        _ = try await fixture.configuration.selectProfile("nocturne")
        let released = await fixture.editor.release(style: "lake")
        XCTAssertTrue(released)
        XCTAssertEqual(fixture.editor.selectedStyle, "nocturne")
    }

    func testReleasingTheShownActiveStyleShowsTheDefaultStyle() async throws {
        let fixture = try await fixture()
        _ = try await fixture.configuration.selectProfile("lake")
        let released = await fixture.editor.release(style: "lake")
        XCTAssertTrue(released)
        XCTAssertEqual(fixture.editor.selectedStyle, ShellDefaults.profile)
    }

    func testReleasingTheShownStyleWaitsForUnsavedChanges() async throws {
        let fixture = try await fixture()
        let key = await dirtyText(fixture.editor)
        let draft = fixture.editor.draft(key)
        let released = await fixture.editor.release(style: "lake")
        XCTAssertFalse(released)
        XCTAssertEqual(fixture.editor.pendingTransition, .style(fixture.configuration.config.profile))
        XCTAssertEqual(fixture.editor.selectedStyle, "lake")
        XCTAssertEqual(fixture.editor.draft(key), draft)
    }

    func testReleasingAnotherStyleKeepsTheEditorAndItsChanges() async throws {
        let fixture = try await fixture()
        let key = await dirtyText(fixture.editor)
        let draft = fixture.editor.draft(key)
        let released = await fixture.editor.release(style: "nocturne")
        XCTAssertTrue(released)
        XCTAssertNil(fixture.editor.pendingTransition)
        XCTAssertEqual(fixture.editor.selectedStyle, "lake")
        XCTAssertEqual(fixture.editor.draft(key), draft)
    }

    func testOnlyAnAttachedEditorGuardsStyleRemoval() async throws {
        let fixture = try await fixture()
        XCTAssertNil(fixture.configuration.removalGuard)
        fixture.editor.attach(SettingsNavigationModel())
        _ = await dirtyText(fixture.editor)
        let allowed = await fixture.configuration.removalGuard?("lake")
        XCTAssertEqual(allowed, false)
        fixture.editor.detach()
        XCTAssertNil(fixture.configuration.removalGuard)
    }
}
