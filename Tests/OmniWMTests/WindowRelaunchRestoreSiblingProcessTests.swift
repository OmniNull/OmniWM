// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class WindowRelaunchRestoreSiblingProcessTests: XCTestCase {
    func testWindowOfANewProcessOpensInPlaceWhileAnotherProcessOfItsAppIsOpen() throws {
        for title in ["Shell B", "Shell C"] {
            let fixture = try RelaunchFixture()
            _ = fixture.admit(pid: 941, windowId: 541, title: "Shell A", to: fixture.first)
            let closed = fixture.admit(pid: 942, windowId: 542, title: "Shell B", to: fixture.second)
            _ = fixture.manager.removeWindow(pid: closed.pid, windowId: closed.windowId)
            fixture.controller.axEventHandler.handleAppTerminated(pid: closed.pid)

            let opened = fixture.admit(pid: 943, windowId: 543, title: title, to: fixture.first)

            XCTAssertEqual(fixture.manager.workspace(for: opened), fixture.first, title)
        }
    }

    func testWindowOfANewProcessRestoresOnceTheLastProcessOfItsAppQuit() throws {
        let fixture = try RelaunchFixture()
        let earlier = fixture.admit(pid: 941, windowId: 541, title: "Shell A", to: fixture.second)
        let last = fixture.admit(pid: 942, windowId: 542, title: "Shell B", to: fixture.third)
        fixture.controller.axEventHandler.handleAppTerminated(pid: earlier.pid)
        fixture.controller.axEventHandler.handleAppTerminated(pid: last.pid)

        let opened = fixture.admit(pid: 943, windowId: 543, title: "Shell C", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: opened), fixture.third)
    }

    func testWindowRestoresAfterARebootThatFollowedAnotherProcessOfItsAppQuitting() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 941, windowId: 541, title: "", to: session.second)
        _ = session.admit(pid: 942, windowId: 542, title: "", to: session.third)
        session.controller.axEventHandler.handleAppTerminated(pid: 942)
        XCTAssertEqual(session.savedWorkspaceNames(ofPid: 942), [])
        let catalog = session.controller.settings.loadPersistedWindowRestoreCatalog()

        let fixture = try RelaunchFixture(bootRestoreCatalog: catalog)
        let reopened = fixture.admit(pid: 951, windowId: 551, title: "", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: reopened), fixture.second)
    }
}
