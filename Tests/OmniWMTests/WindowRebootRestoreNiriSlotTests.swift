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
}
