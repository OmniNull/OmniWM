// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class WindowRelaunchRestoreTests: XCTestCase {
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

    func testRelaunchedWindowKeepsItsSavedColumnWidthWhenNewWindowsOpenAtAppWidth() throws {
        let fixture = try RelaunchFixture()
        fixture.controller.settings.niri.opensNewWindowsAtAppWidth = true
        fixture.controller.applyNiriStripPolicies()
        fixture.controller.axEventHandler.frameObservations.observedFrame = { _ in
            CGRect(x: 0, y: 0, width: 360, height: 240)
        }
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        fixture.layout(fixture.second)
        try fixture.setColumnSizing(Self.fullWidth, of: old, in: fixture.second)

        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Thread A", to: fixture.first)
        fixture.engine?.noteOpeningWindow(relaunched)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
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

    func testHydratedWindowIsNotMovedAgainWhenItsTitleLaterMatchesAnotherSavedWindow() throws {
        let session = try RelaunchFixture()
        _ = session.admit(pid: 921, windowId: 521, title: "Alpha", to: session.second)
        _ = session.admit(pid: 921, windowId: 522, title: "Beta", to: session.third)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(bootRestoreCatalog: session.controller.settings
            .loadPersistedWindowRestoreCatalog())
        let relaunched = fixture.admit(pid: 922, windowId: 523, title: "Beta", to: fixture.first)
        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.third)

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
        fixture.clock.now += .seconds(60)
        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Launch", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.first)
    }

    func testOnlyTheWindowOpenAtQuitRestoresWhenAnotherClosedLongBefore() throws {
        let fixture = try RelaunchFixture()
        let closedEarlier = fixture.admit(pid: 901, windowId: 501, title: "Alpha", to: fixture.second)
        _ = fixture.admit(pid: 901, windowId: 502, title: "Beta", to: fixture.third)

        _ = fixture.manager.removeWindow(pid: closedEarlier.pid, windowId: closedEarlier.windowId)
        fixture.clock.now += .seconds(60)
        fixture.controller.axEventHandler.handleAppTerminated(pid: closedEarlier.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Launch", to: fixture.first)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.third)
    }

    func testTerminatedAppRestoresAfterOmniWMRestartsWithADifferentTitle() throws {
        let session = try RelaunchFixture()
        let old = session.admit(pid: 901, windowId: 501, title: "Thread A", to: session.second)
        session.layout(session.second)
        try session.setColumnSizing(Self.fullWidth, of: old, in: session.second)
        session.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        session.manager.flushPersistedWindowRestoreCatalogNow()

        let fixture = try RelaunchFixture(bootRestoreCatalog: session.controller.settings
            .loadPersistedWindowRestoreCatalog())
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

        XCTAssertEqual(fixture.savedWorkspaceNames(ofPid: old.pid), ["2"])
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Launch", to: fixture.first)
        XCTAssertEqual(fixture.savedWorkspaceNames(ofPid: old.pid), [])
        XCTAssertEqual(fixture.savedWorkspaceNames(ofPid: relaunched.pid), ["2"])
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

        let fixture = try RelaunchFixture(bootRestoreCatalog: session.controller.settings
            .loadPersistedWindowRestoreCatalog())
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
}

@MainActor
private final class ManualClock {
    var now = ContinuousClock.now
}

@MainActor
private struct RelaunchFixture {
    let controller: WMController
    let first: WorkspaceDescriptor.ID
    let second: WorkspaceDescriptor.ID
    let third: WorkspaceDescriptor.ID
    let clock = ManualClock()

    var manager: WorkspaceManager {
        controller.workspaceManager
    }

    var engine: NiriLayoutEngine? {
        controller.niriEngine
    }

    init(bootRestoreCatalog: PersistedWindowRestoreCatalog? = nil) throws {
        controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMWindowRelaunchRestore",
            bootRestoreCatalog: bootRestoreCatalog
        )
        let manager = controller.workspaceManager
        first = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        second = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        third = try XCTUnwrap(manager.workspaceId(for: "3", createIfMissing: true))
        controller.niriLayoutHandler.enableNiriLayout()
        let clock = clock
        manager.persistedRestoreCatalogStore.now = { clock.now }
    }

    func admit(
        pid: pid_t,
        windowId: Int,
        title: String,
        bundleId: String = "com.example.relaunch",
        to workspaceId: WorkspaceDescriptor.ID
    ) -> WindowToken {
        manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId,
            managedReplacementMetadata: metadata(title: title, bundleId: bundleId, workspaceId: workspaceId)
        )
    }

    func metadata(
        title: String,
        bundleId: String = "com.example.relaunch",
        workspaceId: WorkspaceDescriptor.ID
    ) -> ManagedReplacementMetadata {
        ManagedReplacementMetadata(
            bundleId: bundleId,
            workspaceId: workspaceId,
            mode: .tiling,
            role: kAXWindowRole as String,
            subrole: kAXStandardWindowSubrole as String,
            title: title,
            windowLevel: 0,
            parentWindowId: nil,
            frame: nil
        )
    }

    func layout(_ workspaceId: WorkspaceDescriptor.ID, capturingPlacements: Bool = true) {
        let placements = manager.withBatchedLayoutBuild {
            controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [workspaceId])
        }.first?.niriRestorePlacements ?? [:]
        if capturingPlacements {
            manager.setNiriRestorePlacements(placements)
        }
    }

    func stack(_ token: WindowToken, into anchor: WindowToken, in workspaceId: WorkspaceDescriptor.ID) throws {
        let engine = try XCTUnwrap(engine)
        let window = try XCTUnwrap(engine.findNode(for: token, in: workspaceId))
        let anchorNode = try XCTUnwrap(engine.findNode(for: anchor, in: workspaceId))
        let column = try XCTUnwrap(engine.column(of: anchorNode))
        var state = ViewportState()
        XCTAssertTrue(manager.withEngineMutationScope {
            engine.consumeWindow(
                window, into: column, enteringFrom: .down, context: interactionContext(workspaceId), state: &state
            )
        })
    }

    func moveColumn(containing token: WindowToken, to index: Int, in workspaceId: WorkspaceDescriptor.ID) throws {
        let engine = try XCTUnwrap(engine)
        let node = try XCTUnwrap(engine.findNode(for: token, in: workspaceId))
        let column = try XCTUnwrap(engine.column(of: node))
        var state = ViewportState()
        XCTAssertTrue(manager.withEngineMutationScope {
            engine.moveColumn(
                column, target: .index(index + 1), context: interactionContext(workspaceId), state: &state
            )
        })
    }

    private func interactionContext(_ workspaceId: WorkspaceDescriptor.ID) -> NiriInteractionContext {
        NiriInteractionContext(
            workspaceId: workspaceId,
            motion: .disabled,
            workingFrame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            gaps: 0,
            orientation: .horizontal
        )
    }

    func setColumnSizing(
        _ state: NiriContainerSizingState,
        of token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID
    ) throws {
        let engine = try XCTUnwrap(engine)
        let node = try XCTUnwrap(engine.findNode(for: token, in: workspaceId))
        let column = try XCTUnwrap(engine.column(of: node))
        manager.withEngineMutationScope {
            column.width = state.width
            column.presetWidthIdx = state.presetWidthIndex
            column.isFullWidth = state.isFullWidth
            column.savedWidth = state.savedWidth
            column.hasManualSingleWindowWidthOverride = state.hasManualSingleWindowWidthOverride
            column.height = state.height
            column.isFullHeight = state.isFullHeight
            column.savedHeight = state.savedHeight
            column.hasManualSingleWindowHeightOverride = state.hasManualSingleWindowHeightOverride
        }
    }

    func columnTokens(containing token: WindowToken, in workspaceId: WorkspaceDescriptor.ID) -> [WindowToken] {
        guard let engine,
              let node = engine.findNode(for: token, in: workspaceId)
        else { return [] }
        return engine.column(of: node)?.windowNodes.map(\.token) ?? []
    }

    func savedWorkspaceNames(ofPid pid: pid_t) -> [String] {
        manager.flushPersistedWindowRestoreCatalogNow()
        return controller.settings.loadPersistedWindowRestoreCatalog().entries
            .filter { $0.identity?.pid == pid }
            .map(\.restoreIntent.workspaceName)
    }

    func relaunchAfterQuittingTwoWindows() -> WindowToken {
        _ = admit(pid: 921, windowId: 521, title: "Alpha", to: second)
        _ = admit(pid: 921, windowId: 522, title: "Beta", to: third)
        controller.axEventHandler.handleAppTerminated(pid: 921)
        return admit(pid: 922, windowId: 523, title: "Launch", to: first)
    }
}
