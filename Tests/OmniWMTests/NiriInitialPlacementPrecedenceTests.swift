// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class NiriInitialPlacementPrecedenceTests: XCTestCase {
    private typealias Fixture = NiriInitialPlacementFixture

    func testAbsentPolicyAndUnmatchedPolicyUseOrdinaryPlacement() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let ordinary = fixture.window()
        await fixture.admit(ordinary)
        _ = try fixture.plan()
        try fixture.assertOwnColumn(ordinary, displayMode: .normal)
        try fixture.focus(ordinary)

        try await fixture.script.load("""
        omniwm.placement({
            match = {workspace = "\(Fixture.unconfiguredWorkspaceName)"},
            workspace = "\(Fixture.secondaryName)",
            niri = {otherwise = {kind = "focused-tab"}}
        })
        """)
        let unmatched = fixture.window()
        await fixture.admit(unmatched)
        _ = try fixture.plan()

        XCTAssertEqual(fixture.manager.workspace(for: unmatched.token), fixture.source)
        try fixture.assertOwnColumn(ordinary, displayMode: .normal)
        try fixture.assertOwnColumn(unmatched, displayMode: .normal)
    }

    func testFirstMatchRedirectsFromOrdinaryWorkspaceBeforeFirstPlan() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        try await fixture.script.load("""
        omniwm.placement({
            match = {workspace = "\(Fixture.primaryName)", display = "\(fixture.primary.name)"},
            workspace = "\(Fixture.secondaryName)",
            niri = {otherwise = {kind = "own-column", tabbed = true}}
        })
        omniwm.placement({workspace = "\(Fixture.primaryName)"})
        """)

        let incoming = fixture.window()
        let prepared = try fixture.prepareLiveAdmission(incoming)
        XCTAssertEqual(prepared.workspaceId, fixture.source)
        XCTAssertNil(fixture.manager.entry(for: incoming.token))

        fixture.handler.trackPreparedCreate(prepared)

        XCTAssertEqual(fixture.manager.workspace(for: incoming.token), fixture.destination)
        XCTAssertNil(fixture.engine.findNode(for: incoming.token, in: fixture.source))
        let plan = try fixture.plan(fixture.destination)
        XCTAssertEqual(plan.monitor.monitorId, fixture.secondary.id)
        XCTAssertTrue(plan.monitor.workingFrame.contains(try plan.frame(for: incoming.token)))
        try fixture.assertOwnColumn(incoming, displayMode: .tabbed, workspace: fixture.destination)
    }

    func testConfiguredWorkspaceLabelsCanMatchAndRedirectAnOrdinaryCreate() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let sourceLabel = "Reading"
        let destinationLabel = "Writing"
        XCTAssertEqual(
            fixture.controller.setWorkspaceDisplayName(sourceLabel, forWorkspaceNamed: Fixture.primaryName), .executed
        )
        XCTAssertEqual(
            fixture.controller.setWorkspaceDisplayName(destinationLabel, forWorkspaceNamed: Fixture.secondaryName),
            .executed
        )
        try await fixture.script.load("""
        omniwm.placement({match = {workspace = "\(sourceLabel)"}, workspace = "\(destinationLabel)"})
        """)

        let incoming = fixture.window()
        let prepared = try fixture.prepareLiveAdmission(incoming)
        XCTAssertEqual(prepared.workspaceId, fixture.source)

        fixture.handler.trackPreparedCreate(prepared)

        XCTAssertEqual(fixture.manager.workspace(for: incoming.token), fixture.destination)
        try fixture.assertOwnColumnAfterPlan(incoming, workspace: fixture.destination)
    }

    func testMissingRedirectUsesOrdinaryPlacementOnceAndCreatesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let existingWorkspaces = Set(fixture.manager.workspaces.map(\.id))
        try await fixture.script.load("""
        omniwm.placement({
            workspace = "\(Fixture.unconfiguredWorkspaceName)",
            niri = {otherwise = {kind = "own-column", tabbed = true}}
        })
        omniwm.placement({workspace = "\(Fixture.secondaryName)"})
        """)

        let incoming = fixture.window()
        await fixture.admit(incoming)
        _ = try fixture.plan()

        XCTAssertEqual(fixture.manager.workspace(for: incoming.token), fixture.source)
        XCTAssertEqual(Set(fixture.manager.workspaces.map(\.id)), existingWorkspaces)
        try fixture.assertOwnColumn(incoming, displayMode: .normal)
    }

    func testExplicitWorkspaceAssignmentRemainsAuthoritativeAndForceTileStillApplies() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let assignedBundle = "org.omniwm.fixture.rule-assigned"
        let tileBundle = "org.omniwm.fixture.rule-tiled"
        try await fixture.script.load("""
        omniwm.rule({bundleId = "\(assignedBundle)", layout = "tile", assignToWorkspace = "\(Fixture.primaryName)"})
        omniwm.rule({bundleId = "\(tileBundle)", layout = "tile"})
        omniwm.placement({workspace = "\(Fixture.secondaryName)"})
        """)

        let assigned = fixture.window(bundleId: assignedBundle)
        let tiled = fixture.window(bundleId: tileBundle, subrole: kAXDialogSubrole as String)
        await fixture.admit(assigned)
        await fixture.admit(tiled)

        XCTAssertEqual(fixture.manager.workspace(for: assigned.token), fixture.source)
        XCTAssertEqual(fixture.manager.workspace(for: tiled.token), fixture.destination)
        XCTAssertEqual(fixture.manager.entry(for: assigned.token)?.mode, .tiling)
        XCTAssertEqual(fixture.manager.entry(for: tiled.token)?.mode, .tiling)
        try fixture.assertOwnColumnAfterPlan(assigned, workspace: fixture.source)
        try fixture.assertOwnColumnAfterPlan(tiled, workspace: fixture.destination)
    }

    func testFloatScratchpadAndNativeFullscreenDoNotUseThePolicy() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let floatingBundle = "org.omniwm.fixture.floating"
        let scratchpadBundle = "org.omniwm.fixture.scratchpad"
        try await fixture.script.load("""
        omniwm.rule({bundleId = "\(floatingBundle)", layout = "float"})
        omniwm.rule({bundleId = "\(scratchpadBundle)", scratchpad = 1})
        omniwm.placement({
            workspace = "\(Fixture.secondaryName)",
            niri = {otherwise = {kind = "own-column", tabbed = true}}
        })
        """)

        let floating = fixture.window(bundleId: floatingBundle)
        let scratchpad = fixture.window(bundleId: scratchpadBundle)
        let fullscreen = fixture.window(fullscreen: true)
        for window in [floating, scratchpad, fullscreen] { await fixture.admit(window) }

        XCTAssertEqual(fixture.manager.workspace(for: floating.token), fixture.source)
        XCTAssertEqual(fixture.manager.entry(for: floating.token)?.mode, .floating)
        XCTAssertEqual(fixture.manager.workspace(for: scratchpad.token), fixture.source)
        XCTAssertEqual(fixture.manager.scratchpadIndex(for: scratchpad.token), 1)
        XCTAssertEqual(fixture.manager.hiddenState(for: scratchpad.token)?.isScratchpad, true)
        XCTAssertEqual(fixture.manager.workspace(for: fullscreen.token), fixture.source)
        XCTAssertTrue(fixture.manager.tiledEntries(in: fixture.destination).isEmpty)
    }

    func testWorkspaceRedirectCanUseDwindleAndTheNiriActionDoesNothingThere() async throws {
        let fixture = try Fixture(layout: .dwindle)
        defer { fixture.stop() }
        try await fixture.script.load("""
        omniwm.placement({
            match = {workspace = "\(Fixture.secondaryName)"},
            workspace = "\(Fixture.primaryName)",
            niri = {otherwise = {kind = "own-column", tabbed = true}}
        })
        """)
        _ = fixture.manager.focusWorkspace(id: fixture.destination)
        let incoming = fixture.window(on: fixture.secondary)
        await fixture.admit(incoming)
        let plan = try fixture.plan()

        XCTAssertEqual(fixture.manager.workspace(for: incoming.token), fixture.source)
        XCTAssertEqual(plan.monitor.monitorId, fixture.primary.id)
        XCTAssertEqual(fixture.controller.dwindleEngine?.containsWindow(incoming.token, in: fixture.source), true)
        XCTAssertTrue(plan.diff.frameChanges.contains { $0.token == incoming.token })
        XCTAssertNil(fixture.engine.findNode(for: incoming.token, in: fixture.source))
    }

    func testStartupInventoryWithoutCreateContextUsesOrdinaryPlacement() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        try await fixture.script.load("""
        omniwm.placement({
            workspace = "\(Fixture.secondaryName)",
            niri = {otherwise = {kind = "own-column", tabbed = true}}
        })
        """)
        fixture.controller.layoutRefreshController.layoutState.hasCompletedInitialRefresh = false
        let incoming = fixture.window()
        XCTAssertNil(fixture.handler.pendingCreatePlacementContext(for: incoming.token.windowId))

        fixture.finishViaRescan(incoming)
        _ = try fixture.plan()

        XCTAssertEqual(fixture.manager.workspace(for: incoming.token), fixture.source)
        try fixture.assertOwnColumn(incoming, displayMode: .normal)
    }

    func testPositionedAndUnpositionedRestoreBeatThePolicyBeforeChoosingSlots() async throws {
        for positioned in [true, false] {
            let fixture = try Fixture()
            defer { fixture.stop() }
            let anchor = fixture.window()
            await fixture.admit(anchor)
            let initialPlan = try fixture.plan()
            try fixture.focus(anchor)
            let persistedAnchor = try XCTUnwrap(initialPlan.niriRestorePlacements[anchor.token])
            let restore = PersistedNiriPlacement(
                columnIndex: persistedAnchor.columnIndex + 1,
                tileIndex: persistedAnchor.tileIndex,
                column: persistedAnchor.column,
                window: persistedAnchor.window
            )
            let restoring = fixture.window()
            let incoming = fixture.window()
            let cap = [anchor, restoring].count
            try await fixture.script.load("""
            omniwm.placement({
                niri = {
                    otherwise = {kind = "own-column", tabbed = true},
                    atColumnCount = {count = \(cap), action = {kind = "focused-tab"}}
                }
            })
            """)
            fixture.beginCreate(incoming)
            fixture.beginCreate(restoring)
            await fixture.finishCreates()
            fixture.manager.setNiriRestorePlacements([
                anchor.token: persistedAnchor,
                restoring.token: positioned ? restore : restore.withoutColumnPosition
            ])

            let plan = try fixture.plan()
            let anchorColumn = try fixture.column(anchor)
            let restoredColumn = try fixture.column(restoring)
            XCTAssertEqual(try fixture.column(incoming).id, anchorColumn.id)
            XCTAssertEqual(anchorColumn.activeWindow?.token, incoming.token)
            XCTAssertEqual(fixture.engine.columns(in: fixture.source).count, cap)
            XCTAssertEqual(restoredColumn.displayMode, persistedAnchor.column.displayMode)
            XCTAssertEqual(restoredColumn.windowNodes.map(\.token), [restoring.token])
            if positioned {
                XCTAssertEqual(plan.niriRestorePlacements[restoring.token]?.columnIndex, restore.columnIndex)
            }
        }
    }

    func testBootRestoreKeepsOrdinaryAdmissionAndItsPersistedSlot() async throws {
        let bundleId = "org.omniwm.fixture.persisted-placement"
        let catalog: PersistedWindowRestoreCatalog
        let placement: PersistedNiriPlacement
        do {
            let saving = try Fixture()
            defer { saving.stop() }
            let old = saving.window(bundleId: bundleId)
            await saving.admit(old)
            let plan = try saving.plan()
            placement = try XCTUnwrap(plan.niriRestorePlacements[old.token])
            saving.manager.setNiriRestorePlacements([old.token: placement])
            saving.manager.flushPersistedWindowRestoreCatalogNow()
            catalog = saving.controller.settings.loadPersistedWindowRestoreCatalog()
            XCTAssertTrue(catalog.entries.contains { $0.identity?.windowId == old.token.windowId })
        }

        let fixture = try Fixture(bootRestoreCatalog: catalog)
        defer { fixture.stop() }
        try await fixture.script.load("""
        omniwm.placement({
            workspace = "\(Fixture.secondaryName)",
            niri = {otherwise = {kind = "own-column", tabbed = true}}
        })
        """)
        let restoring = fixture.window(bundleId: bundleId)
        let prepared = try fixture.prepareLiveAdmission(restoring)
        XCTAssertEqual(prepared.workspaceId, fixture.source)
        fixture.handler.trackPreparedCreate(prepared)

        XCTAssertEqual(fixture.manager.workspace(for: restoring.token), fixture.source)
        XCTAssertEqual(fixture.manager.restoreIntent(for: restoring.token)?.niriPlacement, placement)
        _ = try fixture.plan()
        try fixture.assertOwnColumn(restoring, displayMode: placement.column.displayMode)
    }

    func testManualTransferBeforeFirstSyncDropsTheInitialSlot() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        try await fixture.script.load("""
        omniwm.placement({niri = {otherwise = {kind = "own-column", tabbed = true}}})
        """)
        let moving = fixture.window()
        await fixture.admit(moving)
        XCTAssertEqual(fixture.manager.workspace(for: moving.token), fixture.source)

        fixture.manager.setWorkspace(for: moving.token, to: fixture.destination)
        try fixture.assertOwnColumnAfterPlan(moving, workspace: fixture.destination)

        fixture.manager.setWorkspace(for: moving.token, to: fixture.source)
        _ = try fixture.plan(fixture.destination)
        try fixture.assertOwnColumnAfterPlan(moving, workspace: fixture.source)
    }

    func testLatestSuccessfulConfigDrivesNextCreateAndNeverReassignsExistingWindows() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        try await fixture.script.load("""
        omniwm.placement({niri = {otherwise = {kind = "own-column", tabbed = true}}})
        """)
        let before = fixture.window()
        await fixture.admit(before)
        try await fixture.script.load("""
        omniwm.placement({workspace = "\(Fixture.secondaryName)"})
        """)

        _ = try fixture.plan()
        try fixture.assertOwnColumn(before, displayMode: .tabbed)
        let originalColumn = try fixture.column(before)
        let after = fixture.window()
        await fixture.admit(after)
        try fixture.assertOwnColumnAfterPlan(after, workspace: fixture.destination)

        _ = try fixture.plan()
        XCTAssertEqual(fixture.manager.workspace(for: before.token), fixture.source)
        XCTAssertTrue(try fixture.column(before) === originalColumn)
        try fixture.assertOwnColumn(before, displayMode: .tabbed)
    }
}

extension NiriInitialPlacementFixture {
    fileprivate func assertOwnColumnAfterPlan(_ window: Window, workspace: WorkspaceDescriptor.ID) throws {
        _ = try plan(workspace)
        try assertOwnColumn(window, displayMode: .normal, workspace: workspace)
    }
}
