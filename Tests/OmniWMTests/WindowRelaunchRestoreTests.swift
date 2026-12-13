// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class WindowRelaunchRestoreTests: XCTestCase {
    private static let boundaryStep: Duration = .nanoseconds(1)

    private static let fullWidth = NiriContainerSizingState(
        width: .fixed(730),
        presetWidthIndex: 2,
        isFullWidth: true,
        savedWidth: .proportion(0.6),
        hasManualSingleWindowWidthOverride: false
    )

    func testRelaunchAfterWindowDestroyThenTerminateRestoresWorkspaceAndColumnWidth() throws {
        let fixture = try RelaunchFixture()
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        let neighbour = fixture.admit(
            pid: 902, windowId: 502, title: "Neighbour", bundleId: "com.example.neighbour", to: fixture.second
        )
        fixture.layout(fixture.second)
        try fixture.setColumnSizing(Self.fullWidth, of: old, in: fixture.second)

        _ = fixture.manager.removeWindow(pid: old.pid, windowId: old.windowId)
        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        fixture.layout(fixture.second)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "T3 Code (Nightly)", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
        XCTAssertEqual(fixture.columnTokens(containing: relaunched, in: fixture.second), [relaunched])
        XCTAssertEqual(fixture.columnTokens(containing: neighbour, in: fixture.second), [neighbour])
    }

    func testRelaunchAfterTerminateRemovesTheWindowRestoresWorkspaceAndColumnWidth() throws {
        let fixture = try RelaunchFixture()
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        let neighbour = fixture.admit(
            pid: 902, windowId: 502, title: "Neighbour", bundleId: "com.example.neighbour", to: fixture.second
        )
        fixture.layout(fixture.second)
        try fixture.setColumnSizing(Self.fullWidth, of: old, in: fixture.second)

        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        XCTAssertNil(fixture.manager.entry(for: old))
        fixture.layout(fixture.second)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "T3 Code (Nightly)", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
        XCTAssertEqual(fixture.columnTokens(containing: relaunched, in: fixture.second), [relaunched])
        XCTAssertEqual(fixture.columnTokens(containing: neighbour, in: fixture.second), [neighbour])
    }

    func testWindowThatSharedAColumnReturnsAsItsOwnColumnAfterTheColumnsMove() throws {
        let fixture = try RelaunchFixture()
        let anchor = fixture.admit(
            pid: 902, windowId: 502, title: "Anchor", bundleId: "com.example.anchor", to: fixture.second
        )
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        let other = fixture.admit(
            pid: 904, windowId: 504, title: "Other", bundleId: "com.example.other", to: fixture.second
        )
        fixture.layout(fixture.second)
        try fixture.stack(old, into: anchor, in: fixture.second)
        fixture.layout(fixture.second)
        try fixture.setColumnSizing(Self.fullWidth, of: old, in: fixture.second)
        let sharedColumn = try XCTUnwrap(fixture.engine?.persistedPlacement(for: old, in: fixture.second)).columnIndex

        _ = fixture.manager.removeWindow(pid: old.pid, windowId: old.windowId)
        fixture.layout(fixture.second)
        try fixture.moveColumn(containing: other, to: sharedColumn, in: fixture.second)
        fixture.layout(fixture.second)
        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "T3 Code (Nightly)", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.columnTokens(containing: relaunched, in: fixture.second), [relaunched])
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
        XCTAssertEqual(fixture.columnTokens(containing: anchor, in: fixture.second), [anchor])
        XCTAssertEqual(fixture.columnTokens(containing: other, in: fixture.second), [other])
    }

    func testWindowSavedWhileOpenKeepsItsColumnWidthBesideAWindowWithoutASavedPlacement() throws {
        let session = try RelaunchFixture()
        let old = session.admit(pid: 901, windowId: 501, title: "Thread A", to: session.second)
        session.layout(session.second)
        try session.setColumnSizing(Self.fullWidth, of: old, in: session.second)
        session.layout(session.second)
        session.manager.flushPersistedWindowRestoreCatalogNow()
        let catalog = session.controller.settings.loadPersistedWindowRestoreCatalog()
        XCTAssertNil(catalog.entries.first?.restoreIntent.detachedNiriContainerSizingState)

        let fixture = try RelaunchFixture(bootRestoreCatalog: catalog)
        _ = fixture.admit(
            pid: 950, windowId: 550, title: "Unrelated", bundleId: "com.example.unrelated", to: fixture.second
        )
        fixture.layout(fixture.second, capturingPlacements: false)
        let relaunched = fixture.admit(pid: 911, windowId: 511, title: "T3 Code (Nightly)", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
        XCTAssertNil(fixture.manager.restoreIntent(for: relaunched)?.detachedNiriContainerSizingState)
    }

    func testRebootedWindowReturnsAsItsOwnColumnWhenItsSavedColumnIsTaken() throws {
        let session = try RelaunchFixture()
        let old = session.admit(pid: 901, windowId: 501, title: "Thread A", to: session.second)
        session.layout(session.second)
        try session.setColumnSizing(Self.fullWidth, of: old, in: session.second)
        session.layout(session.second)
        session.manager.flushPersistedWindowRestoreCatalogNow()
        let catalog = session.controller.settings.loadPersistedWindowRestoreCatalog()
        XCTAssertEqual(catalog.entries.first?.restoreIntent.niriPlacement?.columnIndex, 0)

        for title in ["Thread A", "T3 Code (Nightly)"] {
            let fixture = try RelaunchFixture(bootRestoreCatalog: catalog)
            let other = fixture.admit(
                pid: 950, windowId: 550, title: "Other", bundleId: "com.example.other", to: fixture.second
            )
            fixture.layout(fixture.second)
            XCTAssertEqual(fixture.manager.restoreIntent(for: other)?.niriPlacement?.columnIndex, 0)
            let relaunched = fixture.admit(pid: 911, windowId: 511, title: title, to: fixture.first)

            XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second, title)
            fixture.layout(fixture.second)
            XCTAssertEqual(fixture.columnTokens(containing: relaunched, in: fixture.second), [relaunched], title)
            XCTAssertEqual(fixture.columnTokens(containing: other, in: fixture.second), [other], title)
            XCTAssertEqual(
                fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth, title
            )
        }
    }

    func testWindowRestoredUnderAnotherTitleIsNotMovedAgainWhenItsTitleLaterMatchesTheSavedOne() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 921, windowId: 521, title: "Alpha", to: session.second)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(
            bootRestoreCatalog: session.controller.settings
                .loadPersistedWindowRestoreCatalog()
        )
        let relaunched = fixture.admit(pid: 922, windowId: 523, title: "Launch", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.manager.setWorkspace(for: relaunched, to: fixture.third)

        XCTAssertTrue(fixture.manager.updateManagedReplacementTitle("Alpha", for: relaunched))

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.third)
        let alpha = fixture.admit(pid: 922, windowId: 524, title: "Alpha", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: alpha), fixture.second)
    }

    func testWindowReopenedByTheSameRunningProcessUsesDefaultPlacement() throws {
        let fixture = try RelaunchFixture()
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        fixture.layout(fixture.second)
        try fixture.setColumnSizing(Self.fullWidth, of: old, in: fixture.second)

        _ = fixture.manager.removeWindow(pid: old.pid, windowId: old.windowId)
        let reopened = fixture.admit(pid: old.pid, windowId: 504, title: "Thread A", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: reopened), fixture.first)
        fixture.layout(fixture.first)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: reopened, in: fixture.first)?.isFullWidth, false)
    }

    func testWindowClosedLongBeforeTheQuitIsNotRestored() throws {
        let fixture = try RelaunchFixture()
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)

        _ = fixture.manager.removeWindow(pid: old.pid, windowId: old.windowId)
        fixture.clock.now += PersistedRestoreCatalogStore.departedWindowGracePeriod + Self.boundaryStep
        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Launch", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.first)
    }

    func testOnlyTheWindowOpenAtQuitRestoresWhenAnotherClosedLongBefore() throws {
        let fixture = try RelaunchFixture()
        let closedEarlier = fixture.admit(pid: 901, windowId: 501, title: "Alpha", to: fixture.second)
        _ = fixture.admit(pid: 901, windowId: 502, title: "Beta", to: fixture.third)

        _ = fixture.manager.removeWindow(pid: closedEarlier.pid, windowId: closedEarlier.windowId)
        fixture.clock.now += PersistedRestoreCatalogStore.departedWindowGracePeriod + Self.boundaryStep
        fixture.controller.axEventHandler.handleAppTerminated(pid: closedEarlier.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Launch", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.third)
    }

    func testQuitAppsWindowIsSavedWithoutItsDwindleTreePlacement() throws {
        let fixture = try RelaunchFixture()
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        fixture.manager.setDwindleRestorePlacements(
            [old: PersistedDwindlePlacement(steps: [], memberIndex: 0, isActiveMember: true)]
        )
        XCTAssertNotNil(fixture.manager.restoreIntent(for: old)?.dwindlePlacement)

        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        fixture.manager.flushPersistedWindowRestoreCatalogNow()
        let saved = fixture.controller.settings.loadPersistedWindowRestoreCatalog().entries

        XCTAssertEqual(saved.map(\.restoreIntent.workspaceName), [try fixture.name(of: fixture.second)])
        XCTAssertEqual(saved.map(\.restoreIntent.dwindlePlacement), [nil])
    }

    func testRebootedWindowKeepsItsDwindleTreePlacementOnlyWhenItsTitleStillMatches() throws {
        let session = try RelaunchFixture()
        let old = session.admit(pid: 901, windowId: 501, title: "Thread A", to: session.second)
        let placement = PersistedDwindlePlacement(steps: [], memberIndex: 0, isActiveMember: true)
        session.manager.setDwindleRestorePlacements([old: placement])
        session.manager.flushPersistedWindowRestoreCatalogNow()
        let catalog = session.controller.settings.loadPersistedWindowRestoreCatalog()

        for (title, restored) in [("Thread A", placement), ("T3 Code (Nightly)", nil)] {
            let fixture = try RelaunchFixture(bootRestoreCatalog: catalog)
            let reopened = fixture.admit(pid: 911, windowId: 511, title: title, to: fixture.first)

            XCTAssertEqual(fixture.manager.workspace(for: reopened), fixture.second, title)
            XCTAssertEqual(fixture.manager.restoreIntent(for: reopened)?.dwindlePlacement, restored, title)
        }
    }

    func testAppStartedAgainWithinTheRelaunchClaimPeriodRestoresItsWindowsWorkspace() throws {
        let fixture = try RelaunchFixture()
        let relaunched = fixture.relaunch(after: PersistedRestoreCatalogStore.relaunchClaimPeriod)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
    }

    func testAppStartedAgainAfterTheRelaunchClaimPeriodOpensWhereANewWindowWould() throws {
        let fixture = try RelaunchFixture()
        let relaunched = fixture.relaunch(after: PersistedRestoreCatalogStore.relaunchClaimPeriod + Self.boundaryStep)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.first)
    }

    func testSavedDepartureRestoresWithADifferentTitleAfterOmniWMRestartsAndTheClaimPeriodExpires() throws {
        let session = try RelaunchFixture()
        let old = session.admit(pid: 901, windowId: 501, title: "Thread A", to: session.second)
        session.layout(session.second)
        try session.setColumnSizing(Self.fullWidth, of: old, in: session.second)
        session.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        session.manager.flushPersistedWindowRestoreCatalogNow()
        session.clock.now += PersistedRestoreCatalogStore.relaunchClaimPeriod + Self.boundaryStep
        XCTAssertTrue(session.manager.persistedRestoreCatalogStore.claimableDepartedEntries.isEmpty)

        let fixture = try RelaunchFixture(
            bootRestoreCatalog: session.controller.settings
                .loadPersistedWindowRestoreCatalog()
        )
        let relaunched = fixture.admit(pid: 911, windowId: 511, title: "T3 Code (Nightly)", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
    }

    func testTwoSavedWindowsOfTheSameKindWithoutATitleMatchAreNotRestored() throws {
        let fixture = try RelaunchFixture()
        let relaunched = fixture.relaunchAfterQuittingTwoWindows()

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.first)
    }

    func testSightedWindowIsNotMovedWhenItsTitleLaterMatchesASavedWindow() throws {
        let fixture = try RelaunchFixture()
        let relaunched = fixture.relaunchAfterQuittingTwoWindows()
        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.first)

        XCTAssertTrue(fixture.manager.updateManagedReplacementTitle("Alpha", for: relaunched))

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.first)
    }

    func testTerminatedAppWindowStaysInTheSavedCatalogUntilItsRelaunchClaimsIt() throws {
        let fixture = try RelaunchFixture()
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)

        _ = fixture.manager.removeWindow(pid: old.pid, windowId: old.windowId)
        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)

        XCTAssertEqual(fixture.savedWorkspaceNames(ofPid: old.pid), [try fixture.name(of: fixture.second)])
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Launch", to: fixture.first)
        XCTAssertEqual(fixture.savedWorkspaceNames(ofPid: old.pid), [])
        XCTAssertEqual(fixture.savedWorkspaceNames(ofPid: relaunched.pid), [try fixture.name(of: fixture.second)])
    }

    func testSecondWindowOfARelaunchedAppDoesNotTakeTheOtherSavedPlacementWithoutATitleMatch() throws {
        let fixture = try RelaunchFixture()
        _ = fixture.admit(pid: 921, windowId: 521, title: "Alpha", to: fixture.second)
        _ = fixture.admit(pid: 921, windowId: 522, title: "Beta", to: fixture.third)
        fixture.controller.axEventHandler.handleAppTerminated(pid: 921)

        let beta = fixture.admit(pid: 922, windowId: 523, title: "Beta", to: fixture.first)
        let untitled = fixture.admit(pid: 922, windowId: 524, title: "Launch", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: beta), fixture.third)
        XCTAssertEqual(fixture.manager.workspace(for: untitled), fixture.first)
    }

    func testTitledWindowClaimsItsSavedPlacementBesideAnUntitledSibling() throws {
        let fixture = try RelaunchFixture()
        _ = fixture.admit(pid: 921, windowId: 521, title: "Alpha", to: fixture.second)
        _ = fixture.admit(pid: 921, windowId: 522, title: "", to: fixture.third)
        fixture.controller.axEventHandler.handleAppTerminated(pid: 921)

        let alpha = fixture.admit(pid: 922, windowId: 523, title: "Alpha", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: alpha), fixture.second)
    }

    func testLoneUntitledSavedWindowIsClaimedByALoneRelaunchedWindow() throws {
        let fixture = try RelaunchFixture()
        _ = fixture.admit(pid: 921, windowId: 521, title: "", to: fixture.second)
        fixture.controller.axEventHandler.handleAppTerminated(pid: 921)

        let relaunched = fixture.admit(pid: 922, windowId: 523, title: "Launch", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
    }

    func testRunningProcessWindowDoesNotTakeASiblingsPlacementAfterOmniWMRestarts() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 931, windowId: 531, title: "Alpha", to: session.second)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(
            bootRestoreCatalog: session.controller.settings
                .loadPersistedWindowRestoreCatalog()
        )
        let unsaved = fixture.admit(pid: 931, windowId: 532, title: "Launch", to: fixture.first)
        let saved = fixture.admit(pid: 931, windowId: 531, title: "Alpha", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: unsaved), fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: saved), fixture.second)
    }

    func testRekeyedWindowIsNotMovedWhenAnotherProcessOfItsAppQuits() throws {
        let fixture = try RelaunchFixture()
        _ = fixture.admit(pid: 921, windowId: 521, title: "Alpha", to: fixture.second)
        let live = fixture.admit(pid: 922, windowId: 523, title: "Launch", to: fixture.first)
        fixture.controller.axEventHandler.handleAppTerminated(pid: 921)

        let rekeyed = WindowToken(pid: 922, windowId: 524)
        XCTAssertNotNil(fixture.manager.rekeyWindow(
            from: live,
            to: rekeyed,
            newAXRef: AXWindowRef(element: AXUIElementCreateApplication(rekeyed.pid), windowId: rekeyed.windowId),
            managedReplacementMetadata: fixture.metadata(title: "Launch", workspaceId: fixture.first)
        ))

        XCTAssertEqual(fixture.manager.workspace(for: rekeyed), fixture.first)
    }

    func testRelaunchRestoreBeatsTheInitialPlacementPolicy() async throws {
        let bundleId = "org.omniwm.fixture.relaunched"
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        fixture.controller.settings.workspaces.restoreReopenedAppWindows = true
        let old = fixture.window(bundleId: bundleId)
        await fixture.admit(old)
        _ = try fixture.plan()
        fixture.handler.handleAppTerminated(pid: old.token.pid)
        try await fixture.script.load("""
        omniwm.placement({niri = {otherwise = {kind = "own-column", tabbed = true}}})
        """)

        let relaunched = fixture.window(bundleId: bundleId)
        try fixture.handler.trackPreparedCreate(fixture.prepareLiveAdmission(relaunched))
        _ = try fixture.plan()

        XCTAssertEqual(fixture.manager.workspace(for: relaunched.token), fixture.source)
        try fixture.assertOwnColumn(relaunched, displayMode: .normal)
    }

    func testAppStartedAgainWithinTheRelaunchClaimPeriodOpensWhereANewWindowWouldWhileTheSwitchIsOff() throws {
        let fixture = try RelaunchFixture(restoresReopenedApps: false)
        let relaunched = fixture.relaunch(after: PersistedRestoreCatalogStore.relaunchClaimPeriod)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.first)
    }

    func testQuitAppsWindowIsNotSavedWhileTheSwitchIsOff() throws {
        let fixture = try RelaunchFixture(restoresReopenedApps: false)
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)

        _ = fixture.manager.removeWindow(pid: old.pid, windowId: old.windowId)
        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)

        XCTAssertEqual(fixture.savedWorkspaceNames(ofPid: old.pid), [])
    }

    func testRenamedWindowStaysButItsSavedTitleRestoresAfterARestartWhileTheSwitchIsOff() throws {
        let session = try RelaunchFixture(restoresReopenedApps: false)
        let saved = session.admit(pid: 901, windowId: 501, title: "Thread A", to: session.second)
        XCTAssertEqual(session.savedWorkspaceNames(ofPid: saved.pid), [try session.name(of: session.second)])

        let fixture = try RelaunchFixture(
            bootRestoreCatalog: session.controller.settings.loadPersistedWindowRestoreCatalog(),
            restoresReopenedApps: false
        )
        let renamed = fixture.admit(pid: 911, windowId: 511, title: "T3 Code (Nightly)", to: fixture.first)
        let titled = fixture.admit(pid: 911, windowId: 512, title: "Thread A", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: renamed), fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: titled), fixture.second)
    }
}
