// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class WindowRebootRestoreNiriSlotTests: XCTestCase {
    private static let apps = ["lead", "anchor", "stacked"]

    private func savedSession(stacking: Bool) throws -> PersistedWindowRestoreCatalog {
        let session = try RelaunchFixture()
        let tokens = Self.apps.enumerated().map { index, app in
            session.admit(
                pid: pid_t(901 + index), windowId: 501 + index, title: app, bundleId: "com.example.\(app)",
                to: session.second
            )
        }
        session.layout(session.second)
        if stacking {
            try session.stack(tokens[2], into: tokens[1], in: session.second)
            session.layout(session.second)
        }
        session.manager.flushPersistedWindowRestoreCatalogNow()
        return session.controller.settings.loadPersistedWindowRestoreCatalog()
    }

    private func reopen(_ app: String, in fixture: RelaunchFixture) throws -> WindowToken {
        let index = try XCTUnwrap(Self.apps.firstIndex(of: app))
        return fixture.admit(
            pid: pid_t(951 + index), windowId: 551 + index, title: app, bundleId: "com.example.\(app)",
            to: fixture.first
        )
    }

    func testWindowsReopenedTogetherAfterARebootKeepTheirColumnsAndStack() throws {
        let fixture = try RelaunchFixture(bootRestoreCatalog: savedSession(stacking: true))
        let stacked = try reopen("stacked", in: fixture)
        let anchor = try reopen("anchor", in: fixture)
        let lead = try reopen("lead", in: fixture)
        fixture.layout(fixture.second)

        XCTAssertEqual(fixture.columnTokens(containing: stacked, in: fixture.second), [anchor, stacked])
        XCTAssertEqual(fixture.manager.restoreIntent(for: lead)?.niriPlacement?.columnIndex, 0)
        XCTAssertEqual(fixture.manager.restoreIntent(for: anchor)?.niriPlacement?.columnIndex, 1)
    }

    func testStackedWindowRejoinsItsColumnWhenItReopensAfterTheOthers() throws {
        let fixture = try RelaunchFixture(bootRestoreCatalog: savedSession(stacking: true))
        let lead = try reopen("lead", in: fixture)
        let anchor = try reopen("anchor", in: fixture)
        fixture.layout(fixture.second)
        let stacked = try reopen("stacked", in: fixture)
        fixture.layout(fixture.second)

        XCTAssertEqual(fixture.columnTokens(containing: stacked, in: fixture.second), [anchor, stacked])
        XCTAssertEqual(fixture.columnTokens(containing: lead, in: fixture.second), [lead])
    }

    func testWindowsReopenedOneAtATimeAfterARebootAreNotStackedWithOtherColumns() throws {
        let fixture = try RelaunchFixture(bootRestoreCatalog: savedSession(stacking: false))
        var reopened: [WindowToken] = []
        for app in Self.apps.reversed() {
            try reopened.append(reopen(app, in: fixture))
            fixture.layout(fixture.second)
        }

        for token in reopened {
            XCTAssertEqual(fixture.manager.workspace(for: token), fixture.second)
            XCTAssertEqual(fixture.columnTokens(containing: token, in: fixture.second), [token])
        }
    }

    func testWindowIsNotStackedWithAWindowMovedIntoItsSavedColumnFromAnotherWorkspace() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 901, windowId: 501, title: "moved", bundleId: "com.example.moved", to: session.second)
        _ = session.admit(pid: 902, windowId: 502, title: "late", bundleId: "com.example.late", to: session.third)
        session.layout(session.second)
        session.layout(session.third)
        session.manager.flushPersistedWindowRestoreCatalogNow()
        let fixture = try RelaunchFixture(
            bootRestoreCatalog: session.controller.settings
                .loadPersistedWindowRestoreCatalog()
        )

        let moved = fixture.admit(
            pid: 951, windowId: 551, title: "moved", bundleId: "com.example.moved", to: fixture.first
        )
        fixture.layout(fixture.second)
        fixture.manager.setWorkspace(for: moved, to: fixture.third)
        fixture.layout(fixture.second)
        fixture.layout(fixture.third)
        let late = fixture.admit(
            pid: 952,
            windowId: 552,
            title: "late",
            bundleId: "com.example.late",
            to: fixture.first
        )
        fixture.layout(fixture.third)

        XCTAssertEqual(fixture.manager.workspace(for: moved), fixture.third)
        XCTAssertEqual(fixture.columnTokens(containing: late, in: fixture.third), [late])
    }

    func testStackedWindowRejoinsItsSavedColumnMateAfterTheMateWasMovedAwayAndBack() throws {
        let fixture = try RelaunchFixture(bootRestoreCatalog: savedSession(stacking: true))
        let lead = try reopen("lead", in: fixture)
        let anchor = try reopen("anchor", in: fixture)
        fixture.layout(fixture.second)
        for workspace in [fixture.third, fixture.second] {
            fixture.manager.setWorkspace(for: anchor, to: workspace)
            fixture.layout(fixture.second)
            fixture.layout(fixture.third)
        }
        let stacked = try reopen("stacked", in: fixture)
        fixture.layout(fixture.second)

        XCTAssertEqual(fixture.columnTokens(containing: stacked, in: fixture.second), [anchor, stacked])
        XCTAssertEqual(fixture.columnTokens(containing: lead, in: fixture.second), [lead])
    }
}
