// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class DwindleGroupFocusIntegrationTests: XCTestCase {
    private struct Fixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let engine: DwindleLayoutEngine
        let inactiveToken: WindowToken
        let activeToken: WindowToken
    }

    func testDirectionalGroupFocusIsBoundedAndExplicitWrapCyclesLocally() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.focusNeighbor(direction: .up))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertEqual(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.reason,
            .layoutCommand
        )

        XCTAssertFalse(fixture.controller.dwindleLayoutHandler.focusNeighbor(direction: .up))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)

        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.wrapGroupFocus(direction: .up))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
        XCTAssertTrue(frontedTokens.isEmpty)
    }

    func testTheAnnouncedDestinationIsTheTabTheKeySelects() throws {
        for direction in [Direction.up, .down, .left, .right] {
            let fixture = try makeFixture { _, _ in }
            let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
            defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }
            let handler = fixture.controller.dwindleLayoutHandler
            let expected = handler.focusDestination(of: direction, in: fixture.workspaceId)

            XCTAssertEqual(expected, direction == .up ? fixture.inactiveToken : nil, "\(direction)")
            XCTAssertEqual(handler.focusNeighbor(direction: direction), expected != nil, "\(direction)")
            XCTAssertEqual(
                fixture.engine.activeToken(in: fixture.workspaceId), expected ?? fixture.activeToken, "\(direction)"
            )
        }
    }

    func testDirectionalGroupFocusSkipsSuspendedMember() throws {
        let fixture = try makeFixture { _, _ in }
        let third = addGroupedMember(to: fixture)
        fixture.controller.workspaceManager.setLayoutReason(
            .nativeFullscreen,
            for: fixture.activeToken
        )
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), third)
        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.focusNeighbor(direction: .up))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
    }

    func testGroupTabEdgeExitsSpatiallyAndSingletonVerticalFocusRemainsSpatial() throws {
        let fixture = try makeFixture { _, _ in }
        let neighbor = addSpatialNeighborBelowGroup(to: fixture)
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertEqual(
            fixture.engine.findGeometricNeighbor(
                from: fixture.activeToken,
                direction: .down,
                in: fixture.workspaceId
            ),
            neighbor
        )
        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.focusNeighbor(direction: .down))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), neighbor)

        XCTAssertEqual(
            fixture.engine.findGeometricNeighbor(
                from: neighbor,
                direction: .up,
                in: fixture.workspaceId
            ),
            fixture.activeToken
        )
        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.focusNeighbor(direction: .up))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
    }

    func testSpatialReturnToPendingGroupRevealWaitsForVerifiedFrame() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let neighbor = addSpatialNeighborAboveGroup(to: fixture)
        let pendingReveal = try beginPendingReveal(fixture)
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.focusNeighbor(direction: .up))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), neighbor)
        XCTAssertEqual(frontedTokens, [neighbor])

        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.focusNeighbor(direction: .down))
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertEqual(frontedTokens, [neighbor])

        let postLayout = try XCTUnwrap(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions.first
        )
        postLayout.runIfCurrent(using: fixture.controller.workspaceManager)
        XCTAssertEqual(frontedTokens, [neighbor])

        let revealResult = frameResult(token: fixture.inactiveToken, frame: pendingReveal.frame)
        fixture.controller.axManager.handleAcceptedFrameApplySuccess(revealResult)
        XCTAssertTrue(
            fixture.controller.axManager.pendingParkWindowIds.contains(fixture.inactiveToken.windowId)
        )
        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: revealResult,
            transactionId: pendingReveal.transactionId
        )
        XCTAssertFalse(
            fixture.controller.axManager.pendingParkWindowIds.contains(fixture.inactiveToken.windowId)
        )
        XCTAssertEqual(frontedTokens, [neighbor, fixture.inactiveToken])
    }

    func testGroupMemberReorderIsBoundedAndKeepsActiveToken() throws {
        let fixture = try makeFixture { _, _ in }

        XCTAssertFalse(fixture.controller.dwindleLayoutHandler.moveGroupMember(direction: .down))
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)?.members.map(\.token),
            [fixture.inactiveToken, fixture.activeToken]
        )
        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.moveGroupMember(direction: .up))
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)?.members.map(\.token),
            [fixture.activeToken, fixture.inactiveToken]
        )
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
        XCTAssertFalse(fixture.controller.dwindleLayoutHandler.moveGroupMember(direction: .up))
        XCTAssertTrue(fixture.controller.dwindleLayoutHandler.moveGroupMember(direction: .down))
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)?.members.map(\.token),
            [fixture.inactiveToken, fixture.activeToken]
        )
    }

    func testMoveExtractsThenJoinsAndReportsOnlyGenuineEdge() throws {
        let fixture = try makeFixture { _, _ in }
        let preservedTileId = try XCTUnwrap(
            fixture.engine.tileSnapshot(for: fixture.inactiveToken, in: fixture.workspaceId)?.id
        )
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .left),
            .movedWithinWorkspace
        )
        XCTAssertEqual(fixture.engine.tileCount(in: fixture.workspaceId), 2)
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.inactiveToken, in: fixture.workspaceId)?.id,
            preservedTileId
        )
        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        fixture.controller.workspaceManager.withEngineMutationScope {
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
        }

        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .left),
            .atWorkspaceEdge
        )
        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .right),
            .movedWithinWorkspace
        )
        let regrouped = try XCTUnwrap(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)
        )
        XCTAssertEqual(regrouped.id, preservedTileId)
        XCTAssertEqual(regrouped.members.map(\.token), [fixture.inactiveToken, fixture.activeToken])
        XCTAssertEqual(regrouped.activeToken, fixture.activeToken)
    }

    func testMoveWithoutNeighborPlacesStackedTileAtWorkspaceEdgeOnce() throws {
        let fixture = try makeFixture { _, _ in }
        let lower = addSpatialNeighborBelowGroup(to: fixture)
        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.setSelectedNode(
                fixture.engine.findNode(for: lower, in: fixture.workspaceId),
                in: fixture.workspaceId
            )
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .right),
            .movedWithinWorkspace
        )
        fixture.controller.workspaceManager.withEngineMutationScope {
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
        }

        XCTAssertEqual(fixture.engine.tileCount(in: fixture.workspaceId), 2)
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), lower)
        XCTAssertEqual(
            fixture.engine.findGeometricNeighbor(from: lower, direction: .left, in: fixture.workspaceId),
            fixture.activeToken
        )
        XCTAssertNil(fixture.engine.findGeometricNeighbor(from: lower, direction: .up, in: fixture.workspaceId))
        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .right),
            .atWorkspaceEdge
        )
    }

    func testMoveTowardWorkspaceEdgeLeavesTileThatDoesNotTouchThatEdge() throws {
        let fixture = try makeFixture { _, _ in }
        let lower = addSpatialNeighborBelowGroup(to: fixture)
        _ = addSpatialNeighborAboveGroup(to: fixture)
        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        var moved = true
        fixture.controller.workspaceManager.withEngineMutationScope {
            XCTAssertTrue(
                fixture.engine.moveLeafTile(of: lower, towardWorkspaceEdge: .right, in: fixture.workspaceId)
            )
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
            moved = fixture.engine.moveLeafTile(
                of: fixture.activeToken,
                towardWorkspaceEdge: .right,
                in: fixture.workspaceId
            )
        }

        XCTAssertFalse(moved)
        XCTAssertEqual(
            fixture.engine.findGeometricNeighbor(from: fixture.activeToken, direction: .right, in: fixture.workspaceId),
            lower
        )
    }

    func testMoveExtractsProjectedVisibleMemberWhileGroupedPeerIsAppHidden() throws {
        let fixture = try makeFixture { _, _ in }
        fixture.controller.workspaceManager.setAppHidden(
            true,
            pid: fixture.activeToken.pid,
            source: .service
        )
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertEqual(fixture.engine.projectedActiveToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .left),
            .movedWithinWorkspace
        )
        XCTAssertEqual(fixture.engine.tileCount(in: fixture.workspaceId), 2)
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.inactiveToken, in: fixture.workspaceId)?.members.map(\.token),
            [fixture.inactiveToken]
        )
        XCTAssertNotNil(fixture.engine.findNode(for: fixture.activeToken, in: fixture.workspaceId))
        XCTAssertTrue(fixture.engine.excludedTokens(in: fixture.workspaceId).contains(fixture.activeToken))
    }

    func testMoveFromGroupedSourceToGroupedNeighborIsTwoStep() throws {
        let fixture = try makeFixture { _, _ in }
        let destination = addGroupedNeighbor(to: fixture)
        let sourceTileId = try XCTUnwrap(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)?.id
        )
        let destinationTileId = try XCTUnwrap(
            fixture.engine.tileSnapshot(for: destination.active, in: fixture.workspaceId)?.id
        )
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        XCTAssertEqual(
            fixture.engine.findGeometricNeighbor(
                from: fixture.activeToken,
                direction: .right,
                in: fixture.workspaceId
            ),
            destination.active
        )
        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .right),
            .movedWithinWorkspace
        )
        XCTAssertEqual(fixture.engine.tileCount(in: fixture.workspaceId), 3)
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)?.members.map(\.token),
            [fixture.activeToken]
        )
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.inactiveToken, in: fixture.workspaceId)?.id,
            sourceTileId
        )
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: destination.active, in: fixture.workspaceId)?.members.map(\.token),
            [destination.inactive, destination.active]
        )
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: destination.active, in: fixture.workspaceId)?.id,
            destinationTileId
        )

        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        fixture.controller.workspaceManager.withEngineMutationScope {
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
        }
        XCTAssertEqual(
            fixture.engine.findGeometricNeighbor(
                from: fixture.activeToken,
                direction: .right,
                in: fixture.workspaceId
            ),
            destination.active
        )

        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .right),
            .movedWithinWorkspace
        )
        let joined = try XCTUnwrap(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)
        )
        XCTAssertEqual(fixture.engine.tileCount(in: fixture.workspaceId), 2)
        XCTAssertEqual(joined.id, destinationTileId)
        XCTAssertEqual(
            joined.members.map(\.token),
            [destination.inactive, destination.active, fixture.activeToken]
        )
        XCTAssertEqual(joined.activeToken, fixture.activeToken)
    }

    func testMoveEligibilityFailureIsBlockedWithoutMutation() throws {
        let fixture = try makeFixture { _, _ in }
        let before = try XCTUnwrap(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)
        )
        fixture.controller.workspaceManager.setLayoutReason(
            .nativeFullscreen,
            for: fixture.activeToken
        )

        XCTAssertEqual(
            fixture.controller.dwindleLayoutHandler.moveWindow(direction: .left),
            .blocked
        )
        XCTAssertEqual(
            fixture.engine.tileSnapshot(for: fixture.inactiveToken, in: fixture.workspaceId),
            before
        )
        XCTAssertEqual(fixture.engine.tileCount(in: fixture.workspaceId), 1)
    }

    func testManagedFocusIngressActivatesBeforeFronting() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        fixture.controller.focusWindow(fixture.inactiveToken)

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        let pending = try XCTUnwrap(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
        XCTAssertEqual(pending.reason, .layoutCommand)
        let postLayout = try XCTUnwrap(pending.postLayoutActions.first)

        postLayout.runIfCurrent(using: fixture.controller.workspaceManager)

        XCTAssertEqual(frontedTokens, [fixture.inactiveToken])
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.token,
            fixture.inactiveToken
        )
    }

    func testManagedFocusIngressDropsStalePostLayoutFronting() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        fixture.controller.focusWindow(fixture.inactiveToken)
        let pending = try XCTUnwrap(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
        let postLayout = try XCTUnwrap(pending.postLayoutActions.first)
        _ = fixture.controller.workspaceManager.applySessionPatch(
            .init(
                workspaceId: fixture.workspaceId,
                viewportState: nil,
                rememberedFocusToken: fixture.activeToken,
                plannedSeq: fixture.controller.workspaceManager.worldSeq
            )
        )

        postLayout.runIfCurrent(using: fixture.controller.workspaceManager)

        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testManagedFocusIngressDoesNotActivateGroupOnInactiveWorkspace() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let otherWorkspaceName = "98"
        fixture.controller.settings.workspaces.configurations.append(
            WorkspaceConfiguration(name: otherWorkspaceName, layoutType: .dwindle)
        )
        fixture.controller.workspaceManager.applySettings()
        let otherWorkspaceId = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(named: otherWorkspaceName)
        )
        let monitor = try XCTUnwrap(
            fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)
        )
        XCTAssertTrue(
            fixture.controller.workspaceManager.setActiveWorkspace(otherWorkspaceId, on: monitor.id)
        )
        XCTAssertFalse(
            fixture.controller.workspaceManager.visibleWorkspaceIds().contains(fixture.workspaceId)
        )

        fixture.controller.focusWindow(fixture.inactiveToken)

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
        XCTAssertEqual(frontedTokens, [fixture.inactiveToken])
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.token,
            fixture.inactiveToken
        )
    }

    func testObservedAXFocusActivatesWithoutIssuingFocusRequest() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }
        let entry = try XCTUnwrap(
            fixture.controller.workspaceManager.entry(for: fixture.inactiveToken)
        )

        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry,
            isWorkspaceActive: true,
            appFullscreen: false,
            confirmRequest: false
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertEqual(fixture.controller.workspaceManager.selectedManagedToken, fixture.inactiveToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        let pending = try XCTUnwrap(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
        XCTAssertEqual(pending.reason, .layoutCommand)
        XCTAssertEqual(pending.postLayoutActions.count, 1)

        pending.postLayoutActions[0].runIfCurrent(using: fixture.controller.workspaceManager)

        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testFocusRecoveryActivatesExactMemberOnSharedLeaf() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        fixture.controller.ensureFocusedTokenValid(
            in: fixture.workspaceId,
            preferredRecoveryToken: fixture.inactiveToken
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertEqual(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.reason,
            .layoutCommand
        )
    }

    func testNavigateToGroupedWindowUsesSingleWorkspaceTransition() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }
        let handle = try XCTUnwrap(
            fixture.controller.workspaceManager.handle(for: fixture.inactiveToken)
        )

        XCTAssertTrue(fixture.controller.windowActionHandler.navigateToWindow(handle: handle))

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        let pending = try XCTUnwrap(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
        XCTAssertEqual(pending.reason, .workspaceTransition)
        XCTAssertEqual(pending.postLayoutActions.count, 1)

        pending.postLayoutActions[0].runIfCurrent(using: fixture.controller.workspaceManager)

        XCTAssertEqual(frontedTokens, [fixture.inactiveToken])
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.token,
            fixture.inactiveToken
        )
        XCTAssertEqual(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.reason,
            .workspaceTransition
        )
    }

    func testPreferredKeyboardFocusFrameUsesGroupedContentFrame() throws {
        let fixture = try makeFixture { _, _ in }
        let contentFrame = try XCTUnwrap(
            fixture.engine.contentFrame(for: fixture.inactiveToken, in: fixture.workspaceId)
        )
        let tileFrame = try XCTUnwrap(
            fixture.engine.tileFrame(for: fixture.inactiveToken, in: fixture.workspaceId)
        )

        XCTAssertNotEqual(contentFrame, tileFrame)
        XCTAssertEqual(
            fixture.controller.preferredKeyboardFocusFrame(for: fixture.inactiveToken),
            contentFrame
        )
    }

    func testDwindleTabRailProjectsAndSelectsExactMember() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }

        let info = try XCTUnwrap(
            fixture.controller.dwindleLayoutHandler.desiredTabRailInfos().first {
                $0.workspaceId == fixture.workspaceId
            }
        )
        XCTAssertEqual(info.tabs.compactMap(\.token), [fixture.inactiveToken, fixture.activeToken])
        XCTAssertEqual(info.activeVisualIndex, 1)
        guard case let .dwindleTile(tileId) = info.owner else {
            return XCTFail("expected a Dwindle tile rail")
        }
        XCTAssertEqual(
            tileId,
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)?.id
        )

        fixture.controller.dwindleLayoutHandler.selectGroupMember(
            info: info,
            visualIndex: 0,
            expectedToken: fixture.inactiveToken
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertEqual(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.reason,
            .layoutCommand
        )
        let postLayout = try XCTUnwrap(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions.first
        )
        postLayout.runIfCurrent(using: fixture.controller.workspaceManager)
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.origin,
            .pointerHover
        )
    }

    func testOverlayChecksWaitForGroupRevealAndNativeFocus() throws {
        let fixture = try makeFixture { _, _ in }
        let controller = fixture.controller
        controller.settings.tabRailMode = .overlay
        let workspace = controller.workspaceManager
        let reconciler = controller.surfaceReconciler
        let blocker = try blockLayoutRefresh(controller, workspaceId: fixture.workspaceId)
        defer {
            reconciler.cleanup()
            unblockLayoutRefresh(controller, blocker: blocker)
        }
        XCTAssertTrue(workspace.setManagedFocus(fixture.activeToken, in: fixture.workspaceId))
        let handler = controller.dwindleLayoutHandler
        let info = try XCTUnwrap(handler.desiredTabRailInfos().first { $0.workspaceId == fixture.workspaceId })
        handler.selectGroupMember(info: info, visualIndex: 0, expectedToken: fixture.inactiveToken)
        let pending = try startGroupRevealTransaction(fixture)
        let refresh = try XCTUnwrap(controller.layoutRefreshController.layoutState.pendingRefresh)
        let postLayout = try XCTUnwrap(refresh.postLayoutActions.first)
        postLayout.runIfCurrent(using: workspace)
        XCTAssertNil(controller.intentLedger.activeManagedRequest)
        XCTAssertNil(reconciler.overlayOrderCheckTask)

        handler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(token: fixture.inactiveToken, frame: pending.frame),
            transactionId: pending.transactionId
        )
        let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(request.token, fixture.inactiveToken)
        XCTAssertNil(reconciler.overlayOrderCheckTask)
        XCTAssertTrue(workspace.confirmManagedFocus(
            request.token, in: fixture.workspaceId, activateWorkspaceOnMonitor: false, requestId: request.requestId
        ))
        XCTAssertNotNil(reconciler.overlayOrderCheckTask)
    }

    func testDwindleTabRailRejectsStaleOwner() throws {
        let fixture = try makeFixture { _, _ in }
        let info = TabRailInfo(
            workspaceId: fixture.workspaceId,
            owner: .dwindleTile(UUID()),
            plannedSeq: fixture.controller.workspaceManager.worldSeq,
            tileFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
            tabCount: 2,
            activeVisualIndex: 1,
            activeWindowId: fixture.activeToken.windowId,
            tabs: [
                TabRailTabInfo(
                    visualIndex: 0,
                    token: fixture.inactiveToken,
                    windowId: fixture.inactiveToken.windowId,
                    appName: nil,
                    title: nil,
                    isActive: false
                ),
                TabRailTabInfo(
                    visualIndex: 1,
                    token: fixture.activeToken,
                    windowId: fixture.activeToken.windowId,
                    appName: nil,
                    title: nil,
                    isActive: true
                )
            ]
        )

        fixture.controller.dwindleLayoutHandler.selectGroupMember(
            info: info,
            visualIndex: 0,
            expectedToken: fixture.inactiveToken
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
        XCTAssertNil(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
    }

    func testDwindleTabRailIdentityRemainsProjectedDuringStructuralAnimation() throws {
        let fixture = try makeFixture { _, _ in }
        let monitor = try XCTUnwrap(
            fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)
        )
        XCTAssertFalse(fixture.controller.dwindleLayoutHandler.desiredTabRailInfos().isEmpty)
        let monitorSnapshot = fixture.controller.layoutRefreshController.buildMonitorSnapshot(for: monitor)
        _ = fixture.controller.dwindleLayoutHandler.acceptAnimationTarget(
            .replace(
                DwindleAnimationTargetCandidate(
                    workspaceId: fixture.workspaceId,
                    engineIdentifier: ObjectIdentifier(fixture.engine),
                    geometry: DwindleAnimationGeometryContext(
                        monitorId: monitor.id,
                        displayId: monitor.displayId,
                        workingFrame: monitorSnapshot.workingFrame,
                        borderSafeFillFrame: monitorSnapshot.borderSafeFillFrame,
                        fullscreenLayoutFrame: monitorSnapshot.fullscreenLayoutFrame,
                        scale: monitorSnapshot.scale,
                        settings: fixture.controller.resolvedDwindleSettings(for: monitor),
                        tabRailWidth: TabRailStyle.compact.reservedWidth,
                        tabRailEdge: TabRailStyle.compact.edge
                    ),
                    targetFrames: [:]
                )
            ),
            workspaceId: fixture.workspaceId,
            displayId: monitor.displayId,
            plannedSeq: fixture.controller.workspaceManager.worldSeq
        )
        XCTAssertTrue(
            fixture.controller.dwindleLayoutHandler.registerDwindleAnimation(
                fixture.workspaceId,
                monitor: monitor,
                on: monitor.displayId
            )
        )

        XCTAssertFalse(fixture.controller.dwindleLayoutHandler.desiredTabRailInfos().isEmpty)
    }

    func testDwindleTabRailAnimationGeometryUsesPresentedTileFrame() throws {
        let fixture = try makeFixture { _, _ in }
        let monitor = try XCTUnwrap(fixture.controller.workspaceManager.monitor(for: fixture.workspaceId))
        let snapshot = try XCTUnwrap(
            fixture.engine.tileSnapshot(for: fixture.activeToken, in: fixture.workspaceId)
        )
        let tileFrame = try XCTUnwrap(snapshot.tileFrame)
        let contentFrame = try XCTUnwrap(snapshot.contentFrame)
        let node = try XCTUnwrap(fixture.engine.findNode(for: fixture.activeToken, in: fixture.workspaceId))
        let fromFrame = CGRect(
            x: contentFrame.minX - 180,
            y: contentFrame.minY + 40,
            width: contentFrame.width - 120,
            height: contentFrame.height - 60
        )
        node.animateFrom(
            oldFrame: fromFrame,
            newFrame: contentFrame,
            startTime: 10,
            config: CubicConfig(duration: 1),
            animated: true
        )
        let targetTime = 10.5
        let monitorSnapshot = fixture.controller.layoutRefreshController.buildMonitorSnapshot(for: monitor)
        let presentedContent = try XCTUnwrap(
            fixture.engine.presentedFrame(
                for: fixture.activeToken,
                in: fixture.workspaceId,
                at: targetTime
            )
        )

        let command = try XCTUnwrap(
            fixture.controller.dwindleLayoutHandler.dwindleTabRailGeometryCommands(
                engine: fixture.engine,
                workspaceId: fixture.workspaceId,
                monitor: monitorSnapshot,
                targetTime: targetTime,
                mode: fixture.controller.settings.tabRailModeUntracked
            ).first
        )
        let left = contentFrame.minX - tileFrame.minX
        let right = tileFrame.maxX - contentFrame.maxX
        let bottom = contentFrame.minY - tileFrame.minY
        let top = tileFrame.maxY - contentFrame.maxY
        let expectedTileFrame = CGRect(
            x: presentedContent.minX - left,
            y: presentedContent.minY - bottom,
            width: presentedContent.width + left + right,
            height: presentedContent.height + bottom + top
        ).roundedToPhysicalPixels(scale: monitorSnapshot.scale)

        XCTAssertEqual(command.key, TabRailKey(workspaceId: fixture.workspaceId, owner: .dwindleTile(snapshot.id)))
        XCTAssertEqual(command.tileFrame, expectedTileFrame)
        XCTAssertNotEqual(command.tileFrame, tileFrame)
        XCTAssertEqual(command.visibleTileFrame, expectedTileFrame.intersection(monitorSnapshot.visibleFrame))
    }

    func testValidRailSelectionIgnoresSuspendedPeer() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        fixture.controller.workspaceManager.setLayoutReason(
            .nativeFullscreen,
            for: fixture.inactiveToken
        )
        let info = try XCTUnwrap(
            fixture.controller.dwindleLayoutHandler.desiredTabRailInfos().first {
                $0.workspaceId == fixture.workspaceId
            }
        )

        fixture.controller.dwindleLayoutHandler.selectGroupMember(
            info: info,
            visualIndex: 1,
            expectedToken: fixture.activeToken
        )

        XCTAssertEqual(frontedTokens, [fixture.activeToken])
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
    }

    func testFailedFullFrameRevealKeepsPreviousMemberVisible() throws {
        let fixture = try makeFixture { _, _ in }
        let hiddenState = HiddenState(
            proportionalPosition: .zero,
            referenceMonitorId: nil,
            reason: .layoutTransient(.left)
        )
        fixture.controller.workspaceManager.setHiddenState(
            hiddenState,
            for: fixture.inactiveToken
        )
        let activation = fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.activateWindowOutcome(fixture.inactiveToken, in: fixture.workspaceId)
        }
        XCTAssertEqual(activation, .activated)
        let monitor = try XCTUnwrap(
            fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)
        )
        let frames = fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.calculateLayout(
                for: fixture.workspaceId,
                screen: monitor.visibleFrame
            )
        }
        let constraints = WindowSizeConstraints(minSize: .zero, maxSize: .zero, isFixed: false)
        let diff = fixture.controller.dwindleLayoutHandler.layoutDiff(
            windows: [
                LayoutWindowSnapshot(
                    token: fixture.inactiveToken,
                    constraints: constraints,
                    hiddenState: hiddenState,
                    layoutReason: .standard
                ),
                LayoutWindowSnapshot(
                    token: fixture.activeToken,
                    constraints: constraints,
                    hiddenState: nil,
                    layoutReason: .standard
                )
            ],
            frames: frames,
            context: .init(
                engine: fixture.engine,
                workspaceId: fixture.workspaceId,
                preferredHideSide: .right,
                canRestoreHiddenWorkspaceWindows: true,
                scale: 1,
                reassertHidden: true,
                pendingParkWindowIds: [],
                animationTime: nil
            )
        )
        XCTAssertEqual(diff.deferredHides.count, 1)
        let plan = WorkspaceLayoutPlan(
            workspaceId: fixture.workspaceId,
            monitor: fixture.controller.layoutRefreshController.buildMonitorSnapshot(for: monitor),
            sessionPatch: WorkspaceSessionPatch(
                workspaceId: fixture.workspaceId,
                rememberedFocusToken: fixture.inactiveToken,
                plannedSeq: fixture.controller.workspaceManager.worldSeq
            ),
            diff: diff
        )

        XCTAssertTrue(fixture.controller.layoutRefreshController.executeLayoutPlan(plan))

        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: fixture.inactiveToken),
            hiddenState
        )
        XCTAssertNil(
            fixture.controller.workspaceManager.hiddenState(for: fixture.activeToken)
        )
    }

    func testPointerHoverFocusWaitsForVerifiedGroupReveal() throws {
        try assertFocusWaitsForVerifiedGroupReveal(origin: .pointerHover)
    }

    func testFocusFollowsMouseWaitsForVerifiedGroupReveal() throws {
        try assertFocusWaitsForVerifiedGroupReveal(origin: .focusFollowsMouse)
    }

    func testDisabledFocusFollowsMouseDropsDeferredGroupRevealFocus() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        fixture.controller.setFocusFollowsMouse(true)
        let pending = try beginPendingReveal(fixture)
        XCTAssertTrue(
            fixture.controller.dwindleLayoutHandler.groupReveals.deferGroupSelectionCompletion(
                fixture.inactiveToken,
                workspaceId: fixture.workspaceId,
                focusAfterReveal: true,
                focusOrigin: .focusFollowsMouse
            )
        )
        fixture.controller.setFocusFollowsMouse(false)

        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(
                token: fixture.inactiveToken,
                frame: pending.frame
            ),
            transactionId: pending.transactionId
        )

        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertNil(fixture.controller.workspaceManager.pendingFocusedToken)
    }

    private func assertFocusWaitsForVerifiedGroupReveal(
        origin: ManagedFocusOrigin,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        if origin == .focusFollowsMouse {
            fixture.controller.setFocusFollowsMouse(true)
        }
        let pending = try beginPendingReveal(fixture)
        XCTAssertTrue(
            fixture.controller.dwindleLayoutHandler.groupReveals.deferGroupSelectionCompletion(
                fixture.inactiveToken,
                workspaceId: fixture.workspaceId,
                focusAfterReveal: true,
                focusOrigin: origin
            ),
            file: file,
            line: line
        )

        XCTAssertTrue(frontedTokens.isEmpty, file: file, line: line)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest, file: file, line: line)

        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(
                token: fixture.inactiveToken,
                frame: pending.frame
            ),
            transactionId: pending.transactionId
        )

        XCTAssertEqual(frontedTokens, [fixture.inactiveToken], file: file, line: line)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, origin, file: file, line: line)
        XCTAssertNil(
            fixture.controller.workspaceManager.hiddenState(for: fixture.inactiveToken),
            file: file,
            line: line
        )
    }

    func testGroupRevealKeepsAWindowThatRefusesItsTileSize() throws {
        try assertGroupReveal(.kept, failureReason: .verificationMismatch) { tile, _ in
            topLeftFrame(in: tile, resizedBy: Self.refusedSizeDelta)
        }
    }

    func testGroupRevealKeepsAWindowThatRefusesToGrowToItsTile() throws {
        try assertGroupReveal(.kept, failureReason: .verificationMismatch) { tile, _ in
            topLeftFrame(in: tile, resizedBy: -Self.refusedSizeDelta)
        }
    }

    func testGroupRevealKeepsAnOversizedWindowCenteredPastTheDisplayEdge() throws {
        try assertGroupReveal(.kept, failureReason: .verificationMismatch) { tile, display in
            let centerX = display.maxX + Self.refusedSizeDelta
            return CGRect(x: tile.minX, y: tile.minY, width: (centerX - tile.minX) * 2, height: tile.height)
        }
    }

    func testGroupRevealKeepsAnOversizedWindowMovedIntoTheDisplay() throws {
        try assertGroupReveal(.kept, failureReason: .verificationMismatch) { tile, _ in
            tile.insetBy(dx: -Self.refusedSizeDelta, dy: 0)
        }
    }

    func testGroupRevealKeepsAWindowThatRejectsTheSizeWrite() throws {
        try assertGroupReveal(.kept, failureReason: .sizeWriteFailed(.failure)) { tile, _ in
            topLeftFrame(in: tile, resizedBy: Self.refusedSizeDelta)
        }
    }

    func testGroupRevealRollsBackWhenThePositionIsRefused() throws {
        try assertGroupReveal(
            .rolledBack, failureReason: .sizeWriteFailed(.failure), positionError: .failure
        ) { tile, _ in
            topLeftFrame(in: tile, resizedBy: Self.refusedSizeDelta)
        }
    }

    func testGroupRevealRollsBackWhenTheWindowTakesItsSizeButNotItsPosition() throws {
        try assertGroupReveal(.rolledBack, failureReason: .verificationMismatch) { tile, _ in
            tile.offsetBy(dx: 0, dy: -Self.refusedSizeDelta)
        }
    }

    func testGroupRevealRollsBackWhenTheWindowHasNoVisibleArea() throws {
        for length in [CGFloat.zero, FrameTolerance.frameWrite] {
            try assertGroupReveal(.rolledBack, failureReason: .verificationMismatch) { tile, _ in
                let observed = CGRect(x: tile.minX, y: tile.maxY - length, width: length, height: length)
                XCTAssertNil(WindowAdmissionGeometryEvidence.usableFrame(observed))
                return observed
            }
        }
    }

    func testGroupRevealRollsBackWhenTheWindowStaysOffscreen() throws {
        try assertGroupReveal(.rolledBack, failureReason: .verificationMismatch) { tile, display in
            CGRect(x: display.maxX, y: tile.minY, width: tile.width + Self.refusedSizeDelta, height: tile.height)
        }
    }

    private static let refusedSizeDelta = AXRecentFrameWriteFailure.maxAcceptedSizeSnap + FrameTolerance.frameWrite

    private func topLeftFrame(in tile: CGRect, resizedBy delta: CGFloat) -> CGRect {
        CGRect(x: tile.minX, y: tile.minY - delta, width: tile.width + delta, height: tile.height + delta)
    }

    private enum GroupRevealOutcome {
        case kept
        case rolledBack
    }

    private func assertGroupReveal(
        _ outcome: GroupRevealOutcome,
        failureReason: AXFrameWriteFailureReason,
        positionError: AXError = .success,
        observed: (_ tile: CGRect, _ display: CGRect) -> CGRect,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }
        let pending = try beginPendingReveal(fixture)
        let reveals = fixture.controller.dwindleLayoutHandler.groupReveals
        XCTAssertTrue(
            reveals.deferGroupSelectionCompletion(
                fixture.inactiveToken, workspaceId: fixture.workspaceId,
                focusAfterReveal: true, focusOrigin: .keyboardOrProgrammatic
            ),
            file: file, line: line
        )
        let monitor = try XCTUnwrap(fixture.controller.workspaceManager.monitor(for: fixture.workspaceId))

        reveals.completePendingGroupRevealTransaction(
            with: frameResult(
                token: fixture.inactiveToken, frame: pending.frame, failureReason: failureReason,
                observedFrame: observed(pending.frame, monitor.visibleFrame), positionError: positionError
            ),
            transactionId: pending.transactionId
        )

        let kept = outcome == .kept
        let shown = kept ? fixture.inactiveToken : fixture.activeToken
        let hidden = kept ? fixture.activeToken : fixture.inactiveToken
        let workspaceManager = fixture.controller.workspaceManager
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), shown, file: file, line: line)
        XCTAssertNil(workspaceManager.hiddenState(for: shown), file: file, line: line)
        XCTAssertNotNil(workspaceManager.hiddenState(for: hidden), file: file, line: line)
        XCTAssertEqual(frontedTokens, kept ? [fixture.inactiveToken] : [], file: file, line: line)
    }

    func testFailedGroupRevealRollsBackWithoutFronting() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }
        let pending = try beginPendingReveal(fixture)
        XCTAssertTrue(
            fixture.controller.dwindleLayoutHandler.groupReveals.deferGroupSelectionCompletion(
                fixture.inactiveToken,
                workspaceId: fixture.workspaceId,
                focusAfterReveal: true,
                focusOrigin: .keyboardOrProgrammatic
            )
        )

        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(
                token: fixture.inactiveToken,
                frame: pending.frame,
                failureReason: .contextUnavailable
            ),
            transactionId: pending.transactionId
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.reason,
            .layoutCommand
        )
    }

    func testExecutorFailureDropsForwardedPostLayoutFocus() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }
        let hiddenState = HiddenState(
            proportionalPosition: .zero,
            referenceMonitorId: nil,
            reason: .layoutTransient(.left)
        )
        fixture.controller.workspaceManager.setHiddenState(hiddenState, for: fixture.inactiveToken)
        fixture.controller.focusWindow(fixture.inactiveToken)
        let postLayout = try XCTUnwrap(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions.first
        )
        let currentAtEntry = postLayout.currentWorkspaces(
            using: fixture.controller.workspaceManager
        )
        let monitor = try XCTUnwrap(
            fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)
        )
        let frames = fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.calculateLayout(
                for: fixture.workspaceId,
                screen: monitor.visibleFrame
            )
        }
        let constraints = WindowSizeConstraints(minSize: .zero, maxSize: .zero, isFixed: false)
        let diff = fixture.controller.dwindleLayoutHandler.layoutDiff(
            windows: [
                LayoutWindowSnapshot(
                    token: fixture.inactiveToken,
                    constraints: constraints,
                    hiddenState: hiddenState,
                    layoutReason: .standard
                ),
                LayoutWindowSnapshot(
                    token: fixture.activeToken,
                    constraints: constraints,
                    hiddenState: nil,
                    layoutReason: .standard
                )
            ],
            frames: frames,
            context: .init(
                engine: fixture.engine,
                workspaceId: fixture.workspaceId,
                preferredHideSide: .right,
                canRestoreHiddenWorkspaceWindows: true,
                scale: 1,
                reassertHidden: true,
                pendingParkWindowIds: [],
                animationTime: nil
            )
        )
        let plan = WorkspaceLayoutPlan(
            workspaceId: fixture.workspaceId,
            monitor: fixture.controller.layoutRefreshController.buildMonitorSnapshot(for: monitor),
            sessionPatch: WorkspaceSessionPatch(
                workspaceId: fixture.workspaceId,
                rememberedFocusToken: fixture.inactiveToken,
                plannedSeq: fixture.controller.workspaceManager.worldSeq
            ),
            diff: diff
        )

        XCTAssertTrue(fixture.controller.layoutRefreshController.executeLayoutPlan(plan))
        if let transactionId = fixture.controller.dwindleLayoutHandler
            .groupReveals.pendingGroupRevealTransactionId(for: fixture.inactiveToken.windowId)
        {
            fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
                with: frameResult(
                    token: fixture.inactiveToken,
                    frame: try XCTUnwrap(frames[fixture.inactiveToken]),
                    failureReason: .contextUnavailable
                ),
                transactionId: transactionId
            )
        }
        let forwarded = postLayout.forwarded(
            by: [
                fixture.workspaceId: AcceptedSeq(
                    after: fixture.controller.workspaceManager.worldSeq,
                    domains: .layoutCommit.union(.focusCommit)
                )
            ],
            currentAtEntry: currentAtEntry
        )
        forwarded.runIfCurrent(using: fixture.controller.workspaceManager)

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.activeToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testPendingGroupRevealSurvivesManagedIdentityRekey() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let pending = try beginPendingReveal(fixture)
        XCTAssertTrue(
            fixture.controller.dwindleLayoutHandler.groupReveals.deferGroupSelectionCompletion(
                fixture.inactiveToken,
                workspaceId: fixture.workspaceId,
                focusAfterReveal: true,
                focusOrigin: .keyboardOrProgrammatic
            )
        )
        let replacementToken = WindowToken(
            pid: fixture.inactiveToken.pid,
            windowId: fixture.inactiveToken.windowId + 100
        )
        let replacementRef = AXWindowRef(
            element: AXUIElementCreateApplication(replacementToken.pid),
            windowId: replacementToken.windowId
        )

        let replacementEntry = fixture.controller.axEventHandler.rekeyManagedWindowIdentity(
            from: fixture.inactiveToken,
            to: replacementToken,
            windowId: UInt32(replacementToken.windowId),
            axRef: replacementRef
        )

        XCTAssertNotNil(replacementEntry.committedEntry)
        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), replacementToken)
        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(token: replacementToken, frame: pending.frame),
            transactionId: pending.transactionId
        )

        XCTAssertEqual(frontedTokens, [replacementToken])
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, replacementToken)
    }

    func testManagedIdentityRekeyDoesNotReviveStaleGroupRevealFocus() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let pending = try beginPendingReveal(fixture)
        XCTAssertTrue(
            fixture.controller.dwindleLayoutHandler.groupReveals.deferGroupSelectionCompletion(
                fixture.inactiveToken,
                workspaceId: fixture.workspaceId,
                focusAfterReveal: true,
                focusOrigin: .keyboardOrProgrammatic
            )
        )
        _ = fixture.controller.workspaceManager.applySessionPatch(
            .init(
                workspaceId: fixture.workspaceId,
                viewportState: nil,
                rememberedFocusToken: fixture.activeToken,
                plannedSeq: fixture.controller.workspaceManager.worldSeq
            )
        )
        let replacementToken = WindowToken(
            pid: fixture.inactiveToken.pid,
            windowId: fixture.inactiveToken.windowId + 100
        )
        let replacementRef = AXWindowRef(
            element: AXUIElementCreateApplication(replacementToken.pid),
            windowId: replacementToken.windowId
        )

        XCTAssertNotNil(
            fixture.controller.axEventHandler.rekeyManagedWindowIdentity(
                from: fixture.inactiveToken,
                to: replacementToken,
                windowId: UInt32(replacementToken.windowId),
                axRef: replacementRef
            ).committedEntry
        )
        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(token: replacementToken, frame: pending.frame),
            transactionId: pending.transactionId
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), replacementToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testPendingGroupRevealSurvivesHideMemberIdentityRekey() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let pending = try beginPendingReveal(fixture)
        XCTAssertTrue(
            fixture.controller.dwindleLayoutHandler.groupReveals.deferGroupSelectionCompletion(
                fixture.inactiveToken,
                workspaceId: fixture.workspaceId,
                focusAfterReveal: true,
                focusOrigin: .keyboardOrProgrammatic
            )
        )
        let replacementToken = WindowToken(
            pid: fixture.activeToken.pid,
            windowId: fixture.activeToken.windowId + 100
        )
        let replacementRef = AXWindowRef(
            element: AXUIElementCreateApplication(replacementToken.pid),
            windowId: replacementToken.windowId
        )

        XCTAssertNotNil(
            fixture.controller.axEventHandler.rekeyManagedWindowIdentity(
                from: fixture.activeToken,
                to: replacementToken,
                windowId: UInt32(replacementToken.windowId),
                axRef: replacementRef
            ).committedEntry
        )
        XCTAssertNotNil(
            fixture.controller.dwindleLayoutHandler.groupReveals.pendingGroupRevealTransactionId(
                for: fixture.inactiveToken.windowId
            )
        )
        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(token: fixture.inactiveToken, frame: pending.frame),
            transactionId: pending.transactionId
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), fixture.inactiveToken)
        XCTAssertNotNil(fixture.engine.tileSnapshot(for: replacementToken, in: fixture.workspaceId))
        XCTAssertEqual(frontedTokens, [fixture.inactiveToken])
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: fixture.inactiveToken))
    }

    func testAppHideCancelsPendingGroupRevealBeforeFrameCompletion() throws {
        let fixture = try makeFixture { _, _ in }
        let pending = try beginPendingReveal(fixture)
        let revealHiddenState = fixture.controller.workspaceManager.hiddenState(for: fixture.inactiveToken)
        let peerHiddenState = fixture.controller.workspaceManager.hiddenState(for: fixture.activeToken)

        fixture.controller.axEventHandler.handleAppHidden(
            pid: fixture.inactiveToken.pid,
            source: .service
        )
        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(token: fixture.inactiveToken, frame: pending.frame),
            transactionId: pending.transactionId
        )

        XCTAssertNil(
            fixture.controller.dwindleLayoutHandler.groupReveals.pendingGroupRevealTransactionId(
                for: fixture.inactiveToken.windowId
            )
        )
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: fixture.inactiveToken),
            revealHiddenState
        )
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: fixture.activeToken),
            peerHiddenState
        )
    }

    func testFailedGroupRevealAfterHideMemberRekeyRollsBackToReplacement() throws {
        var frontedTokens: [WindowToken] = []
        let fixture = try makeFixture { pid, windowId in
            frontedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
        }
        let blocker = try blockLayoutRefresh(fixture.controller, workspaceId: fixture.workspaceId)
        defer { unblockLayoutRefresh(fixture.controller, blocker: blocker) }
        let pending = try beginPendingReveal(fixture)
        let replacementToken = WindowToken(
            pid: fixture.activeToken.pid,
            windowId: fixture.activeToken.windowId + 100
        )
        let replacementRef = AXWindowRef(
            element: AXUIElementCreateApplication(replacementToken.pid),
            windowId: replacementToken.windowId
        )

        XCTAssertNotNil(
            fixture.controller.axEventHandler.rekeyManagedWindowIdentity(
                from: fixture.activeToken,
                to: replacementToken,
                windowId: UInt32(replacementToken.windowId),
                axRef: replacementRef
            ).committedEntry
        )
        fixture.controller.dwindleLayoutHandler.groupReveals.completePendingGroupRevealTransaction(
            with: frameResult(
                token: fixture.inactiveToken,
                frame: pending.frame,
                failureReason: .contextUnavailable
            ),
            transactionId: pending.transactionId
        )

        XCTAssertEqual(fixture.engine.activeToken(in: fixture.workspaceId), replacementToken)
        XCTAssertTrue(frontedTokens.isEmpty)
        XCTAssertEqual(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.reason,
            .layoutCommand
        )
    }

    private func makeFixture(
        onFront: @escaping (pid_t, UInt32) -> Void
    ) throws -> Fixture {
        let controller = makeController(onFront: onFront)
        let workspaceName = "97"
        controller.settings.workspaces.configurations.append(
            WorkspaceConfiguration(name: workspaceName, layoutType: .dwindle)
        )
        controller.workspaceManager.applySettings()
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(named: workspaceName)
        )
        _ = controller.workspaceManager.focusWorkspace(named: workspaceName)
        controller.dwindleLayoutHandler.enableDwindleLayout()
        let engine = try XCTUnwrap(controller.dwindleEngine)
        controller.layoutRefreshController.resetState()

        let firstToken = addWindow(pid: 991, windowId: 1, workspaceId: workspaceId, controller: controller)
        let secondToken = addWindow(pid: 992, windowId: 2, workspaceId: workspaceId, controller: controller)
        let screen = controller.workspaceManager.monitor(for: workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        controller.workspaceManager.withEngineMutationScope {
            _ = engine.addWindow(token: firstToken, to: workspaceId, activeWindowFrame: nil)
            _ = engine.addWindow(token: secondToken, to: workspaceId, activeWindowFrame: nil)
            _ = engine.calculateLayout(for: workspaceId, screen: screen)
            XCTAssertTrue(engine.groupWindow(direction: .left, in: workspaceId))
            _ = engine.calculateLayout(for: workspaceId, screen: screen)
        }
        controller.layoutRefreshController.resetState()

        XCTAssertEqual(engine.activeToken(in: workspaceId), secondToken)
        return Fixture(
            controller: controller,
            workspaceId: workspaceId,
            engine: engine,
            inactiveToken: firstToken,
            activeToken: secondToken
        )
    }

    private func makeController(
        onFront: @escaping (pid_t, UInt32) -> Void
    ) -> WMController {
        let root = TestTemporaryDirectory.make(prefix: "OmniWMDwindleGroupFocusTests")
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state", isDirectory: true),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
        let controller = WMController(
            settings: settings,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { pid, windowId, _ in onFront(pid, windowId) },
                raiseWindow: { _ in }
            )
        )
        let monitor = Monitor(
            id: .init(displayId: 97_000),
            displayId: 97_000,
            frame: CGRect(x: 0, y: 0, width: 1_200, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1_200, height: 800),
            hasNotch: false,
            name: "Dwindle Group Focus"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        return controller
    }

    private func addGroupedMember(to fixture: Fixture) -> WindowToken {
        let token = addWindow(
            pid: 993,
            windowId: 3,
            workspaceId: fixture.workspaceId,
            controller: fixture.controller
        )
        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        fixture.controller.workspaceManager.withEngineMutationScope {
            _ = fixture.engine.addWindow(
                token: token,
                to: fixture.workspaceId,
                activeWindowFrame: nil
            )
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
            XCTAssertTrue(fixture.engine.groupWindow(direction: .left, in: fixture.workspaceId))
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
        }
        fixture.controller.layoutRefreshController.resetState()
        return token
    }

    private func addSpatialNeighborBelowGroup(to fixture: Fixture) -> WindowToken {
        let token = addWindow(
            pid: 993,
            windowId: 3,
            workspaceId: fixture.workspaceId,
            controller: fixture.controller
        )
        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        fixture.controller.workspaceManager.withEngineMutationScope {
            XCTAssertTrue(fixture.engine.setPreselection(.down, in: fixture.workspaceId))
            _ = fixture.engine.addWindow(
                token: token,
                to: fixture.workspaceId,
                activeWindowFrame: nil
            )
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
            fixture.engine.setSelectedNode(
                fixture.engine.findNode(for: fixture.activeToken, in: fixture.workspaceId),
                in: fixture.workspaceId
            )
        }
        fixture.controller.layoutRefreshController.resetState()
        return token
    }

    private func addSpatialNeighborAboveGroup(to fixture: Fixture) -> WindowToken {
        let token = addWindow(
            pid: 995,
            windowId: 5,
            workspaceId: fixture.workspaceId,
            controller: fixture.controller
        )
        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        fixture.controller.workspaceManager.withEngineMutationScope {
            XCTAssertTrue(fixture.engine.setPreselection(.up, in: fixture.workspaceId))
            _ = fixture.engine.addWindow(
                token: token,
                to: fixture.workspaceId,
                activeWindowFrame: nil
            )
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
            fixture.engine.setSelectedNode(
                fixture.engine.findNode(for: fixture.activeToken, in: fixture.workspaceId),
                in: fixture.workspaceId
            )
        }
        fixture.controller.layoutRefreshController.resetState()
        return token
    }

    private func addGroupedNeighbor(
        to fixture: Fixture
    ) -> (inactive: WindowToken, active: WindowToken) {
        let inactive = addWindow(
            pid: 993,
            windowId: 3,
            workspaceId: fixture.workspaceId,
            controller: fixture.controller
        )
        let active = addWindow(
            pid: 994,
            windowId: 4,
            workspaceId: fixture.workspaceId,
            controller: fixture.controller
        )
        let screen = fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        fixture.controller.workspaceManager.withEngineMutationScope {
            _ = fixture.engine.addWindow(
                token: inactive,
                to: fixture.workspaceId,
                activeWindowFrame: nil
            )
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
            XCTAssertTrue(fixture.engine.setPreselection(.right, in: fixture.workspaceId))
            _ = fixture.engine.addWindow(
                token: active,
                to: fixture.workspaceId,
                activeWindowFrame: nil
            )
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
            XCTAssertTrue(fixture.engine.groupWindow(direction: .left, in: fixture.workspaceId))
            _ = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)
            fixture.engine.setSelectedNode(
                fixture.engine.findNode(for: fixture.activeToken, in: fixture.workspaceId),
                in: fixture.workspaceId
            )
        }
        fixture.controller.layoutRefreshController.resetState()
        return (inactive, active)
    }

    private func beginPendingReveal(
        _ fixture: Fixture
    ) throws -> (transactionId: UInt64, frame: CGRect) {
        let hiddenState = HiddenState(
            proportionalPosition: .zero,
            referenceMonitorId: nil,
            reason: .layoutTransient(.left)
        )
        fixture.controller.workspaceManager.setHiddenState(hiddenState, for: fixture.inactiveToken)
        let activation = fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.activateWindowOutcome(fixture.inactiveToken, in: fixture.workspaceId)
        }
        XCTAssertEqual(activation, .activated)
        return try startGroupRevealTransaction(fixture)
    }

    private func startGroupRevealTransaction(
        _ fixture: Fixture
    ) throws -> (transactionId: UInt64, frame: CGRect) {
        let monitor = try XCTUnwrap(
            fixture.controller.workspaceManager.monitor(for: fixture.workspaceId)
        )
        let frames = fixture.engine.calculateLayout(
            for: fixture.workspaceId,
            screen: monitor.visibleFrame
        )
        let frame = try XCTUnwrap(frames[fixture.inactiveToken])
        let entry = try XCTUnwrap(
            fixture.controller.workspaceManager.entry(for: fixture.inactiveToken)
        )
        let transactionId = try XCTUnwrap(
            fixture.controller.dwindleLayoutHandler.groupReveals.beginPendingGroupRevealTransaction(
                for: entry,
                targetFrame: frame,
                monitor: monitor,
                hides: [
                    LayoutDeferredHide(
                        token: fixture.activeToken,
                        side: .right,
                        revealToken: fixture.inactiveToken
                    )
                ],
                preserveWorkspaceInactive: false
            )
        )
        return (transactionId, frame)
    }

    private func frameResult(
        token: WindowToken,
        frame: CGRect,
        failureReason: AXFrameWriteFailureReason? = nil,
        observedFrame: CGRect? = nil,
        positionError: AXError = .success
    ) -> AXFrameApplyResult {
        let sizeError: AXError = if case let .sizeWriteFailed(error) = failureReason { error } else { .success }
        return AXFrameApplyResult(
            pid: token.pid,
            windowId: token.windowId,
            expectedWindow: AXWindowRef(
                element: AXUIElementCreateApplication(token.pid),
                windowId: token.windowId
            ),
            targetFrame: frame,
            currentFrameHint: nil,
            writeResult: AXFrameWriteResult(
                observedFrame: observedFrame ?? (failureReason == nil ? frame : nil),
                writeOrder: .sizeThenPosition,
                sizeError: sizeError,
                positionError: positionError,
                failureReason: failureReason
            )
        )
    }

    private func addWindow(
        pid: pid_t,
        windowId: Int,
        workspaceId: WorkspaceDescriptor.ID,
        controller: WMController
    ) -> WindowToken {
        controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId
        )
    }

    private func blockLayoutRefresh(
        _ controller: WMController,
        workspaceId: WorkspaceDescriptor.ID
    ) throws -> Task<Void, Never> {
        try LayoutRefreshTestSupport.block(controller, in: workspaceId, reason: .layoutCommand)
    }

    private func unblockLayoutRefresh(
        _ controller: WMController,
        blocker: Task<Void, Never>
    ) {
        LayoutRefreshTestSupport.unblock(controller, blocker: blocker)
    }
}
