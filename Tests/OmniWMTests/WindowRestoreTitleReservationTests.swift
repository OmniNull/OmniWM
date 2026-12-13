// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class WindowRestoreTitleReservationTests: XCTestCase {
    func testSavedWindowStillRestoresAfterARebootWhenAnotherWindowOfItsAppOpenedFirst() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 901, windowId: 501, title: "Project A", to: session.second)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(
            bootRestoreCatalog: session.controller.settings
                .loadPersistedWindowRestoreCatalog()
        )
        try assertProjectRestoresAfterWelcome(pid: 911, in: fixture)
    }

    func testQuitWindowStillRestoresWhenAnotherWindowOfTheRelaunchedAppOpenedFirst() throws {
        let fixture = try RelaunchFixture()
        let old = fixture.admit(pid: 901, windowId: 501, title: "Project A", to: fixture.second)
        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)

        try assertProjectRestoresAfterWelcome(pid: 911, in: fixture)
    }

    func testWindowKeepsItsSavedTitleReservationWhenTheProvisionalWindowQuitsWithAnotherTitle() throws {
        let savedTitle = "Project A"
        let session = try RelaunchFixture()
        _ = session.admit(pid: 901, windowId: 501, title: savedTitle, to: session.second)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(
            bootRestoreCatalog: session.controller.settings
                .loadPersistedWindowRestoreCatalog()
        )
        let welcome = fixture.admit(pid: 911, windowId: 511, title: "Welcome", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: welcome), fixture.second)
        fixture.manager.setWorkspace(for: welcome, to: fixture.third)
        fixture.controller.axEventHandler.handleAppTerminated(pid: welcome.pid)

        let project = fixture.admit(pid: 921, windowId: 521, title: savedTitle, to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: project), fixture.second)
    }

    func testRebootedWindowWhoseTitleArrivesLateEndsOnItsOwnSavedWorkspace() throws {
        for (savedTitle, firstTitle) in [("", ""), ("", "Loading…"), ("Untitled", "Untitled")] {
            let session = try RelaunchFixture()
            _ = session.admit(pid: 901, windowId: 501, title: savedTitle, to: session.second)
            _ = session.admit(pid: 901, windowId: 502, title: "Project A", to: session.third)
            session.manager.flushPersistedWindowRestoreCatalogNow()
            let catalog = session.controller.settings.loadPersistedWindowRestoreCatalog()
            let fixture = try RelaunchFixture(bootRestoreCatalog: catalog)
            let project = fixture.admit(pid: 911, windowId: 511, title: firstTitle, to: fixture.first)
            XCTAssertEqual(fixture.manager.workspace(for: project), fixture.second, firstTitle)

            XCTAssertTrue(fixture.manager.updateManagedReplacementTitle("Project A", for: project))

            XCTAssertEqual(fixture.manager.workspace(for: project), fixture.third, firstTitle)
        }
    }

    private func assertProjectRestoresAfterWelcome(
        pid: pid_t,
        in fixture: RelaunchFixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let welcome = fixture.admit(pid: pid, windowId: 511, title: "Welcome", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: welcome), fixture.second, file: file, line: line)
        _ = fixture.manager.removeWindow(pid: pid, windowId: welcome.windowId)

        let notes = fixture.admit(pid: pid, windowId: 512, title: "Notes", to: fixture.first)
        let project = fixture.admit(pid: pid, windowId: 513, title: "Project A", to: fixture.first)
        let duplicate = fixture.admit(pid: pid, windowId: 514, title: "Project A", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: notes), fixture.first, file: file, line: line)
        XCTAssertEqual(fixture.manager.workspace(for: project), fixture.second, file: file, line: line)
        XCTAssertEqual(fixture.manager.workspace(for: duplicate), fixture.first, file: file, line: line)
    }
}
