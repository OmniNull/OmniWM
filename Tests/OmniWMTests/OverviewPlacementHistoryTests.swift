// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

extension OverviewDragSessionRegressionTests {
    func testOverviewPlacementHistoryNiriLocalStackFollowedByTransferAndBranch() async throws {
        let fixture = try makeFixture(layouts: [.niri, .niri])
        let firstId = fixture.workspaceIds[0]
        let secondId = fixture.workspaceIds[1]
        let moved = try placementWindow(1, in: firstId, fixture)
        let anchor = try placementWindow(2, in: firstId, fixture)
        let peer = try placementWindow(3, in: secondId, fixture)
        let overview = try prepareDragOverview(fixture).overview
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        func order(_ id: WorkspaceDescriptor.ID) -> [[WindowToken]] {
            engine.columns(in: id).map { $0.windowNodes.map(\.token) }
        }
        let original = order(firstId)
        let stack = OverviewDragTarget.niriWindowInsert(workspaceId: firstId, targetHandle: anchor, position: .before)
        let transfer = OverviewDragTarget.niriWindowInsert(workspaceId: secondId, targetHandle: peer, position: .after)
        XCTAssertNotNil(overview.placeWindow(moved, at: stack))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(order(firstId), [[anchor.id, moved.id]])
        XCTAssertNil(overview.placeWindow(moved, at: stack))
        XCTAssertNotNil(overview.placeWindow(moved, at: transfer))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(order(secondId), [[moved.id, peer.id]])
        overview.input.updateSearchQuery("no match")
        XCTAssertEqual(overview.stepPlacementHistory(redo: false)?.destinationWorkspaceId, firstId)
        XCTAssertTrue(overview.input.searchQuery.isEmpty)
        XCTAssertEqual(overview.selectedWindowHandle, moved)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(order(firstId), [[anchor.id, moved.id]])
        XCTAssertEqual(order(secondId), [[peer.id]])
        XCTAssertEqual(overview.stepPlacementHistory(redo: false)?.selectedHandle, moved)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(order(firstId), original)
        XCTAssertNil(overview.stepPlacementHistory(redo: false))
        XCTAssertEqual(overview.stepPlacementHistory(redo: true)?.selectedHandle, moved)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(order(firstId), [[anchor.id, moved.id]])
        XCTAssertEqual(overview.stepPlacementHistory(redo: true)?.destinationWorkspaceId, secondId)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(order(secondId), [[moved.id, peer.id]])
        XCTAssertEqual(overview.selectedWindowHandle, moved)
        XCTAssertNotNil(overview.stepPlacementHistory(redo: false))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertNotNil(overview.placeWindow(moved, at: .niriColumnInsert(workspaceId: secondId, insertIndex: 0)))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(order(secondId), [[moved.id], [peer.id]])
        XCTAssertNil(overview.stepPlacementHistory(redo: true))
        XCTAssertEqual(fixture.focusRecorder.calls, 0)
    }

