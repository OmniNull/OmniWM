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

    func testWindowKeepsItsSavedWorkspaceAfterAnotherProcessOfItsAppQuitSinceTheReboot() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 941, windowId: 541, title: "Alpha", to: session.second)
        _ = session.admit(pid: 942, windowId: 542, title: "Beta", to: session.third)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(bootRestoreCatalog: session.controller.settings
            .loadPersistedWindowRestoreCatalog())
        let alpha = fixture.admit(pid: 951, windowId: 551, title: "Alpha", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: alpha), fixture.second)
        fixture.controller.axEventHandler.handleAppTerminated(pid: alpha.pid)

        let beta = fixture.admit(pid: 952, windowId: 552, title: "Beta", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: beta), fixture.third)
    }

    func testUntitledWindowKeepsItsSavedWorkspaceAfterATitledWindowOfItsAppQuitSinceTheReboot() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 941, windowId: 541, title: "Alpha", to: session.second)
        _ = session.admit(pid: 942, windowId: 542, title: "", to: session.third)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(bootRestoreCatalog: session.controller.settings
            .loadPersistedWindowRestoreCatalog())
        let alpha = fixture.admit(pid: 951, windowId: 551, title: "Alpha", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: alpha), fixture.second)
        fixture.controller.axEventHandler.handleAppTerminated(pid: alpha.pid)

        let untitled = fixture.admit(pid: 952, windowId: 552, title: "", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: untitled), fixture.third)
    }

    func testStillRunningWindowKeepsItsWorkspaceWhenItsTwinInstanceQuitsBeforeOmniWMFindsIt() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 941, windowId: 541, title: "Shell", to: session.second)
        _ = session.admit(pid: 942, windowId: 542, title: "Shell", to: session.third)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(bootRestoreCatalog: session.controller.settings
            .loadPersistedWindowRestoreCatalog())
        let found = fixture.admit(pid: 941, windowId: 541, title: "Shell", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: found), fixture.second)
        fixture.controller.axEventHandler.handleAppTerminated(pid: found.pid)

        let foundLater = fixture.admit(pid: 942, windowId: 542, title: "Shell", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: foundLater), fixture.third)
    }

    func testWindowSeenBeforeAnythingWasSavedStaysWhenItsTwinInstanceQuitsLater() throws {
        let fixture = try RelaunchFixture()
        let running = fixture.admit(pid: 941, windowId: 541, title: "Shell", to: fixture.first)
        let twin = fixture.admit(pid: 942, windowId: 542, title: "Shell", to: fixture.second)
        fixture.controller.axEventHandler.handleAppTerminated(pid: twin.pid)

        XCTAssertTrue(fixture.manager.updateManagedReplacementTitle("Shell 2", for: running))

        XCTAssertEqual(fixture.manager.workspace(for: running), fixture.first)
    }
}
