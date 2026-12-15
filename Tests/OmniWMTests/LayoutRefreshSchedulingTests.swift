// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class LayoutRefreshSchedulingTests: XCTestCase {
    private final class DummyDisplayLinkTarget: NSObject {
        @objc func handleDisplayLink(_: CADisplayLink) {}
    }

    func testAllRefreshKindsRemainMergedAcrossActorDrainsAndExecuteOnceAfterUnlock() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let refreshController = controller.layoutRefreshController
        defer {
            refreshController.resetState()
            controller.isLockScreenActive = false
        }
        let workspaceId = WorkspaceDescriptor.ID()
        let refreshes = [
            LayoutRefreshController.ScheduledRefresh(
                kind: .fullRescan,
                reason: .startup
            ),
            LayoutRefreshController.ScheduledRefresh(
                kind: .relayout,
                reason: .layoutConfigChanged,
                affectedWorkspaceIds: [workspaceId]
            ),
            LayoutRefreshController.ScheduledRefresh(
                kind: .immediateRelayout,
                reason: .layoutCommand,
                affectedWorkspaceIds: [workspaceId]
            ),
            LayoutRefreshController.ScheduledRefresh(
                kind: .visibilityRefresh,
                reason: .appHidden,
                affectedWorkspaceIds: [workspaceId]
            ),
            LayoutRefreshController.ScheduledRefresh(
                kind: .windowRemoval,
                reason: .windowDestroyed,
                affectedWorkspaceIds: [workspaceId]
            )
        ]

        refreshController.beginPerformanceCapture()
        controller.isLockScreenActive = true
        for refresh in refreshes {
            refreshController.enqueueRefresh(refresh)
        }

        XCTAssertNil(refreshController.layoutState.activeRefresh)
        XCTAssertNil(refreshController.layoutState.activeRefreshTask)
        XCTAssertEqual(refreshController.layoutState.pendingRefresh?.kind, .fullRescan)
        let lockedMetrics = try XCTUnwrap(refreshController.performanceSnapshot())
        XCTAssertEqual(lockedMetrics.refreshesEnqueued, 5)
        XCTAssertEqual(lockedMetrics.refreshesMerged, 4)
        XCTAssertEqual(lockedMetrics.refreshesStarted, 0)
        XCTAssertEqual(lockedMetrics.lockedRefreshDeferrals, 5)

        controller.isLockScreenActive = false
        XCTAssertTrue(refreshController.layoutState.isRefreshSuspendedForLockScreen)
        XCTAssertTrue(refreshController.layoutState.isAwaitingPostUnlockTopologySample)
        XCTAssertEqual(refreshController.performanceSnapshot()?.refreshesStarted, 0)

        refreshController.resumeAfterPostUnlockTopologySample()
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)

        let unlockedMetrics = try XCTUnwrap(refreshController.endPerformanceCapture())
        XCTAssertEqual(unlockedMetrics.refreshesStarted, 1)
        XCTAssertEqual(unlockedMetrics.refreshesCompleted, 1)
        XCTAssertEqual(unlockedMetrics.refreshesIncomplete, 0)
        XCTAssertNil(refreshController.layoutState.activeRefresh)
        XCTAssertNil(refreshController.layoutState.pendingRefresh)
    }

    func testLockSuspendsAndMergesRefreshesUntilUnlock() throws {
        let controller = WindowAdmissionTestSupport.controller()
        let refreshController = controller.layoutRefreshController
        let firstWorkspaceId = WorkspaceDescriptor.ID()
        let secondWorkspaceId = WorkspaceDescriptor.ID()
        defer {
            refreshController.resetState()
            controller.isLockScreenActive = false
        }

        refreshController.beginPerformanceCapture()
        controller.isLockScreenActive = true
        refreshController.requestImmediateRelayout(
            reason: .layoutCommand,
            affectedWorkspaceIds: [firstWorkspaceId]
        )
        refreshController.requestImmediateRelayout(
            reason: .interactiveGesture,
            affectedWorkspaceIds: [secondWorkspaceId]
        )

        XCTAssertTrue(refreshController.layoutState.isRefreshSuspendedForLockScreen)
        XCTAssertNil(refreshController.layoutState.activeRefresh)
        XCTAssertNil(refreshController.layoutState.activeRefreshTask)
        let pending = try XCTUnwrap(refreshController.layoutState.pendingRefresh)
        XCTAssertEqual(pending.kind, .immediateRelayout)
        XCTAssertEqual(pending.reason, .interactiveGesture)
        XCTAssertEqual(
            pending.affectedWorkspaceIds,
            [firstWorkspaceId, secondWorkspaceId]
        )

        controller.isLockScreenActive = false

        XCTAssertTrue(refreshController.layoutState.isRefreshSuspendedForLockScreen)
        XCTAssertTrue(refreshController.layoutState.isAwaitingPostUnlockTopologySample)
        XCTAssertNil(refreshController.layoutState.activeRefresh)
        XCTAssertEqual(refreshController.performanceSnapshot()?.refreshesStarted, 0)

        refreshController.resumeAfterPostUnlockTopologySample()

        XCTAssertFalse(refreshController.layoutState.isRefreshSuspendedForLockScreen)
        XCTAssertFalse(refreshController.layoutState.isAwaitingPostUnlockTopologySample)
        XCTAssertEqual(refreshController.layoutState.activeRefresh?.kind, .immediateRelayout)
        XCTAssertNil(refreshController.layoutState.pendingRefresh)
        let metrics = try XCTUnwrap(refreshController.endPerformanceCapture())
        XCTAssertEqual(metrics.refreshesEnqueued, 2)
        XCTAssertEqual(metrics.refreshesMerged, 1)
        XCTAssertEqual(metrics.refreshesStarted, 1)
        XCTAssertEqual(metrics.lockedRefreshDeferrals, 2)
    }

    func testRelockInvalidatesPriorPostUnlockTopologySample() {
        let controller = WindowAdmissionTestSupport.controller()
        let refreshController = controller.layoutRefreshController
        defer {
            refreshController.resetState()
            controller.isLockScreenActive = false
        }
        refreshController.beginPerformanceCapture()
        controller.isLockScreenActive = true
        refreshController.requestImmediateRelayout(reason: .layoutCommand)

        controller.isLockScreenActive = false
        XCTAssertTrue(refreshController.layoutState.isAwaitingPostUnlockTopologySample)
        controller.isLockScreenActive = true
        XCTAssertFalse(refreshController.layoutState.isAwaitingPostUnlockTopologySample)

        refreshController.resumeAfterPostUnlockTopologySample()
        XCTAssertTrue(refreshController.layoutState.isRefreshSuspendedForLockScreen)
        XCTAssertEqual(refreshController.performanceSnapshot()?.refreshesStarted, 0)

        controller.isLockScreenActive = false
        refreshController.resumeAfterPostUnlockTopologySample()

        XCTAssertFalse(refreshController.layoutState.isRefreshSuspendedForLockScreen)
        XCTAssertEqual(refreshController.performanceSnapshot()?.refreshesStarted, 1)
        _ = refreshController.endPerformanceCapture()
    }

    func testVisibilityRefreshesDuringFullRescanCoalesceIntoOnePendingCycle() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let refreshController = controller.layoutRefreshController
        AppVisibilityTrace.shared.beginCapture()
        defer { AppVisibilityTrace.shared.endCapture() }
        var actionRefreshKinds: [LayoutRefreshController.ScheduledRefreshKind] = []
        refreshController.layoutState.pendingRefresh = .init(
            kind: .fullRescan,
            reason: .appLaunched,
            rescanScope: .targeted(appPIDs: [901], nativeSpaceIds: [])
        )
        defer { refreshController.resetState() }

        refreshController.startNextRefreshIfNeeded()
        refreshController.enqueueRefresh(
            .init(
                kind: .visibilityRefresh,
                reason: .appHidden,
                postLayout: RefreshPostLayoutAction(action: {
                    if let kind = refreshController.layoutState.activeRefresh?.kind {
                        actionRefreshKinds.append(kind)
                    }
                })
            )
        )
        refreshController.enqueueRefresh(
            .init(
                kind: .visibilityRefresh,
                reason: .appUnhidden,
                postLayout: RefreshPostLayoutAction(action: {
                    if let kind = refreshController.layoutState.activeRefresh?.kind {
                        actionRefreshKinds.append(kind)
                    }
                })
            )
        )

        let active = try XCTUnwrap(refreshController.layoutState.activeRefresh)
        XCTAssertEqual(active.kind, .fullRescan)
        XCTAssertTrue(active.postLayoutActions.isEmpty)
        XCTAssertFalse(active.needsVisibilityReconciliation)

        let pending = try XCTUnwrap(refreshController.layoutState.pendingRefresh)
        XCTAssertEqual(pending.kind, .visibilityRefresh)
        XCTAssertEqual(pending.reason, .appUnhidden)
        XCTAssertEqual(pending.postLayoutActions.count, 2)

        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)

        XCTAssertEqual(actionRefreshKinds, [.visibilityRefresh, .visibilityRefresh])
        XCTAssertNil(refreshController.layoutState.activeRefresh)
        XCTAssertNil(refreshController.layoutState.pendingRefresh)
        let trace = AppVisibilityTrace.shared.dump()
        XCTAssertTrue(trace.contains("event=refresh visibility=hidden outcome=queued"))
        XCTAssertTrue(trace.contains("event=refresh visibility=visible outcome=coalesced"))
        XCTAssertTrue(trace.contains("event=refresh visibility=visible outcome=started"))
        XCTAssertTrue(trace.contains("event=refresh visibility=visible outcome=completed"))
    }

    func testDisplayLinkLatencyActivityAcquiresOnceAndEndsWhenLastLinkStops() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let controller = WindowAdmissionTestSupport.controller()
        let refreshController = controller.layoutRefreshController
        defer { refreshController.resetState() }

        var begunOptions: [ProcessInfo.ActivityOptions] = []
        var begunReasons: [String] = []
        var begunTokens: [NSObject] = []
        var endedTokens: [NSObjectProtocol] = []
        refreshController.beginDisplayLinkActivityForTests = { options, reason in
            let token = NSObject()
            begunOptions.append(options)
            begunReasons.append(reason)
            begunTokens.append(token)
            return token
        }
        refreshController.endDisplayLinkActivityForTests = { token in
            endedTokens.append(token)
        }

        let primaryDisplayId = try XCTUnwrap(screen.displayId)
        let secondaryDisplayId = primaryDisplayId &+ 1
        let primaryLink = try XCTUnwrap(refreshController.getOrCreateDisplayLink(for: primaryDisplayId))
        XCTAssertTrue(refreshController.getOrCreateDisplayLink(for: primaryDisplayId) === primaryLink)
        XCTAssertEqual(begunTokens.count, 1)
        XCTAssertEqual(begunOptions[0], LayoutRefreshState.displayLinkLatencyActivityOptions)
        XCTAssertTrue(begunOptions[0].contains(.userInitiatedAllowingIdleSystemSleep))
        XCTAssertTrue(begunOptions[0].contains(.latencyCritical))
        XCTAssertFalse(begunOptions[0].contains(.idleSystemSleepDisabled))
        XCTAssertEqual(begunReasons[0], LayoutRefreshState.displayLinkLatencyActivityReason)
        XCTAssertTrue(endedTokens.isEmpty)
        XCTAssertNotNil(refreshController.layoutState.displayLinkLatencyActivity)

        let dummyTarget = DummyDisplayLinkTarget()
        let secondaryLink = screen.displayLink(
            target: dummyTarget,
            selector: #selector(DummyDisplayLinkTarget.handleDisplayLink(_:))
        )
        refreshController.layoutState.displayLinksByDisplay[secondaryDisplayId] = secondaryLink
        XCTAssertTrue(refreshController.getOrCreateDisplayLink(for: secondaryDisplayId) === secondaryLink)
        XCTAssertEqual(begunTokens.count, 1)

        refreshController.stopDisplayLinkIfIdle(for: primaryDisplayId)
        XCTAssertTrue(endedTokens.isEmpty)
        XCTAssertNotNil(refreshController.layoutState.displayLinkLatencyActivity)

        refreshController.stopDisplayLinkIfIdle(for: secondaryDisplayId)
        XCTAssertEqual(endedTokens.count, 1)
        XCTAssertTrue(endedTokens[0] === begunTokens[0])
        XCTAssertNil(refreshController.layoutState.displayLinkLatencyActivity)
    }

    func testDisplayLinkLatencyActivityEndsOnDisconnectAndResetAndSkipsFailedCreation() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let controller = WindowAdmissionTestSupport.controller()
        let refreshController = controller.layoutRefreshController
        defer { refreshController.resetState() }

        var begunTokens: [NSObject] = []
        var endedTokens: [NSObjectProtocol] = []
        refreshController.beginDisplayLinkActivityForTests = { _, _ in
            let token = NSObject()
            begunTokens.append(token)
            return token
        }
        refreshController.endDisplayLinkActivityForTests = { token in
            endedTokens.append(token)
        }

        let displayId = try XCTUnwrap(screen.displayId)
        refreshController.displayLinkCreationAllowedForTests = { _ in false }
        XCTAssertNil(refreshController.getOrCreateDisplayLink(for: displayId))
        XCTAssertTrue(begunTokens.isEmpty)
        XCTAssertNil(refreshController.layoutState.displayLinkLatencyActivity)

        refreshController.displayLinkCreationAllowedForTests = nil
        _ = try XCTUnwrap(refreshController.getOrCreateDisplayLink(for: displayId))
        XCTAssertEqual(begunTokens.count, 1)
        XCTAssertTrue(endedTokens.isEmpty)

        refreshController.cleanupForMonitorDisconnect(displayId: displayId, migrateAnimations: false)
        XCTAssertEqual(endedTokens.count, 1)
        XCTAssertTrue(endedTokens[0] === begunTokens[0])
        XCTAssertNil(refreshController.layoutState.displayLinkLatencyActivity)

        _ = try XCTUnwrap(refreshController.getOrCreateDisplayLink(for: displayId))
        XCTAssertEqual(begunTokens.count, 2)

        refreshController.resetState()
        XCTAssertEqual(endedTokens.count, 2)
        XCTAssertTrue(endedTokens[1] === begunTokens[1])
        XCTAssertNil(refreshController.layoutState.displayLinkLatencyActivity)
    }
}