    func testOverviewPlacementOnNameLandsAfterTheRememberedColumn() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try makeFixture(layouts: [layout, .niri])
            let source = fixture.workspaceIds[0]
            let destination = fixture.workspaceIds[1]
            let moved = try placementWindow(1, in: source, fixture)
            let anchor = try placementWindow(2, in: destination, fixture)
            let last = try placementWindow(3, in: destination, fixture)
            let overview = try prepareDragOverview(fixture).overview
            let engine = try XCTUnwrap(fixture.controller.niriEngine)
            let node = try XCTUnwrap(engine.findNode(for: anchor, in: destination))
            let manager = fixture.controller.workspaceManager
            manager.withNiriViewportState(for: destination) { state in
                state.selectedNodeId = node.id
                state.activeColumnIndex = 0
            }
            XCTAssertNotNil(overview.placeWindow(moved, at: .workspaceMove(workspaceId: destination)))
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertEqual(engine.columns(in: destination).map { $0.windowNodes.map(\.token) }, [
                [anchor.id], [moved.id], [last.id]
            ])
            XCTAssertEqual(overview.stepPlacementHistory(redo: false)?.selectedHandle, moved)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertEqual(manager.workspace(for: moved.id), source)
        }
    }

    func testOverviewPlacementHistoryRetainsNewWorkspaceForRedo() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try makeFixture(layouts: [layout])
            let source = fixture.workspaceIds[0]
            let moved = try placementWindow(1, in: source, fixture)
            let manager = fixture.controller.workspaceManager
            let overview = fixture.controller.windowActionHandler.overviewController
            overview.prepareOpenState()
            overview.onAnimationComplete(state: .open)
            defer { fixture.controller.windowActionHandler.invalidateOverviewDeferredActionsForServiceStop() }
            XCTAssertTrue(fixture.controller.isOverviewOpen())
            let destination = try XCTUnwrap(
                overview.placeWindow(moved, at: .newWorkspace(monitorId: fixture.monitor.id))?.destinationWorkspaceId
            )
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertEqual(manager.workspace(for: moved.id), destination)
            XCTAssertEqual(overview.stepPlacementHistory(redo: false)?.destinationWorkspaceId, source)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertEqual(manager.workspace(for: moved.id), source)
            XCTAssertEqual(overview.selectedWindowHandle, moved)
            XCTAssertNotNil(manager.descriptor(for: destination))
            XCTAssertTrue(manager.entries(in: destination).isEmpty)
            XCTAssertEqual(overview.stepPlacementHistory(redo: true)?.destinationWorkspaceId, destination)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertEqual(manager.workspace(for: moved.id), destination)
            XCTAssertEqual(overview.selectedWindowHandle, moved)
            XCTAssertEqual(fixture.focusRecorder.calls, 0)
        }
    }

    func testOverviewPlacementHistoryMovesBetweenEnginesInSequence() async throws {
        let fixture = try makeFixture(layouts: [.niri, .dwindle, .niri])
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let firstId = fixture.workspaceIds[0]
        let secondId = fixture.workspaceIds[1]
        let thirdId = fixture.workspaceIds[2]
        let moved = try placementWindow(1, in: firstId, fixture)
        let middle = try placementWindow(2, in: secondId, fixture)
        let last = try placementWindow(3, in: thirdId, fixture)
        let overview = try prepareDragOverview(fixture).overview
        XCTAssertNotNil(overview.placeWindow(
            moved, at: .dwindleInsert(workspaceId: secondId, targetHandle: middle, direction: .down)
        ))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertNotNil(overview.placeWindow(
            moved, at: .niriWindowInsert(workspaceId: thirdId, targetHandle: last, position: .before)
        ))
        XCTAssertNil(overview.stepPlacementHistory(redo: false))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        let niri = try XCTUnwrap(controller.niriEngine)
        XCTAssertEqual(niri.columns(in: thirdId).map { $0.windowNodes.map(\.token) }, [[last.id, moved.id]])
        for (redo, expected) in [(false, secondId), (false, firstId), (true, secondId), (true, thirdId)] {
            XCTAssertEqual(overview.stepPlacementHistory(redo: redo)?.destinationWorkspaceId, expected)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
            XCTAssertEqual(manager.workspace(for: moved.id), expected)
            XCTAssertEqual(overview.selectedWindowHandle, moved)
            XCTAssertEqual(manager.activeWorkspace(on: fixture.monitor.id)?.id, expected)
        }
        XCTAssertEqual(niri.columns(in: thirdId).map { $0.windowNodes.map(\.token) }, [[last.id, moved.id]])
        XCTAssertEqual(fixture.focusRecorder.calls, 0)
    }

    func testOverviewPlacementHistoryRestoresWholeColumnAndSelectedMember() async throws {
        let fixture = try makeFixture(layouts: [.niri, .niri])
        let controller = fixture.controller
        let source = fixture.workspaceIds[0]
        let destination = fixture.workspaceIds[1]
        let picked = try placementWindow(1, in: source, fixture)
        let partner = try placementWindow(2, in: source, fixture)
        let other = try placementWindow(3, in: source, fixture)
        let peer = try placementWindow(4, in: destination, fixture)
        XCTAssertTrue(controller.niriLayoutHandler.consumeOrExpelWindow(handle: partner, direction: .left).didMutate)
        let overview = try prepareDragOverview(fixture).overview
        let engine = try XCTUnwrap(controller.niriEngine)
        func column(_ id: WorkspaceDescriptor.ID) throws -> [WindowToken] {
            let node = try XCTUnwrap(engine.findNode(for: picked, in: id))
            return try XCTUnwrap(engine.findColumn(containing: node, in: id)).windowNodes.map(\.token)
        }
        let original = try column(source)
        XCTAssertEqual(Set(original), [picked.id, partner.id])
        let result = overview.executeStructuralHotkey(.column(.moveToWorkspace(1)), selectedHandle: picked)
        XCTAssertEqual(result?.mutation?.destinationWorkspaceId, destination)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertEqual(try column(destination), original)
        for (redo, expected) in [(false, source), (true, destination)] {
            XCTAssertEqual(overview.stepPlacementHistory(redo: redo)?.selectedHandle, picked)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
            XCTAssertEqual(try column(expected), original)
            XCTAssertEqual(controller.workspaceManager.workspace(for: other.id), source)
            XCTAssertEqual(controller.workspaceManager.workspace(for: peer.id), destination)
            XCTAssertEqual(overview.selectedWindowHandle, picked)
        }
        XCTAssertEqual(fixture.focusRecorder.calls, 0)
    }

    func testOverviewPlacementHistoryRecordsStructuralHotkeyAndRejectsNoOp() async throws {
        let fixture = try makeFixture(layouts: [.niri])
        let id = fixture.workspaceIds[0]
        let first = try placementWindow(1, in: id, fixture)
        let second = try placementWindow(2, in: id, fixture)
        let overview = try prepareDragOverview(fixture).overview
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        XCTAssertEqual(
            overview.executeStructuralHotkey(.moveColumn(.right), selectedHandle: first)?.mutation?.selectedHandle,
            first
        )
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(engine.columns(in: id).map { $0.windowNodes.map(\.token) }, [[second.id], [first.id]])
        XCTAssertNil(overview.executeStructuralHotkey(.moveColumn(.right), selectedHandle: first)?.mutation)
        XCTAssertEqual(overview.stepPlacementHistory(redo: false)?.selectedHandle, first)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(engine.columns(in: id).map { $0.windowNodes.map(\.token) }, [[first.id], [second.id]])
        XCTAssertNil(overview.stepPlacementHistory(redo: false))
        XCTAssertEqual(overview.selectedWindowHandle, first)
    }
}
