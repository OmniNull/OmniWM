// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class DurableParkTests: XCTestCase {
    func testClampedPortraitParkRequiresAXVerificationOfCorrectedPosition() throws {
        for failure: AXFrameWriteFailureReason in [.verificationMismatch, .positionWriteFailed(.failure)] {
            try assertClampedPortraitParkRequiresAXVerification(failure: failure)
        }
    }

    private func assertClampedPortraitParkRequiresAXVerification(failure: AXFrameWriteFailureReason) throws {
        let fixture = try Self.layoutParkFixture(pid: 972_001, windowId: 972_101, isAnimationTick: true)
        let controller = fixture.controller
        let manager = controller.axManager
        let portrait = Monitor(
            id: fixture.monitor.id,
            displayId: fixture.monitor.displayId,
            frame: CGRect(x: -1440, y: -2560, width: 1440, height: 2560),
            visibleFrame: CGRect(x: -1440, y: -2560, width: 1440, height: 2530),
            hasNotch: false,
            name: "Portrait"
        )
        let laptop = Monitor(
            id: .init(displayId: 78), displayId: 78,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
            hasNotch: true, name: "Laptop"
        )
        let lower = Monitor(
            id: .init(displayId: 79), displayId: 79,
            frame: CGRect(x: -4000, y: -4000, width: 2560, height: 1440),
            visibleFrame: CGRect(x: -4000, y: -4000, width: 2560, height: 1410),
            hasNotch: false, name: "Lower"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([portrait, laptop, lower])
        _ = controller.workspaceManager.moveWorkspaceToMonitor(fixture.workspaceId, to: portrait.id, force: true)
        _ = controller.workspaceManager.focusWorkspace(id: fixture.workspaceId)
        XCTAssertEqual(controller.workspaceManager.monitor(for: fixture.workspaceId)?.id, portrait.id)
        let hidden = try XCTUnwrap(controller.workspaceManager.hiddenState(for: fixture.token))
        controller.workspaceManager.setHiddenState(HiddenState(
            proportionalPosition: hidden.proportionalPosition,
            referenceMonitorId: hidden.referenceMonitorId,
            reason: .layoutTransient(.right)
        ), for: fixture.token)
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: fixture.token))
        let insets = (horizontal: CGFloat(14), bottom: CGFloat(14), top: CGFloat(10))
        let workingFrame = CGRect(
            x: portrait.visibleFrame.minX + insets.horizontal,
            y: portrait.visibleFrame.minY + insets.bottom,
            width: portrait.visibleFrame.width - insets.horizontal * 2,
            height: portrait.visibleFrame.height - insets.bottom - insets.top
        )
        let reveal = LayoutRefreshController.hiddenWindowEdgeRevealEpsilon
        let target = AXFrameApplicationTarget(
            pid: entry.pid, window: try XCTUnwrap(entry.axRef),
            frame: CGRect(
                origin: CGPoint(x: workingFrame.minX, y: portrait.visibleFrame.maxY - reveal), size: workingFrame.size
            )
        )
        let request = try XCTUnwrap(manager.prepareParkFrameApplications([target]).first)
        let clamped = CGRect(
            x: laptop.frame.minX - workingFrame.width + portrait.frame.maxY - workingFrame.maxY,
            y: portrait.frame.maxY, width: workingFrame.width, height: laptop.visibleFrame.height
        )
        XCTAssertFalse(clamped.intersection(laptop.frame).isEmpty)
        let result = WindowAdmissionTestSupport.frameResult(
            request: request, observed: clamped, failure: failure
        )
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        manager.handleParkFrameApplyResults([result])

        let repaired = try XCTUnwrap(manager.parkTargetFrame(for: entry.windowId))
        let expected = CGRect(
            origin: CGPoint(
                x: portrait.frame.minX - clamped.width + reveal,
                y: min(portrait.visibleFrame.midY - clamped.height / 2, portrait.visibleFrame.maxY - clamped.height)
            ),
            size: clamped.size
        )
        XCTAssertEqual(repaired, expected)
        XCTAssertTrue(repaired.intersection(laptop.frame).isNull)
        XCTAssertTrue(repaired.intersection(lower.frame).isNull)
        XCTAssertEqual(repaired.intersection(portrait.frame).width, reveal)
        XCTAssertNil(manager.pendingParkFrameRequest(for: entry.windowId))
        XCTAssertFalse(Self.frameTrace(fixture).contains("park-ledger-prepared/retry"))

        let corrected = AXFrameApplicationTarget(pid: entry.pid, window: try XCTUnwrap(entry.axRef), frame: repaired)
        let correctedRequest = try XCTUnwrap(manager.prepareParkFrameApplications([corrected]).first)
        XCTAssertTrue(manager.processParkFrameApplyResults([
            WindowAdmissionTestSupport.successfulFrameResult(request: correctedRequest)
        ]).isEmpty)
        XCTAssertEqual(manager.verifiedParkFrame(for: entry.windowId), repaired)

        FrameApplyTrace.shared.beginCapture()
        XCTAssertTrue(controller.layoutRefreshController.hideWindow(
            entry, monitor: portrait, side: .right, reason: .layoutTransient, observedFrame: repaired
        ))
        XCTAssertFalse(Self.frameTrace(fixture).contains("park-ledger-prepared"))
        XCTAssertNil(manager.pendingParkFrameRequest(for: entry.windowId))
    }

    func testLayoutTransientPositionOnlyDriftReissuesAXPark() throws {
        let fixture = try Self.layoutParkFixture(pid: 971_001, windowId: 971_101, isAnimationTick: true)
        let manager = fixture.controller.axManager
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: fixture.token))
        let hidden = fixture.controller.workspaceManager.hiddenState(for: fixture.token)
        manager.clearSkyLightLivePosition(for: fixture.token.windowId)
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        fixture.controller.layoutRefreshController.repairLayoutTransientPark(
            for: entry, side: .left, observedFrame: CGRect(x: 100, y: 16, width: 800, height: 600)
        )

        XCTAssertNil(manager.skyLightLivePosition(for: fixture.token.windowId))
        XCTAssertNil(manager.verifiedParkFrame(for: fixture.token.windowId))
        XCTAssertEqual(manager.parkTargetFrame(for: fixture.token.windowId), fixture.parkedFrame)
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: fixture.token), hidden)
        XCTAssertTrue(Self.frameTrace(fixture).contains("outcome=ax-park-failed/contextUnavailable"))
        XCTAssertFalse(manager.prepareParkFrameApplications([
            .init(pid: entry.pid, window: try XCTUnwrap(entry.axRef), frame: fixture.parkedFrame)
        ]).isEmpty)
    }

    func testRejectedLayoutTransientPositionKeepsBoundedRetryBudget() throws {
        for reason: AXFrameWriteFailureReason in [.verificationMismatch, .positionWriteFailed(.failure)] {
            try assertRejectedLayoutTransientPositionKeepsBoundedRetryBudget(reason: reason)
        }
    }

    private func assertRejectedLayoutTransientPositionKeepsBoundedRetryBudget(reason: AXFrameWriteFailureReason) throws {
        let fixture = try Self.layoutParkFixture(pid: 971_004, windowId: 971_104, isAnimationTick: true)
        let manager = fixture.controller.axManager
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: fixture.token))
        let target = AXFrameApplicationTarget(
            pid: entry.pid, window: try XCTUnwrap(entry.axRef), frame: fixture.parkedFrame
        )
        let request = try XCTUnwrap(manager.prepareParkFrameApplications([target]).first)
        let observed = fixture.parkedFrame.offsetBy(dx: 100, dy: 0)
        func failure(_ request: AXFrameApplicationRequest) -> AXFrameApplyResult {
            WindowAdmissionTestSupport.frameResult(
                request: request, observed: observed, failure: reason
            )
        }
        let repair = fixture.controller.layoutRefreshController.repairLayoutTransientPark(after:)

        let retries = manager.parkLedger.processParkFrameApplyResults([failure(request)], onFailure: repair)
        let retry = try XCTUnwrap(retries.first)
        XCTAssertEqual(retries.count, 1)
        XCTAssertEqual(retry.frame, target.frame)
        XCTAssertEqual(manager.pendingParkFrameRequest(for: entry.windowId), retry)

        XCTAssertTrue(manager.parkLedger.processParkFrameApplyResults([failure(retry)], onFailure: repair).isEmpty)
        XCTAssertNil(manager.pendingParkFrameRequest(for: entry.windowId))
        XCTAssertNil(manager.verifiedParkFrame(for: entry.windowId))
        XCTAssertTrue(manager.pendingParkWindowIds.contains(entry.windowId))
    }

    func testLayoutTransientPositionRepairIgnoresAnAlreadyParkedWindow() throws {
        let fixture = try Self.layoutParkFixture(pid: 971_003, windowId: 971_103, isAnimationTick: true)
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: fixture.token))
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        fixture.controller.layoutRefreshController.repairLayoutTransientPark(
            for: entry, side: .left, observedFrame: fixture.parkedFrame
        )

        XCTAssertEqual(Self.frameTrace(fixture), "none")
    }

    func testInactiveParkingKeepsScreenContactFromZoomClampedFrames() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        let upperMonitor = Monitor(
            id: .init(displayId: 78),
            displayId: 78,
            frame: CGRect(x: 2560, y: 1440, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 2560, y: 1440, width: 1920, height: 1050),
            hasNotch: false,
            name: "Upper"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor, upperMonitor])
        let frames = [
            CGRect(x: 623, y: 365, width: 1314, height: 710),
            CGRect(x: 2560, y: 774, width: 1314, height: 710),
            CGRect(x: -1274, y: 700, width: 1314, height: 710)
        ]
        for frame in frames {
            let origin = try XCTUnwrap(controller.layoutRefreshController.liveFrameHideOrigin(
                for: frame,
                monitor: monitor,
                side: .right,
                reason: .workspaceInactive
            ))
            let parkedFrame = CGRect(origin: origin, size: frame.size)
            XCTAssertEqual(
                parkedFrame.intersection(monitor.frame).width, LayoutRefreshController.hiddenWindowEdgeRevealEpsilon
            )
            XCTAssertTrue(parkedFrame.intersection(upperMonitor.frame).isNull)
            XCTAssertEqual(origin.y, frame.minY)
        }
    }

    private func hideFixture(pid: pid_t, windowId: Int) throws -> (
        controller: WMController, monitor: Monitor, workspaceId: WorkspaceDescriptor.ID, token: WindowToken
    ) {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let token = controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid, windowId: windowId, to: workspaceId
        )
        _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
        return (controller, monitor, workspaceId, token)
    }

    private static func leftHidePlan(
        workspaceId: WorkspaceDescriptor.ID, monitor: Monitor, token: WindowToken, isAnimationTick: Bool
    ) -> WorkspaceLayoutPlan {
        var diff = WorkspaceLayoutDiff()
        diff.visibilityChanges.append(.hide(token, side: .left))
        return plan(workspaceId: workspaceId, monitor: monitor, diff: diff, isAnimationTick: isAnimationTick)
    }

    func testTickHideTakesTheAppliedFrameWithoutAReadAndTheSettledHideUsesTheRealSize() throws {
        let fixture = try hideFixture(pid: 951_101, windowId: 951_201)
        let refresh = fixture.controller.layoutRefreshController
        let applied = CGRect(x: 100, y: 16, width: 800, height: 600)
        let constrainedSize = CGSize(width: 960, height: 640)
        fixture.controller.axManager.confirmFrameWrite(for: fixture.token.windowId, frame: applied)
        XCTAssertNil(fixture.controller.axManager.skyLightLivePosition(for: fixture.token.windowId))
        var physical = CGRect(origin: applied.origin, size: constrainedSize)
        var reads = 0
        refresh.fastFrameProvider = { _, _ in
            reads += 1
            return physical
        }

        XCTAssertTrue(refresh.executeLayoutPlan(Self.leftHidePlan(
            workspaceId: fixture.workspaceId, monitor: fixture.monitor, token: fixture.token, isAnimationTick: true
        )))
        XCTAssertEqual(reads, 0)
        let tickOrigin = try XCTUnwrap(fixture.controller.axManager.skyLightLivePosition(for: fixture.token.windowId))
        XCTAssertEqual(tickOrigin, refresh.liveFrameHideOrigin(
            for: applied, monitor: fixture.monitor, side: .left, reason: .layoutTransient
        ))

        physical = CGRect(origin: tickOrigin, size: constrainedSize)
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        XCTAssertTrue(refresh.executeLayoutPlan(Self.leftHidePlan(
            workspaceId: fixture.workspaceId, monitor: fixture.monitor, token: fixture.token, isAnimationTick: false
        )))
        XCTAssertEqual(reads, 1)
        let settledOrigin = try XCTUnwrap(refresh.liveFrameHideOrigin(
            for: physical, monitor: fixture.monitor, side: .left, reason: .layoutTransient
        ))
        XCTAssertNotEqual(settledOrigin.x, tickOrigin.x)
        let settled = FrameApplyTrace.shared.dump().split(separator: "\n").filter {
            $0.contains("win=\(fixture.token.windowId) ") && $0.contains("event=outcome=sls-park-intent/settled")
        }
        XCTAssertEqual(settled.count, 1)
        XCTAssertEqual(
            settled.filter {
                $0.contains("target=\(TraceFormat.rect(CGRect(origin: settledOrigin, size: constrainedSize)))")
            }.count,
            1
        )
    }

    func testSettledHideReadsEveryHiddenWindowInOneQuery() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let tokens = (0 ..< 3).map { index in
            let pid = pid_t(951_501 + index), windowId = 951_601 + index
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid, windowId: windowId, to: workspaceId
            )
            _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
            return token
        }
        let bounds = Dictionary(uniqueKeysWithValues: tokens.enumerated().map { index, token in
            (UInt32(token.windowId), CGRect(x: 100 + CGFloat(index), y: 16, width: 800, height: 600))
        })
        let refresh = controller.layoutRefreshController
        var batches: [Set<UInt32>] = []
        var singleReads = 0
        refresh.windowBoundsProvider = { windowIds in
            batches.append(Set(windowIds))
            return bounds
        }
        refresh.fastFrameProvider = { _, _ in
            singleReads += 1
            return nil
        }
        var diff = WorkspaceLayoutDiff()
        diff.visibilityChanges = tokens.map { .hide($0, side: .left) }
        var plan = EffectPlan()
        plan.workspacePlans = [
            Self.plan(workspaceId: workspaceId, monitor: monitor, diff: diff, isAnimationTick: false)
        ]

        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        XCTAssertTrue(refresh.executeEffectPlan(plan, generation: refresh.layoutState.refreshGeneration))

        XCTAssertEqual(batches, [Set(bounds.keys)])
        XCTAssertEqual(singleReads, 0)
        let trace = FrameApplyTrace.shared.dump().split(separator: "\n")
        for token in tokens {
            let frame = ScreenCoordinateSpace.toAppKit(rect: try XCTUnwrap(bounds[UInt32(token.windowId)]))
            let origin = try XCTUnwrap(refresh.liveFrameHideOrigin(
                for: frame, monitor: monitor, side: .left, reason: .layoutTransient
            ))
            let target = "target=\(TraceFormat.rect(CGRect(origin: origin, size: frame.size)))"
            let settled = trace.filter {
                $0.contains("win=\(token.windowId) ") && $0.contains("event=outcome=sls-park-intent/settled")
            }
            XCTAssertEqual(settled.filter { $0.contains(target) }.count, 1)
        }

        let terminal = try XCTUnwrap(plan.workspacePlans.first)
        let omitted = try XCTUnwrap(tokens.last)
        var fallback: [WindowToken] = []
        refresh.fastFrameProvider = { token, _ in
            fallback.append(token)
            return bounds[UInt32(token.windowId)].map { ScreenCoordinateSpace.toAppKit(rect: $0) }
        }
        refresh.windowBoundsProvider = { ids in
            batches.append(Set(ids))
            return bounds.filter { $0.key != UInt32(omitted.windowId) }
        }
        batches.removeAll()
        SkyLight.shared.withTransactionScope {
            XCTAssertTrue(refresh.executeLayoutPlan(terminal))
        }
        XCTAssertEqual(batches, [Set(bounds.keys)])
        XCTAssertEqual(fallback, [omitted])

        refresh.windowBoundsProvider = { ids in
            batches.append(Set(ids))
            return bounds
        }
        SkyLight.shared.withTransactionScope {
            XCTAssertTrue(refresh.executeLayoutPlan(terminal))
        }
        XCTAssertEqual(batches, [Set(bounds.keys), Set(bounds.keys)])
        XCTAssertEqual(fallback, [omitted])
    }

    func testRelayoutDuringASlideTrustsKnownFramesAndTheSettledHideRereadsThem() throws {
        let fixture = try hideFixture(pid: 951_701, windowId: 951_801)
        let refresh = fixture.controller.layoutRefreshController
        let applied = CGRect(x: 100, y: 16, width: 800, height: 600)
        let constrainedSize = CGSize(width: 960, height: 640)
        fixture.controller.axManager.confirmFrameWrite(for: fixture.token.windowId, frame: applied)
        var reads = 0
        refresh.fastFrameProvider = { _, _ in
            reads += 1
            return CGRect(origin: applied.origin, size: constrainedSize)
        }
        var duringSlide = Self.leftHidePlan(
            workspaceId: fixture.workspaceId, monitor: fixture.monitor, token: fixture.token, isAnimationTick: false
        )
        duringSlide.isSlideInFlight = true

        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        XCTAssertTrue(refresh.executeLayoutPlan(duringSlide))
        XCTAssertEqual(reads, 0)
        let trustedOrigin = try XCTUnwrap(refresh.liveFrameHideOrigin(
            for: applied, monitor: fixture.monitor, side: .left, reason: .layoutTransient
        ))
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: fixture.token)?.referenceMonitorId,
            fixture.monitor.id
        )
        XCTAssertEqual(fixture.controller.axManager.parkTargetFrame(for: fixture.token.windowId)?.origin, trustedOrigin)

        XCTAssertTrue(refresh.executeLayoutPlan(Self.leftHidePlan(
            workspaceId: fixture.workspaceId, monitor: fixture.monitor, token: fixture.token, isAnimationTick: false
        )))
        XCTAssertEqual(reads, 1)
        let rereadOrigin = try XCTUnwrap(refresh.liveFrameHideOrigin(
            for: CGRect(origin: applied.origin, size: constrainedSize),
            monitor: fixture.monitor, side: .left, reason: .layoutTransient
        ))
        XCTAssertNotEqual(rereadOrigin.x, trustedOrigin.x)
        XCTAssertEqual(fixture.controller.axManager.parkTargetFrame(for: fixture.token.windowId)?.origin, rereadOrigin)
    }

    func testRelayoutDuringASlideQueriesOnlyWindowsWithNoKnownFrame() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let tokens = (0 ..< 4).map { index in
            let pid = pid_t(951_711 + index), windowId = 951_811 + index
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid, windowId: windowId, to: workspaceId
            )
            _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
            return token
        }
        let refresh = controller.layoutRefreshController
        let appliedOnly = tokens[0], parkedOnly = tokens[1], unknown = Array(tokens[2...])
        let physical = CGRect(x: 100, y: 16, width: 800, height: 600)
        controller.axManager.confirmFrameWrite(for: appliedOnly.windowId, frame: physical)
        var batches: [Set<UInt32>] = []
        var singleReads = 0
        refresh.windowBoundsProvider = { windowIds in
            batches.append(Set(windowIds))
            return Dictionary(uniqueKeysWithValues: windowIds.map { ($0, physical) })
        }
        refresh.fastFrameProvider = { _, _ in
            singleReads += 1
            return physical
        }
        func effectPlan(_ hidden: [WindowToken], slideInFlight: Bool) -> EffectPlan {
            var diff = WorkspaceLayoutDiff()
            diff.visibilityChanges = hidden.map { .hide($0, side: .left) }
            var layout = Self.plan(workspaceId: workspaceId, monitor: monitor, diff: diff, isAnimationTick: false)
            layout.isSlideInFlight = slideInFlight
            var plan = EffectPlan()
            plan.workspacePlans = [layout]
            return plan
        }

        XCTAssertTrue(refresh.executeEffectPlan(
            effectPlan([parkedOnly], slideInFlight: false),
            generation: refresh.layoutState.refreshGeneration
        ))
        XCTAssertNil(controller.axManager.lastAppliedFrame(for: parkedOnly.windowId))
        XCTAssertNotNil(controller.axManager.parkTargetFrame(for: parkedOnly.windowId))
        singleReads = 0

        XCTAssertTrue(refresh.executeEffectPlan(
            effectPlan(tokens, slideInFlight: true),
            generation: refresh.layoutState.refreshGeneration
        ))
        XCTAssertEqual(batches, [Set(unknown.map { UInt32($0.windowId) })])
        XCTAssertEqual(singleReads, 0)
    }

    func testOnlyTheWorkspaceStillMovingPlansAsASlide() throws {
        let controller = Self.controller()
        let moving = Self.monitor()
        let still = Monitor(
            id: .init(displayId: 951_900),
            displayId: 951_900,
            frame: moving.frame.offsetBy(dx: moving.frame.width, dy: 0),
            visibleFrame: moving.visibleFrame.offsetBy(dx: moving.frame.width, dy: 0),
            hasNotch: false,
            name: "Still"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([moving, still])
        let movingId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let stillId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "2", createIfMissing: true))
        _ = controller.workspaceManager.setActiveWorkspace(movingId, on: moving.id)
        _ = controller.workspaceManager.setActiveWorkspace(stillId, on: still.id)
        controller.niriLayoutHandler.enableNiriLayout()
        for (index, workspaceId) in [movingId, stillId].enumerated() {
            let pid = pid_t(951_901 + index), windowId = 951_911 + index
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid, windowId: windowId, to: workspaceId
            )
            _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
        }
        func plans(closing oldFrames: [WindowToken: CGRect] = [:]) -> [WorkspaceDescriptor.ID: Bool] {
            let seed = NiriWindowRemovalSeed(removedNodeIds: [], oldFrames: oldFrames, removedColumn: false)
            let plans = controller.workspaceManager.withBatchedLayoutBuild {
                controller.niriLayoutHandler.layoutWithNiriEngine(
                    activeWorkspaces: [movingId, stillId],
                    removalSeeds: [stillId: seed]
                )
            }
            return Dictionary(uniqueKeysWithValues: plans.map { ($0.workspaceId, $0.isSlideInFlight) })
        }
        XCTAssertEqual(plans(), [movingId: false, stillId: false])

        controller.workspaceManager.withNiriViewportState(for: movingId) { state in
            state.animateViewOffsetRestore(
                state.viewOffset + moving.frame.width,
                motion: MotionSnapshot(animationsEnabled: true)
            )
        }
        XCTAssertEqual(plans(), [movingId: true, stillId: false])

        let frames = try XCTUnwrap(controller.niriEngine).captureWindowFrames(in: stillId, excluding: [])
        XCTAssertFalse(frames.isEmpty)
        XCTAssertEqual(plans(closing: frames)[stillId], false)
        XCTAssertEqual(plans(closing: frames.mapValues { $0.offsetBy(dx: $0.width, dy: 0) })[stillId], true)
    }

    func testTickHideReadsTheWindowWhenNoFrameWasApplied() throws {
        let fixture = try hideFixture(pid: 951_301, windowId: 951_401)
        let refresh = fixture.controller.layoutRefreshController
        XCTAssertNil(fixture.controller.axManager.lastAppliedFrame(for: fixture.token.windowId))
        let physical = CGRect(x: 100, y: 16, width: 800, height: 600)
        var reads = 0
        refresh.fastFrameProvider = { _, _ in
            reads += 1
            return physical
        }
        XCTAssertTrue(refresh.executeLayoutPlan(Self.leftHidePlan(
            workspaceId: fixture.workspaceId, monitor: fixture.monitor, token: fixture.token, isAnimationTick: true
        )))
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(
            fixture.controller.axManager.skyLightLivePosition(for: fixture.token.windowId),
            refresh.liveFrameHideOrigin(
                for: physical, monitor: fixture.monitor, side: .left, reason: .layoutTransient
            )
        )
    }

    func testMatchingSkyLightFrameStaysPendingUntilVerifiedAXPark() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()

        let axRef = AXWindowRef(element: AXUIElementCreateApplication(951_001), windowId: 951_101)
        let token = controller.workspaceManager.addWindow(
            axRef,
            pid: 951_001, windowId: 951_101, to: workspaceId
        )
        _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)

        let onscreenFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        var physicalFrame = onscreenFrame
        controller.layoutRefreshController.fastFrameProvider = { queriedToken, _ in
            queriedToken == token ? physicalFrame : nil
        }

        XCTAssertTrue(
            controller.layoutRefreshController.executeLayoutPlan(
                Self.hidePlan(workspaceId: workspaceId, monitor: monitor, token: token)
            )
        )
        XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: token.windowId))
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=sls-park-intent/animation"))
        XCTAssertFalse(FrameApplyTrace.shared.dump().contains("outcome=ax-park-"))
        let parkOrigin = try XCTUnwrap(controller.axManager.skyLightLivePosition(for: token.windowId))

        FrameApplyTrace.shared.beginCapture()
        physicalFrame = CGRect(origin: parkOrigin, size: onscreenFrame.size)
        XCTAssertTrue(
            controller.layoutRefreshController.executeLayoutPlan(
                Self.hidePlan(
                    workspaceId: workspaceId,
                    monitor: monitor,
                    token: token,
                    isAnimationTick: false
                )
            )
        )
        XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        XCTAssertNil(controller.axManager.verifiedParkFrame(for: token.windowId))
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=sls-park-intent/settled"))
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=ax-park-failed/contextUnavailable"))

        let parkFrame = CGRect(origin: parkOrigin, size: onscreenFrame.size)
        let request = try XCTUnwrap(
            controller.axManager.prepareParkFrameApplications([
                .init(pid: token.pid, window: axRef, frame: parkFrame)
            ]).first
        )
        XCTAssertTrue(request.verify)
        XCTAssertTrue(
            controller.axManager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: request)
            ]).isEmpty
        )
        XCTAssertFalse(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        XCTAssertEqual(controller.axManager.verifiedParkFrame(for: token.windowId), parkFrame)
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=ax-park-confirmed"))
        XCTAssertNotNil(controller.workspaceManager.hiddenState(for: token))
        XCTAssertEqual(controller.workspaceManager.invariantViolationCountsDump(), "clean")
    }

    func testLayoutTransientHidesReadEachWindowFrameAndPreserveItsSize() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()

        let pid: pid_t = 953_001
        let tokens = (0 ..< 3).map { index in
            let windowId = 953_101 + index
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid, windowId: windowId, to: workspaceId
            )
            _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
            return token
        }
        let frames = Dictionary(uniqueKeysWithValues: tokens.enumerated().map { index, token in
            (token, CGRect(x: 100, y: 16, width: 800 + index * 100, height: 600))
        })
        var reads: [WindowToken] = []
        controller.layoutRefreshController.fastFrameProvider = { token, _ in
            reads.append(token)
            return frames[token]
        }

        var diff = WorkspaceLayoutDiff()
        for token in tokens {
            diff.visibilityChanges.append(.hide(token, side: .left))
        }
        XCTAssertTrue(
            controller.layoutRefreshController.executeLayoutPlan(
                Self.plan(workspaceId: workspaceId, monitor: monitor, diff: diff)
            )
        )

        XCTAssertEqual(reads, tokens)
        for token in tokens {
            let frame = try XCTUnwrap(frames[token])
            let parkOrigin = try XCTUnwrap(controller.layoutRefreshController.liveFrameHideOrigin(
                for: frame,
                monitor: monitor,
                side: .left,
                reason: .layoutTransient
            ))
            XCTAssertEqual(controller.axManager.skyLightLivePosition(for: token.windowId), parkOrigin)
            XCTAssertEqual(
                CGRect(origin: parkOrigin, size: frame.size).intersection(monitor.frame).width,
                LayoutRefreshController.hiddenWindowEdgeRevealEpsilon
            )
            XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        }
    }

    func testAnimationTickDiffSkipsPendingParksAlreadyMovedBySkyLight() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)

        let pid: pid_t = 954_001
        let tokens = (0 ..< 8).map { index in
            let windowId = 954_101 + index
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid, windowId: windowId, to: workspaceId
            )
            _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
            return token
        }
        let onscreenFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        controller.layoutRefreshController.fastFrameProvider = { _, _ in onscreenFrame }
        let handler = controller.layoutRefreshController.niriHandler
        let viewportState = controller.workspaceManager.niriViewportState(for: workspaceId)
        XCTAssertTrue(handler.applyFramesOnDemand(
            wsId: workspaceId,
            state: viewportState,
            engine: engine,
            monitor: monitor
        ))

        let parked = tokens.filter { controller.workspaceManager.hiddenState(for: $0) != nil }
        XCTAssertGreaterThanOrEqual(parked.count, 2)
        let movedBySkyLight = try XCTUnwrap(parked.first)
        let awaitingMove = try XCTUnwrap(parked.last)
        for token in parked {
            controller.axManager.markParkPending(for: token.windowId, pid: pid)
        }
        controller.axManager.recordSkyLightMove(windowId: movedBySkyLight.windowId, origin: .zero)

        let snapshot = try XCTUnwrap(handler.makeWorkspaceSnapshot(
            workspaceId: workspaceId,
            monitor: monitor,
            options: .init(
                viewportState: viewportState,
                useScrollAnimationPath: true,
                removalSeed: nil,
                isActiveWorkspace: true
            )
        ))
        let plan = handler.buildOnDemandLayoutPlan(
            snapshot: snapshot,
            engine: engine,
            monitor: monitor,
            animationTime: ProcessInfo.processInfo.systemUptime,
            settlesAnimation: false
        )
        let rehidden = Set(plan.diff.visibilityChanges.compactMap { change -> WindowToken? in
            guard case let .hide(token, _) = change else { return nil }
            return token
        })

        XCTAssertFalse(rehidden.contains(movedBySkyLight))
        XCTAssertTrue(rehidden.contains(awaitingMove))
    }

    func testLayoutParkedWindowThatGrowsIsReparkedWhenIdle() async throws {
        let fixture = try Self.layoutParkFixture(pid: 969_001, windowId: 969_101, isAnimationTick: false)
        let grownFrame = CGRect(origin: fixture.parkedFrame.origin, size: CGSize(width: 1000, height: 600))

        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        let observedFrame = await Self.deliverFrameChange(
            grownFrame,
            token: fixture.token,
            controller: fixture.controller
        )

        let reparkedFrame = try Self.leftParkFrame(
            for: observedFrame,
            monitor: fixture.monitor,
            reason: .layoutTransient,
            controller: fixture.controller
        )
        XCTAssertEqual(reparkedFrame.minX, fixture.parkedFrame.minX - (grownFrame.width - fixture.parkedFrame.width))
        XCTAssertEqual(Self.settledParkEventCount(windowId: fixture.token.windowId, target: reparkedFrame), 1)
    }

    func testLayoutParkedWindowThatGrowsDuringScrollIsReparkedWithoutWaitingForSettle() async throws {
        let fixture = try Self.layoutParkFixture(pid: 969_002, windowId: 969_102, isAnimationTick: true)
        XCTAssertNotNil(fixture.controller.axManager.skyLightLivePosition(for: fixture.token.windowId))
        XCTAssertTrue(fixture.controller.layoutRefreshController.niriHandler.registerScrollAnimation(
            fixture.workspaceId,
            on: fixture.monitor.displayId
        ))
        let grownFrame = CGRect(origin: fixture.parkedFrame.origin, size: CGSize(width: 1000, height: 600))

        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        let observedFrame = await Self.deliverFrameChange(
            grownFrame,
            token: fixture.token,
            controller: fixture.controller
        )

        let reparkedFrame = try Self.leftParkFrame(
            for: observedFrame,
            monitor: fixture.monitor,
            reason: .layoutTransient,
            controller: fixture.controller
        )
        XCTAssertEqual(Self.settledParkEventCount(windowId: fixture.token.windowId, target: reparkedFrame), 1)
        XCTAssertTrue(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.workspaceId))
    }

    func testLayoutParkedWindowPositionOnlyDriftReparksThroughAX() async throws {
        let fixture = try Self.layoutParkFixture(pid: 969_003, windowId: 969_103, isAnimationTick: false)

        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        for frame in [fixture.parkedFrame, fixture.parkedFrame.offsetBy(dx: 120, dy: 0)] {
            _ = await Self.deliverFrameChange(frame, token: fixture.token, controller: fixture.controller)
        }

        XCTAssertEqual(Self.settledParkEventCount(windowId: fixture.token.windowId, target: fixture.parkedFrame), 1)
    }

    func testInactiveParkedWindowThatGrowsIsReparked() async throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        let rightMonitor = Monitor(
            id: .init(displayId: 79),
            displayId: 79,
            frame: CGRect(x: 2560, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 2560, y: 0, width: 1920, height: 1050),
            hasNotch: false,
            name: "Right"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor, rightMonitor])
        _ = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let inactiveWorkspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(
            for: "2",
            createIfMissing: true
        ))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        XCTAssertEqual(controller.workspaceManager.monitor(for: inactiveWorkspaceId)?.id, monitor.id)
        XCTAssertEqual(controller.layoutRefreshController.preferredHideSide(for: monitor), .left)

        let pid: pid_t = 969_004
        let windowId = 969_104
        let axRef = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
        let token = controller.workspaceManager.addWindow(axRef, pid: pid, windowId: windowId, to: inactiveWorkspaceId)
        let onscreenFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        XCTAssertTrue(controller.layoutRefreshController.hideWindow(
            try XCTUnwrap(controller.workspaceManager.entry(for: token)),
            monitor: monitor,
            side: .left,
            reason: .workspaceInactive,
            observedFrame: onscreenFrame
        ))
        let parkFrame = try Self.leftParkFrame(
            for: onscreenFrame,
            monitor: monitor,
            reason: .workspaceInactive,
            controller: controller
        )
        let request = try XCTUnwrap(
            controller.axManager.prepareParkFrameApplications([
                .init(pid: pid, window: axRef, frame: parkFrame)
            ]).first
        )
        XCTAssertTrue(
            controller.axManager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: request)
            ]).isEmpty
        )
        XCTAssertEqual(controller.axManager.verifiedParkFrame(for: windowId), parkFrame)
        let grownFrame = CGRect(origin: parkFrame.origin, size: CGSize(width: 1000, height: 600))

        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        let observedFrame = await Self.deliverFrameChange(grownFrame, token: token, controller: controller)

        let reparkedFrame = try Self.leftParkFrame(
            for: observedFrame,
            monitor: monitor,
            reason: .workspaceInactive,
            controller: controller
        )
        XCTAssertEqual(reparkedFrame.minX, parkFrame.minX - (grownFrame.width - parkFrame.width))
        XCTAssertEqual(Self.settledParkEventCount(windowId: windowId, target: reparkedFrame), 1)
    }

    func testShowClearsPendingPark() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()

        let axRef = AXWindowRef(element: AXUIElementCreateApplication(952_001), windowId: 952_101)
        let token = controller.workspaceManager.addWindow(
            axRef,
            pid: 952_001, windowId: 952_101, to: workspaceId
        )
        _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
        let visibleFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        controller.layoutRefreshController.fastFrameProvider = { queriedToken, _ in
            queriedToken == token ? visibleFrame : nil
        }
        controller.axManager.confirmFrameWrite(for: token.windowId, frame: visibleFrame)

        XCTAssertTrue(
            controller.layoutRefreshController.executeLayoutPlan(
                Self.hidePlan(workspaceId: workspaceId, monitor: monitor, token: token)
            )
        )
        XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(token.windowId))

        let parkFrame = CGRect(
            x: monitor.frame.maxX - 1,
            y: visibleFrame.minY,
            width: visibleFrame.width,
            height: visibleFrame.height
        )
        let pendingRequest = try XCTUnwrap(
            controller.axManager.prepareParkFrameApplications([
                .init(pid: token.pid, window: axRef, frame: parkFrame)
            ]).first
        )
        controller.axManager.markParkPending(
            .init(pid: token.pid, window: axRef, frame: parkFrame)
        )
        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: token.windowId))

        var showDiff = WorkspaceLayoutDiff()
        showDiff.visibilityChanges.append(.show(token))
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        XCTAssertTrue(
            controller.layoutRefreshController.executeLayoutPlan(
                Self.plan(workspaceId: workspaceId, monitor: monitor, diff: showDiff)
            )
        )
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=ax-park-cancelled/revealed"))
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=skip/contextUnavailable"))
        XCTAssertFalse(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: token.windowId))
        XCTAssertNil(controller.axManager.verifiedParkFrame(for: token.windowId))
        controller.axManager.confirmFrameWrite(for: token.windowId, frame: visibleFrame)

        XCTAssertTrue(
            controller.axManager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: pendingRequest)
            ]).isEmpty
        )
        XCTAssertNil(controller.axManager.verifiedParkFrame(for: token.windowId))
        XCTAssertEqual(controller.axManager.lastAppliedFrame(for: token.windowId), visibleFrame)
        XCTAssertEqual(controller.workspaceManager.invariantViolationCountsDump(), "clean")
    }

    func testLayoutTransientShowUsesCurrentLayoutFrameInsteadOfHistoricalRestore() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")

        let pid: pid_t = 967_001
        let windowId = 967_101
        let axRef = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
        let token = controller.workspaceManager.addWindow(
            axRef,
            pid: pid,
            windowId: windowId,
            to: workspaceId
        )
        let historicalFrame = CGRect(x: 1304, y: 16, width: 1256, height: 1378)
        let plannedFrame = CGRect(x: 2559, y: 16, width: 1256, height: 1378)
        let proportionalPosition = controller.layoutRefreshController.proportionalPosition(
            topLeft: historicalFrame.topLeftCorner,
            in: monitor.frame
        )
        let hiddenState = HiddenState(
            proportionalPosition: proportionalPosition,
            referenceMonitorId: monitor.id,
            reason: .layoutTransient(.right)
        )
        XCTAssertEqual(
            LayoutDiffExecutor.frameBackedLayoutTransientRestoreFrame(
                hiddenState: hiddenState,
                frameChange: plannedFrame
            ),
            plannedFrame
        )
        XCTAssertNotEqual(
            LayoutDiffExecutor.frameBackedLayoutTransientRestoreFrame(
                hiddenState: hiddenState,
                frameChange: plannedFrame
            ),
            historicalFrame
        )
        for reason in [HiddenReason.workspaceInactive, .scratchpad] {
            XCTAssertNil(
                LayoutDiffExecutor.frameBackedLayoutTransientRestoreFrame(
                    hiddenState: HiddenState(
                        proportionalPosition: proportionalPosition,
                        referenceMonitorId: monitor.id,
                        reason: reason
                    ),
                    frameChange: plannedFrame
                )
            )
        }
        controller.workspaceManager.setHiddenState(hiddenState, for: token)
        controller.layoutRefreshController.fastFrameProvider = { queriedToken, _ in
            queriedToken == token ? plannedFrame : nil
        }
        let parkRequest = try XCTUnwrap(
            controller.axManager.prepareParkFrameApplications([
                AXFrameApplicationTarget(pid: pid, window: axRef, frame: plannedFrame)
            ]).first
        )
        XCTAssertTrue(
            controller.axManager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: parkRequest)
            ]).isEmpty
        )
        XCTAssertEqual(controller.axManager.verifiedParkFrame(for: windowId), plannedFrame)

        var diff = WorkspaceLayoutDiff()
        diff.visibilityChanges.append(.show(token))
        diff.frameChanges.append(
            LayoutFrameChange(token: token, frame: plannedFrame, forceApply: false)
        )
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        XCTAssertTrue(
            controller.layoutRefreshController.executeLayoutPlan(
                Self.plan(workspaceId: workspaceId, monitor: monitor, diff: diff)
            )
        )

        let trace = FrameApplyTrace.shared.dump()
        XCTAssertFalse(trace.contains("target=\(TraceFormat.rect(historicalFrame))"))
        XCTAssertTrue(trace.contains("target=\(TraceFormat.rect(plannedFrame))"))
        let plannedApplications = trace.split(separator: "\n").filter {
            $0.contains("win=\(windowId) ")
                && $0.contains("outcome=skip/contextUnavailable")
                && $0.contains("target=\(TraceFormat.rect(plannedFrame))")
        }
        XCTAssertEqual(plannedApplications.count, 1)
        XCTAssertNil(controller.workspaceManager.hiddenState(for: token))
        XCTAssertFalse(controller.axManager.pendingParkWindowIds.contains(windowId))
    }

    func testPendingRevealSuccessClearsParkRemarkedByOrdinaryWriteCallback() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")

        let pid: pid_t = 964_001
        let windowId = 964_101
        let axRef = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
        let token = controller.workspaceManager.addWindow(
            axRef,
            pid: pid,
            windowId: windowId,
            to: workspaceId,
            mode: .floating
        )
        let hiddenState = HiddenState(
            proportionalPosition: .zero,
            referenceMonitorId: monitor.id,
            reason: .scratchpad
        )
        let visibleFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        controller.workspaceManager.setScratchpadMembership(token, to: 1)
        controller.workspaceManager.setHiddenState(hiddenState, for: token)
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        let transactionId = try XCTUnwrap(
            controller.layoutRefreshController.beginPendingRevealTransaction(
                for: entry,
                hiddenState: hiddenState,
                targetFrame: visibleFrame,
                monitor: monitor
            )
        )
        let result = AXFrameApplyResult(
            pid: pid,
            windowId: windowId,
            expectedWindow: axRef,
            targetFrame: visibleFrame,
            currentFrameHint: nil,
            writeResult: AXFrameWriteResult(
                observedFrame: visibleFrame,
                writeOrder: .sizeThenPosition,
                sizeError: .success,
                positionError: .success,
                failureReason: nil
            )
        )
        controller.axManager.onFrameApplySucceeded = { result in
            controller.layoutRefreshController.completePendingRevealTransaction(
                with: result,
                transactionId: transactionId
            )
        }

        controller.axManager.handleAcceptedFrameApplySuccess(result)

        XCTAssertNil(controller.workspaceManager.hiddenState(for: token))
        XCTAssertFalse(controller.axManager.pendingParkWindowIds.contains(windowId))
        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: windowId))
        XCTAssertNil(controller.axManager.verifiedParkFrame(for: windowId))
    }

    func testAcceptedOrdinaryWriteInvalidatesVerifiedPark() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")

        let axRef = AXWindowRef(element: AXUIElementCreateApplication(954_001), windowId: 954_101)
        let token = controller.workspaceManager.addWindow(
            axRef,
            pid: 954_001, windowId: 954_101, to: workspaceId
        )
        controller.workspaceManager.setHiddenState(
            HiddenState(
                proportionalPosition: .zero,
                referenceMonitorId: nil,
                reason: .layoutTransient(.right)
            ),
            for: token
        )
        let parkFrame = CGRect(x: monitor.frame.maxX - 1, y: 16, width: 800, height: 600)
        let parkRequest = try XCTUnwrap(
            controller.axManager.prepareParkFrameApplications([
                .init(pid: token.pid, window: axRef, frame: parkFrame)
            ]).first
        )
        XCTAssertTrue(
            controller.axManager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: parkRequest)
            ]).isEmpty
        )
        XCTAssertFalse(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        XCTAssertEqual(controller.axManager.verifiedParkFrame(for: token.windowId), parkFrame)

        let stragglerFrame = CGRect(x: -857, y: 16, width: 1256, height: 1378)
        let acceptedResult = AXFrameApplyResult(
            pid: token.pid,
            windowId: token.windowId,
            expectedWindow: axRef,
            targetFrame: stragglerFrame,
            currentFrameHint: nil,
            writeResult: AXFrameWriteResult(
                observedFrame: stragglerFrame,
                writeOrder: .sizeThenPosition,
                sizeError: .success,
                positionError: .success,
                failureReason: nil
            )
        )
        controller.axManager.handleAcceptedFrameApplySuccess(acceptedResult)
        XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        XCTAssertNil(controller.axManager.verifiedParkFrame(for: token.windowId))

        controller.workspaceManager.setHiddenState(nil, for: token)
        controller.axManager.clearParkPending(for: token.windowId, pid: token.pid, reason: "test")
        controller.axManager.handleAcceptedFrameApplySuccess(acceptedResult)
        XCTAssertFalse(controller.axManager.pendingParkWindowIds.contains(token.windowId))
    }

    func testFailedParkRetriesOnceAndRemainsPendingForLaterSettlement() throws {
        let controller = Self.controller()
        let manager = controller.axManager
        let pid: pid_t = 955_001
        let windowId = 955_101
        let axRef = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
        let parkFrame = CGRect(x: 2559, y: 16, width: 800, height: 600)
        let target = AXFrameApplicationTarget(
            pid: pid,
            window: axRef,
            frame: parkFrame
        )
        manager.markWindowInactive(windowId)
        manager.suppressFrameWrites([(pid: pid, windowId: windowId)])

        let firstRequest = try XCTUnwrap(manager.prepareParkFrameApplications([target]).first)
        XCTAssertEqual(firstRequest.components, .position)
        XCTAssertTrue(firstRequest.verify)
        XCTAssertFalse(manager.hasPendingFrameWrite(for: windowId))
        let retries = manager.processParkFrameApplyResults([
            WindowAdmissionTestSupport.frameResult(
                request: firstRequest,
                observed: CGRect(x: 2558, y: 16, width: 800, height: 600),
                failure: .verificationMismatch
            )
        ])
        let retryRequest = try XCTUnwrap(retries.first)
        XCTAssertEqual(retryRequest.components, .position)
        XCTAssertTrue(retryRequest.verify)
        XCTAssertEqual(retries.count, 1)
        XCTAssertNotEqual(retryRequest.requestId, firstRequest.requestId)
        XCTAssertEqual(manager.pendingParkFrameRequest(for: windowId), retryRequest)

        XCTAssertTrue(
            manager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.frameResult(
                    request: retryRequest,
                    observed: parkFrame,
                    failure: .readbackFailed
                )
            ]).isEmpty
        )
        XCTAssertNil(manager.pendingParkFrameRequest(for: windowId))
        XCTAssertNil(manager.verifiedParkFrame(for: windowId))
        XCTAssertTrue(manager.pendingParkWindowIds.contains(windowId))

        let laterRequest = try XCTUnwrap(manager.prepareParkFrameApplications([target]).first)
        XCTAssertNotEqual(laterRequest.requestId, retryRequest.requestId)
    }

    func testParkStatesRequireVisibleAXSettlementOnReveal() throws {
        let cases: [(verified: Bool, pid: pid_t, windowId: Int)] = [
            (false, 965_001, 965_101),
            (true, 966_001, 966_101)
        ]
        for row in cases {
            let manager = AXManager()
            defer { manager.cleanup() }
            let token = WindowToken(pid: row.pid, windowId: row.windowId)
            let target = AXFrameApplicationTarget(
                pid: row.pid,
                window: AXWindowRef(
                    element: AXUIElementCreateApplication(row.pid), windowId: row.windowId
                ),
                frame: CGRect(x: 2559, y: 16, width: 800, height: 600)
            )
            let request = try XCTUnwrap(manager.prepareParkFrameApplications([target]).first)
            if row.verified {
                XCTAssertTrue(
                    manager.processParkFrameApplyResults([
                        WindowAdmissionTestSupport.successfulFrameResult(request: request)
                    ]).isEmpty
                )
                XCTAssertEqual(manager.verifiedParkFrame(for: row.windowId), target.frame)
            } else {
                manager.markParkPending(target)
                XCTAssertNil(manager.pendingParkFrameRequest(for: row.windowId))
                XCTAssertTrue(manager.pendingParkWindowIds.contains(row.windowId))
            }

            XCTAssertEqual(
                manager.cancelParkFrameJobs([(pid: row.pid, windowId: row.windowId)], reason: "revealed"),
                [token]
            )
            XCTAssertFalse(manager.pendingParkWindowIds.contains(row.windowId))
            XCTAssertNil(manager.verifiedParkFrame(for: row.windowId))
            XCTAssertTrue(
                manager.processParkFrameApplyResults([
                    WindowAdmissionTestSupport.successfulFrameResult(request: request)
                ]).isEmpty
            )
            XCTAssertNil(manager.verifiedParkFrame(for: row.windowId))
        }
    }

    func testVerifiedParkDeduplicatesOnlyExactIdentityAndTargetWithoutTouchingFrameLedger() throws {
        let controller = Self.controller()
        let manager = controller.axManager
        let pid: pid_t = 957_001
        let windowId = 957_101
        let axRef = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
        let visibleFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        let parkFrame = CGRect(x: 2559, y: 16, width: 800, height: 600)
        let target = AXFrameApplicationTarget(pid: pid, window: axRef, frame: parkFrame)

        manager.markWindowInactive(windowId)
        manager.suppressFrameWrites([(pid: pid, windowId: windowId)])
        manager.confirmFrameWrite(for: windowId, frame: visibleFrame)

        let request = try XCTUnwrap(manager.prepareParkFrameApplications([target]).first)
        XCTAssertTrue(request.verify)
        XCTAssertEqual(request.currentFrameHint, visibleFrame)
        XCTAssertTrue(
            manager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: request)
            ]).isEmpty
        )
        XCTAssertEqual(manager.verifiedParkFrame(for: windowId), parkFrame)
        XCTAssertEqual(manager.lastAppliedFrame(for: windowId), visibleFrame)
        XCTAssertFalse(manager.hasPendingFrameWrite(for: windowId))
        XCTAssertTrue(manager.prepareParkFrameApplications([target]).isEmpty)

        let replacementRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid + 1),
            windowId: windowId
        )
        let identityRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([
                .init(pid: pid, window: replacementRef, frame: parkFrame)
            ]).first
        )
        XCTAssertNotEqual(identityRequest.requestId, request.requestId)

        let changedFrame = parkFrame.offsetBy(dx: -1, dy: 0)
        let targetRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([
                .init(pid: pid, window: replacementRef, frame: changedFrame)
            ]).first
        )
        XCTAssertNotEqual(targetRequest.requestId, identityRequest.requestId)
        XCTAssertEqual(manager.pendingParkFrameRequest(for: windowId), targetRequest)
    }

    func testHidingInactiveWorkspacesParksEveryInactiveWindow() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceIds = try ["1", "2", "3"].map {
            try XCTUnwrap(controller.workspaceManager.workspaceId(for: $0, createIfMissing: true))
        }
        _ = controller.workspaceManager.focusWorkspace(named: "1")

        var frames: [WindowToken: CGRect] = [:]
        var tokens: [WindowToken] = []
        for (index, workspaceId) in workspaceIds.enumerated() {
            for slot in 0 ..< 2 {
                let pid = pid_t(959_001 + index)
                let windowId = 959_101 + index * 10 + slot
                let token = controller.workspaceManager.addWindow(
                    AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                    pid: pid,
                    windowId: windowId,
                    to: workspaceId,
                    mode: .floating
                )
                frames[token] = CGRect(x: 100 + CGFloat(slot * 40), y: 16, width: 800, height: 600)
                tokens.append(token)
            }
        }
        controller.layoutRefreshController.fastFrameProvider = { token, _ in frames[token] }

        controller.layoutRefreshController.hideInactiveWorkspacesSync()

        for token in tokens.prefix(2) {
            XCTAssertNil(controller.workspaceManager.hiddenState(for: token))
            XCTAssertFalse(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        }
        for token in tokens.dropFirst(2) {
            XCTAssertEqual(controller.workspaceManager.hiddenState(for: token)?.reason, .workspaceInactive)
            XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(token.windowId))
        }
    }

    func testSettledInactiveHideOmitsBatchAndSingleFrameReads() throws {
        let (controller, frames) = try Self.verifiedInactiveParks(count: 2)
        let refresh = controller.layoutRefreshController
        let windowIds = Set(frames.keys.map { UInt32($0.windowId) })
        let windowServerBounds = Dictionary(uniqueKeysWithValues: frames.map { token, frame in
            (UInt32(token.windowId), ScreenCoordinateSpace.toWindowServer(rect: frame))
        })
        var batchReads: [Set<UInt32>] = []
        var singleReads: [WindowToken] = []
        refresh.windowBoundsProvider = { windowIds in
            batchReads.append(Set(windowIds))
            return windowServerBounds
        }
        refresh.fastFrameProvider = { token, _ in
            singleReads.append(token)
            return frames[token]
        }
        var plan = EffectPlan()
        plan.effects.visibility = .init()

        XCTAssertTrue(refresh.executeEffectPlan(plan, generation: refresh.layoutState.refreshGeneration))
        XCTAssertEqual(batchReads, [windowIds])
        XCTAssertTrue(singleReads.isEmpty)

        XCTAssertTrue(refresh.executeEffectPlan(plan, generation: refresh.layoutState.refreshGeneration))
        refresh.hideInactiveWorkspacesSync()

        XCTAssertEqual(batchReads, [windowIds])
        XCTAssertTrue(singleReads.isEmpty)
        for (token, frame) in frames {
            XCTAssertEqual(controller.axManager.verifiedParkFrame(for: token.windowId), frame)
            XCTAssertEqual(controller.workspaceManager.hiddenState(for: token)?.reason, .workspaceInactive)
        }
    }

    func testSubToleranceDriftInvalidatesSettledInactiveHideReuse() async throws {
        let (controller, frames) = try Self.verifiedInactiveParks(count: 1)
        let (token, parkFrame) = try XCTUnwrap(frames.first)
        let refresh = controller.layoutRefreshController
        var liveFrame = parkFrame
        var reads: [WindowToken] = []
        refresh.fastFrameProvider = { token, _ in
            reads.append(token)
            return liveFrame
        }

        refresh.hideInactiveWorkspacesSync()
        refresh.hideInactiveWorkspacesSync()
        XCTAssertEqual(reads, [token])

        let drift = parkFrame.offsetBy(dx: -FrameTolerance.frameWrite / 2, dy: 0)
        liveFrame = await Self.deliverFrameChange(drift, token: token, controller: controller)
        XCTAssertEqual(controller.axManager.verifiedParkFrame(for: token.windowId), parkFrame)

        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        refresh.hideInactiveWorkspacesSync()

        XCTAssertEqual(reads, [token, token])
        XCTAssertNil(controller.axManager.verifiedParkFrame(for: token.windowId))
        XCTAssertEqual(Self.settledParkEventCount(windowId: token.windowId, target: parkFrame), 1)
    }

    func testInactiveHideReadsAgainWhenTheSubscriptionRevisionIsLost() throws {
        let (controller, frames) = try Self.verifiedInactiveParks(count: 1)
        let token = try XCTUnwrap(frames.first?.key)
        let refresh = controller.layoutRefreshController
        let handler = controller.axEventHandler
        var reads: [WindowToken] = []
        refresh.fastFrameProvider = { token, _ in
            reads.append(token)
            return frames[token]
        }

        refresh.hideInactiveWorkspacesSync()
        refresh.hideInactiveWorkspacesSync()
        XCTAssertEqual(reads, [token])

        handler.beginWindowSubscriptionIdentityTransition()
        handler.windowSubscriptionProvider = { _ in false }
        handler.refreshWindowSubscriptions()
        XCTAssertNil(handler.currentWindowSubscriptionRevision)
        refresh.hideInactiveWorkspacesSync()

        handler.beginWindowSubscriptionIdentityTransition()
        handler.windowSubscriptionProvider = { _ in true }
        handler.refreshWindowSubscriptions()
        XCTAssertNotNil(handler.currentWindowSubscriptionRevision)
        refresh.hideInactiveWorkspacesSync()
        refresh.hideInactiveWorkspacesSync()
        XCTAssertEqual(reads, [token, token, token])
    }

    func testInactiveHideDoesNotReuseAReopenedPark() throws {
        let (controller, frames) = try Self.verifiedInactiveParks(count: 1)
        let token = try XCTUnwrap(frames.first?.key)
        let refresh = controller.layoutRefreshController
        var reads: [WindowToken] = []
        refresh.fastFrameProvider = { token, _ in
            reads.append(token)
            return frames[token]
        }

        refresh.hideInactiveWorkspacesSync()
        refresh.hideInactiveWorkspacesSync()
        XCTAssertEqual(reads, [token])

        controller.axManager.markParkPending(for: token.windowId, pid: token.pid)
        refresh.hideInactiveWorkspacesSync()
        XCTAssertEqual(reads, [token, token])
    }

    func testWorkspaceInactiveAndScratchpadFloatingHidesRemainPendingWithoutAXConfirmation() throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let cases: [(LayoutRefreshController.HideReason, HiddenReason)] = [
            (.workspaceInactive, .workspaceInactive),
            (.scratchpad, .scratchpad)
        ]

        for (index, testCase) in cases.enumerated() {
            let pid = pid_t(958_001 + index)
            let windowId = 958_101 + index
            let axRef = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
            let token = controller.workspaceManager.addWindow(
                axRef,
                pid: pid,
                windowId: windowId,
                to: workspaceId,
                mode: .floating
            )
            let frame = CGRect(x: 100 + CGFloat(index * 20), y: 16, width: 800, height: 600)
            controller.layoutRefreshController.fastFrameProvider = { queriedToken, _ in
                queriedToken == token ? frame : nil
            }
            let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))

            controller.layoutRefreshController.hideWindow(
                entry,
                monitor: monitor,
                side: .right,
                reason: testCase.0
            )

            XCTAssertEqual(controller.workspaceManager.hiddenState(for: token)?.reason, testCase.1)
            XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(windowId))
            XCTAssertNil(controller.axManager.verifiedParkFrame(for: windowId))
        }
    }

    func testNiriAndDwindleTerminalLayoutTransientHidesCoverTiledAndFloatingWindows() throws {
        let cases: [(usesDwindle: Bool, mode: TrackedWindowMode)] = [
            (false, .tiling),
            (false, .floating),
            (true, .tiling),
            (true, .floating)
        ]

        for (index, testCase) in cases.enumerated() {
            let controller = Self.controller()
            let monitor = Self.monitor()
            controller.workspaceManager.applyMonitorConfigurationChange([monitor])
            let workspaceId = try XCTUnwrap(
                controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
            )
            _ = controller.workspaceManager.focusWorkspace(named: "1")
            if testCase.usesDwindle {
                controller.dwindleLayoutHandler.enableDwindleLayout()
            } else {
                controller.niriLayoutHandler.enableNiriLayout()
            }

            let pid = pid_t(960_001 + index)
            let windowId = 960_101 + index
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid,
                windowId: windowId,
                to: workspaceId,
                mode: testCase.mode
            )
            if testCase.mode == .tiling {
                controller.workspaceManager.withEngineMutationScope {
                    if testCase.usesDwindle {
                        _ = controller.dwindleEngine?.addWindow(
                            token: token,
                            to: workspaceId,
                            activeWindowFrame: nil
                        )
                    } else {
                        _ = controller.niriEngine?.addWindow(
                            token: token,
                            to: workspaceId,
                            afterSelection: nil
                        )
                    }
                }
            }
            let frame = CGRect(x: 100, y: 16, width: 800, height: 600)
            controller.layoutRefreshController.fastFrameProvider = { queriedToken, _ in
                queriedToken == token ? frame : nil
            }

            FrameApplyTrace.shared.beginCapture()
            let executed = controller.layoutRefreshController.executeLayoutPlan(
                Self.hidePlan(
                    workspaceId: workspaceId,
                    monitor: monitor,
                    token: token,
                    isAnimationTick: false
                )
            )
            let trace = FrameApplyTrace.shared.dump()
            FrameApplyTrace.shared.endCapture()

            let label = "\(testCase.usesDwindle ? "Dwindle" : "Niri")/\(testCase.mode)"
            XCTAssertTrue(executed, label)
            XCTAssertEqual(
                controller.workspaceManager.hiddenState(for: token)?.reason,
                .layoutTransient(.right),
                label
            )
            XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(windowId), label)
            XCTAssertTrue(trace.contains("outcome=sls-park-intent/settled"), label)
            XCTAssertTrue(trace.contains("outcome=ax-park-failed/contextUnavailable"), label)
        }
    }

    func testRekeyCancelsOldParkCompletionAndReissuesForNewIdentity() throws {
        let controller = Self.controller()
        let manager = controller.axManager
        let pid: pid_t = 959_001
        let oldWindowId = 959_101
        let newWindowId = 959_102
        let oldRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid),
            windowId: oldWindowId
        )
        let newRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid + 1),
            windowId: newWindowId
        )
        let parkFrame = CGRect(x: 2559, y: 16, width: 800, height: 600)
        let staleRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([
                .init(pid: pid, window: oldRef, frame: parkFrame)
            ]).first
        )

        manager.commitFrameApplicationStateForRebind(
            from: AXManagedWindowIdentity(
                token: WindowToken(pid: pid, windowId: oldWindowId),
                axRef: oldRef
            ),
            to: AXManagedWindowIdentity(
                token: WindowToken(pid: pid, windowId: newWindowId),
                axRef: newRef
            )
        )

        XCTAssertFalse(manager.pendingParkWindowIds.contains(oldWindowId))
        XCTAssertNil(manager.pendingParkFrameRequest(for: oldWindowId))
        XCTAssertNil(manager.verifiedParkFrame(for: oldWindowId))
        XCTAssertTrue(manager.pendingParkWindowIds.contains(newWindowId))
        XCTAssertNil(manager.verifiedParkFrame(for: newWindowId))
        XCTAssertTrue(
            manager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: staleRequest)
            ]).isEmpty
        )
        XCTAssertNil(manager.verifiedParkFrame(for: oldWindowId))
        XCTAssertNil(manager.verifiedParkFrame(for: newWindowId))

        let reissuedRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([
                .init(pid: pid, window: newRef, frame: parkFrame)
            ]).first
        )
        XCTAssertEqual(reissuedRequest.windowId, newWindowId)
        XCTAssertEqual(reissuedRequest.frame, parkFrame)
        XCTAssertTrue(sameAXWindowIdentity(reissuedRequest.expectedWindow, newRef))
    }

    func testHiddenRekeyReissuesRetainedTargetAfterRetryExhaustion() throws {
        let manager = AXManager()
        let pid: pid_t = 962_001
        let oldWindowId = 962_101
        let newWindowId = 962_102
        let oldRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid),
            windowId: oldWindowId
        )
        let newRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid + 1),
            windowId: newWindowId
        )
        let parkFrame = CGRect(x: 2559, y: 16, width: 800, height: 600)
        let firstRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([
                .init(pid: pid, window: oldRef, frame: parkFrame)
            ]).first
        )
        let retryRequest = try XCTUnwrap(
            manager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.frameResult(
                    request: firstRequest,
                    observed: parkFrame.offsetBy(dx: -1, dy: 0),
                    failure: .verificationMismatch
                )
            ]).first
        )
        XCTAssertTrue(
            manager.processParkFrameApplyResults([
                WindowAdmissionTestSupport.frameResult(
                    request: retryRequest,
                    observed: parkFrame,
                    failure: .readbackFailed
                )
            ]).isEmpty
        )
        XCTAssertTrue(manager.pendingParkWindowIds.contains(oldWindowId))
        XCTAssertNil(manager.pendingParkFrameRequest(for: oldWindowId))

        FrameApplyTrace.shared.beginCapture()
        defer {
            FrameApplyTrace.shared.endCapture()
            manager.cleanup()
        }
        let retainedParkTarget = manager.commitFrameApplicationStateForRebind(
            from: AXManagedWindowIdentity(
                token: WindowToken(pid: pid, windowId: oldWindowId),
                axRef: oldRef
            ),
            to: AXManagedWindowIdentity(
                token: WindowToken(pid: pid, windowId: newWindowId),
                axRef: newRef
            )
        )

        XCTAssertFalse(manager.pendingParkWindowIds.contains(oldWindowId))
        XCTAssertTrue(manager.pendingParkWindowIds.contains(newWindowId))
        XCTAssertNil(manager.pendingParkFrameRequest(for: newWindowId))
        XCTAssertNotNil(retainedParkTarget)
        XCTAssertEqual(retainedParkTarget?.frame, parkFrame)
        XCTAssertEqual(retainedParkTarget?.pid, pid)
        let laterRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([
                .init(pid: pid, window: newRef, frame: parkFrame)
            ]).first
        )
        XCTAssertEqual(laterRequest.frame, parkFrame)
        XCTAssertTrue(sameAXWindowIdentity(laterRequest.expectedWindow, newRef))
    }

    func testAnimationOnlyParkRetainsTargetAcrossHiddenRekey() throws {
        let manager = AXManager()
        let pid: pid_t = 963_001
        let oldWindowId = 963_101
        let newWindowId = 963_102
        let oldRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid),
            windowId: oldWindowId
        )
        let newRef = AXWindowRef(
            element: AXUIElementCreateApplication(pid + 1),
            windowId: newWindowId
        )
        let parkFrame = CGRect(x: 2559, y: 16, width: 800, height: 600)
        manager.markParkPending(
            .init(pid: pid, window: oldRef, frame: parkFrame)
        )
        XCTAssertTrue(manager.pendingParkWindowIds.contains(oldWindowId))
        XCTAssertNil(manager.pendingParkFrameRequest(for: oldWindowId))

        FrameApplyTrace.shared.beginCapture()
        defer {
            FrameApplyTrace.shared.endCapture()
            manager.cleanup()
        }
        let retainedParkTarget = manager.commitFrameApplicationStateForRebind(
            from: AXManagedWindowIdentity(
                token: WindowToken(pid: pid, windowId: oldWindowId),
                axRef: oldRef
            ),
            to: AXManagedWindowIdentity(
                token: WindowToken(pid: pid, windowId: newWindowId),
                axRef: newRef
            )
        )

        XCTAssertFalse(manager.pendingParkWindowIds.contains(oldWindowId))
        XCTAssertTrue(manager.pendingParkWindowIds.contains(newWindowId))
        XCTAssertNotNil(retainedParkTarget)
        XCTAssertEqual(retainedParkTarget?.frame, parkFrame)
        XCTAssertEqual(retainedParkTarget?.pid, pid)
        let laterRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([
                .init(pid: pid, window: newRef, frame: parkFrame)
            ]).first
        )
        XCTAssertEqual(laterRequest.frame, parkFrame)
        XCTAssertTrue(sameAXWindowIdentity(laterRequest.expectedWindow, newRef))
    }

    func testFrameChangedSkipsWindowServerQueryWhileScrollAnimating() async throws {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()

        let token = controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(956_001), windowId: 956_101),
            pid: 956_001, windowId: 956_101, to: workspaceId
        )
        _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)

        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        var synchronousQueries = 0
        var deferredQueries = 0
        handler.windowInfoProvider = { _ in
            synchronousQueries += 1
            return nil
        }
        handler.frameObservations.query = { _ in
            deferredQueries += 1
            return nil
        }

        controller.niriLayoutHandler.scrollAnimationByDisplay[monitor.displayId] = workspaceId
        handler.handleCGSEvent(.frameChanged(windowId: windowId))
        XCTAssertNil(handler.frameObservations.byWindowId[windowId])

        controller.niriLayoutHandler.scrollAnimationByDisplay.removeAll()
        handler.handleCGSEvent(.frameChanged(windowId: windowId))
        await handler.settleFrameObservations(windowId: windowId)
        XCTAssertEqual(deferredQueries, 1)
        XCTAssertEqual(synchronousQueries, 0)
        XCTAssertEqual(controller.workspaceManager.invariantViolationCountsDump(), "clean")
    }

    func testBlockedFrameQueryKeepsMainActorAvailableAndCoalescesBurst() async throws {
        let fixture = try Self.parkDriftFixture()
        let handler = fixture.controller.axEventHandler
        let windowId = UInt32(fixture.token.windowId)
        let otherWindowId: UInt32 = 963_101
        let queries = DeferredWindowInfoQueries()
        defer {
            handler.cancelFrameObservations()
            queries.finish()
        }
        var synchronousQueries = 0
        handler.windowInfoProvider = { _ in
            synchronousQueries += 1
            return nil
        }
        handler.frameObservations.query = { await queries.query($0) }
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        for _ in 0 ..< 6 {
            handler.handleCGSEvent(.frameChanged(windowId: windowId))
        }
        try await waitForQueries(queries, count: 1)
        handler.handleCGSEvent(.frameChanged(windowId: otherWindowId))
        try await waitForQueries(queries, count: 2)

        XCTAssertEqual(queries.requestedWindowIds, [windowId, otherWindowId])
        XCTAssertEqual(handler.frameObservations.byWindowId.count, 2)
        XCTAssertEqual(handler.frameObservations.byWindowId[windowId]?.needsRequery, true)
        XCTAssertEqual(synchronousQueries, 0)
        XCTAssertEqual(fixture.controller.axManager.verifiedParkFrame(for: fixture.token.windowId), fixture.parkFrame)

        let first = try XCTUnwrap(handler.frameObservations.byWindowId[windowId]?.task)
        queries.answer(windowId, with: Self.windowServerInfo(fixture, frame: fixture.visibleFrame))
        await first.value
        try await waitForQueries(queries, count: 3)

        XCTAssertNil(fixture.controller.axManager.verifiedParkFrame(for: fixture.token.windowId))
        XCTAssertTrue(Self.frameTrace(fixture).contains("outcome=sls-park-intent/settled"))
        XCTAssertEqual(handler.frameObservations.byWindowId[windowId]?.needsRequery, false)
        queries.answer(windowId, with: Self.windowServerInfo(fixture, frame: fixture.parkFrame))
        queries.answer(otherWindowId, with: nil)
        await handler.settleFrameObservations(windowId: windowId)
        await handler.settleFrameObservations(windowId: otherWindowId)
        XCTAssertTrue(handler.frameObservations.byWindowId.isEmpty)
        XCTAssertEqual(queries.requestedWindowIds.count, 3)
        XCTAssertEqual(synchronousQueries, 0)
    }

    func testWindowLifecycleEventsDiscardInFlightFrameObservation() async throws {
        for event in [CGSWindowEvent.closed(windowId: 963_102), .destroyed(windowId: 963_102, spaceId: 1)] {
            let fixture = try Self.parkDriftFixture()
            let handler = fixture.controller.axEventHandler
            let windowId = UInt32(fixture.token.windowId)
            let queries = DeferredWindowInfoQueries()
            defer {
                handler.cancelFrameObservations()
                queries.finish()
            }
            handler.windowInfoProvider = { _ in nil }
            handler.frameObservations.query = { await queries.query($0) }
            handler.handleCGSEvent(.frameChanged(windowId: windowId))
            try await waitForQueries(queries, count: 1)
            let task = try XCTUnwrap(handler.frameObservations.byWindowId[windowId]?.task)

            handler.handleCGSEvent(event)
            if case .closed = event {
                XCTAssertNil(handler.frameObservations.byWindowId[windowId], "\(event)")
                XCTAssertTrue(task.isCancelled, "\(event)")
            }
            await handler.lifecycleQueries.task?.value
            XCTAssertNil(handler.frameObservations.byWindowId[windowId], "\(event)")
            XCTAssertTrue(task.isCancelled, "\(event)")
            FrameApplyTrace.shared.beginCapture()
            defer { FrameApplyTrace.shared.endCapture() }
            queries.answer(windowId, with: Self.windowServerInfo(fixture, frame: fixture.visibleFrame))
            await task.value

            XCTAssertEqual(Self.frameTrace(fixture), "none", "\(event)")
            XCTAssertNil(handler.frameObservations.byWindowId[windowId], "\(event)")
            XCTAssertEqual(queries.requestedWindowIds.count, 1, "\(event)")
        }
    }

    func testSpaceDepartureOfLiveWindowKeepsInFlightFrameObservation() async throws {
        let fixture = try Self.parkDriftFixture()
        let handler = fixture.controller.axEventHandler
        let windowId = UInt32(fixture.token.windowId)
        let liveInfo = Self.windowServerInfo(fixture, frame: fixture.visibleFrame)
        let queries = DeferredWindowInfoQueries()
        defer {
            handler.cancelFrameObservations()
            queries.finish()
        }
        handler.windowInfoProvider = { _ in liveInfo }
        handler.frameObservations.query = { await queries.query($0) }
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        handler.handleCGSEvent(.frameChanged(windowId: windowId))
        try await waitForQueries(queries, count: 1)
        let task = try XCTUnwrap(handler.frameObservations.byWindowId[windowId]?.task)
        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 1))
        await handler.lifecycleQueries.task?.value

        XCTAssertFalse(task.isCancelled)
        XCTAssertNotNil(handler.frameObservations.byWindowId[windowId])
        queries.answer(windowId, with: liveInfo)
        await handler.settleFrameObservations(windowId: windowId)

        XCTAssertNil(fixture.controller.axManager.verifiedParkFrame(for: fixture.token.windowId))
        XCTAssertTrue(Self.frameTrace(fixture).contains("outcome=sls-park-intent/settled"))
        XCTAssertEqual(queries.requestedWindowIds.count, 1)
    }

    func testFrameObservationRejectsReusedOrMismatchedWindowIdentity() async throws {
        let fixture = try Self.parkDriftFixture()
        let handler = fixture.controller.axEventHandler
        let windowId = UInt32(fixture.token.windowId)
        let frame = ScreenCoordinateSpace.toWindowServer(rect: fixture.visibleFrame)
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        for info in [
            WindowServerInfo(id: windowId, pid: fixture.token.pid + 1, level: 0, frame: frame),
            WindowServerInfo(id: windowId + 1, pid: fixture.token.pid, level: 0, frame: frame)
        ] {
            handler.frameObservations.query = { _ in info }
            handler.handleCGSEvent(.frameChanged(windowId: windowId))
            await handler.settleFrameObservations(windowId: windowId)
        }

        XCTAssertEqual(Self.frameTrace(fixture), "none")
        XCTAssertEqual(fixture.controller.axManager.verifiedParkFrame(for: fixture.token.windowId), fixture.parkFrame)
    }

    func testRevealDuringFrameQueryRequeriesInsteadOfRepairingStalePark() async throws {
        let fixture = try Self.layoutParkFixture(pid: 969_005, windowId: 969_105, isAnimationTick: false)
        let handler = fixture.controller.axEventHandler
        let windowId = UInt32(fixture.token.windowId)
        let queries = DeferredWindowInfoQueries()
        defer {
            handler.cancelFrameObservations()
            queries.finish()
        }
        handler.frameObservations.query = { await queries.query($0) }
        let grownFrame = ScreenCoordinateSpace.toWindowServer(
            rect: CGRect(origin: fixture.parkedFrame.origin, size: CGSize(width: 1000, height: 600))
        )
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        handler.handleCGSEvent(.frameChanged(windowId: windowId))
        try await waitForQueries(queries, count: 1)
        let first = try XCTUnwrap(handler.frameObservations.byWindowId[windowId]?.task)
        fixture.controller.workspaceManager.setHiddenState(nil, for: fixture.token)
        queries.answer(
            windowId,
            with: WindowServerInfo(id: windowId, pid: fixture.token.pid, level: 0, frame: grownFrame)
        )
        await first.value
        try await waitForQueries(queries, count: 2)
        queries.answer(
            windowId,
            with: WindowServerInfo(id: windowId, pid: fixture.token.pid, level: 0, frame: grownFrame)
        )
        await handler.settleFrameObservations(windowId: windowId)

        XCTAssertFalse(Self.frameTrace(fixture).contains("outcome=sls-park-intent"))
        XCTAssertEqual(queries.requestedWindowIds.count, 2)
    }

    func testHideDuringFrameQueryRepairsFromFreshObservationOnly() async throws {
        let fixture = try Self.layoutParkFixture(pid: 969_006, windowId: 969_106, isAnimationTick: false)
        let manager = fixture.controller.workspaceManager
        let hiddenState = try XCTUnwrap(manager.hiddenState(for: fixture.token))
        let handler = fixture.controller.axEventHandler
        let windowId = UInt32(fixture.token.windowId)
        let queries = DeferredWindowInfoQueries()
        defer {
            handler.cancelFrameObservations()
            queries.finish()
        }
        handler.frameObservations.query = { await queries.query($0) }
        let staleFrame = CGRect(origin: fixture.parkedFrame.origin, size: CGSize(width: 1100, height: 600))
        let freshFrame = CGRect(origin: fixture.parkedFrame.origin, size: CGSize(width: 1000, height: 600))
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        manager.setHiddenState(nil, for: fixture.token)
        handler.handleCGSEvent(.frameChanged(windowId: windowId))
        try await waitForQueries(queries, count: 1)
        let first = try XCTUnwrap(handler.frameObservations.byWindowId[windowId]?.task)
        manager.setHiddenState(hiddenState, for: fixture.token)
        queries.answer(windowId, with: WindowServerInfo(
            id: windowId, pid: fixture.token.pid, level: 0,
            frame: ScreenCoordinateSpace.toWindowServer(rect: staleFrame)
        ))
        await first.value
        try await waitForQueries(queries, count: 2)
        queries.answer(windowId, with: WindowServerInfo(
            id: windowId, pid: fixture.token.pid, level: 0,
            frame: ScreenCoordinateSpace.toWindowServer(rect: freshFrame)
        ))
        await handler.settleFrameObservations(windowId: windowId)

        let staleTarget = try Self.leftParkFrame(
            for: staleFrame, monitor: fixture.monitor, reason: .layoutTransient, controller: fixture.controller
        )
        let freshTarget = try Self.leftParkFrame(
            for: freshFrame, monitor: fixture.monitor, reason: .layoutTransient, controller: fixture.controller
        )
        XCTAssertEqual(Self.settledParkEventCount(windowId: fixture.token.windowId, target: staleTarget), 0)
        XCTAssertEqual(Self.settledParkEventCount(windowId: fixture.token.windowId, target: freshTarget), 1)
        XCTAssertEqual(queries.requestedWindowIds.count, 2)
    }

    func testNativeTitleBarDragFrameEventResolvesSynchronouslyAndSupersedesDeferredQuery() async throws {
        let fixture = try Self.parkDriftFixture()
        let controller = fixture.controller
        let handler = controller.axEventHandler
        let windowId = UInt32(fixture.token.windowId)
        let queries = DeferredWindowInfoQueries()
        defer {
            handler.cancelFrameObservations()
            queries.finish()
        }
        var synchronousQueries = 0
        var mainConnectionQueries = 0
        handler.frameObservations.nativeDragQuery = { _ in
            synchronousQueries += 1
            return nil
        }
        handler.windowInfoProvider = { _ in
            mainConnectionQueries += 1
            return nil
        }
        handler.frameObservations.query = { await queries.query($0) }
        defer { controller.mouseEventHandler.state.nativeTitleBarDragFallbackToken = nil }

        handler.handleCGSEvent(.frameChanged(windowId: windowId))
        try await waitForQueries(queries, count: 1)
        let deferred = try XCTUnwrap(handler.frameObservations.byWindowId[windowId]?.task)
        controller.mouseEventHandler.state.nativeTitleBarDragFallbackToken = fixture.token
        handler.handleCGSEvent(.frameChanged(windowId: windowId))

        XCTAssertEqual(synchronousQueries, 1)
        XCTAssertEqual(mainConnectionQueries, 0)
        XCTAssertNil(handler.frameObservations.byWindowId[windowId])
        XCTAssertTrue(deferred.isCancelled)
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        queries.answer(windowId, with: Self.windowServerInfo(fixture, frame: fixture.visibleFrame))
        await deferred.value

        XCTAssertEqual(Self.frameTrace(fixture), "none")
        XCTAssertEqual(queries.requestedWindowIds.count, 1)
        XCTAssertEqual(controller.axManager.verifiedParkFrame(for: fixture.token.windowId), fixture.parkFrame)
    }

    private func waitForQueries(_ queries: DeferredWindowInfoQueries, count: Int) async throws {
        guard queries.requestedWindowIds.count < count else { return }
        let requested = expectation(description: "deferred window-info query \(count)")
        queries.onRequest = { requestCount in
            if requestCount == count {
                requested.fulfill()
            }
        }
        defer { queries.onRequest = nil }
        guard await XCTWaiter.fulfillment(of: [requested], timeout: failureBound) == .completed,
              queries.requestedWindowIds.count >= count
        else {
            XCTFail("Expected \(count) deferred window-info queries; received \(queries.requestedWindowIds.count)")
            throw DeferredWindowInfoQueryWaitError.missingRequest(count)
        }
    }

    private static func frameTrace(_ fixture: ParkDriftFixture) -> String {
        frameTrace(pids: Set(fixture.controller.workspaceManager.allEntries().map(\.pid)).union([fixture.token.pid]))
    }

    private static func frameTrace(_ fixture: LayoutParkFixture) -> String {
        frameTrace(pids: [fixture.token.pid])
    }

    private static func frameTrace(pids: Set<pid_t>) -> String {
        let lines = FrameApplyTrace.shared.dump().split(separator: "\n").filter { line in
            pids.contains { line.contains("pid=\($0) ") }
        }
        return lines.isEmpty ? "none" : lines.joined(separator: "\n")
    }

    private static func windowServerInfo(_ fixture: ParkDriftFixture, frame: CGRect) -> WindowServerInfo {
        WindowServerInfo(
            id: UInt32(fixture.token.windowId),
            pid: fixture.token.pid,
            level: 0,
            frame: ScreenCoordinateSpace.toWindowServer(rect: frame)
        )
    }

    func testRemovingWindowsClearsPendingAndVerifiedParkState() throws {
        let controller = Self.controller()
        let axManager = controller.axManager
        let pid: pid_t = 953_001
        let verifiedWindowId = 42
        let pendingWindowId = 43
        let verifiedTarget = AXFrameApplicationTarget(
            pid: pid,
            window: AXWindowRef(
                element: AXUIElementCreateApplication(pid),
                windowId: verifiedWindowId
            ),
            frame: CGRect(x: 2559, y: 16, width: 800, height: 600)
        )
        let pendingTarget = AXFrameApplicationTarget(
            pid: pid,
            window: AXWindowRef(
                element: AXUIElementCreateApplication(pid),
                windowId: pendingWindowId
            ),
            frame: CGRect(x: 2559, y: 32, width: 800, height: 600)
        )
        let verifiedRequest = try XCTUnwrap(
            axManager.prepareParkFrameApplications([verifiedTarget]).first
        )
        _ = axManager.processParkFrameApplyResults([
            WindowAdmissionTestSupport.successfulFrameResult(request: verifiedRequest)
        ])
        XCTAssertEqual(
            axManager.verifiedParkFrame(for: verifiedWindowId),
            verifiedTarget.frame
        )
        XCTAssertNotNil(axManager.prepareParkFrameApplications([pendingTarget]).first)

        axManager.removeWindowLedgerState(pid: pid, windowId: verifiedWindowId)
        axManager.removeWindowLedgerState(pid: pid, windowId: pendingWindowId)

        XCTAssertFalse(axManager.pendingParkWindowIds.contains(verifiedWindowId))
        XCTAssertFalse(axManager.pendingParkWindowIds.contains(pendingWindowId))
        XCTAssertNil(axManager.pendingParkFrameRequest(for: verifiedWindowId))
        XCTAssertNil(axManager.pendingParkFrameRequest(for: pendingWindowId))
        XCTAssertNil(axManager.verifiedParkFrame(for: verifiedWindowId))
        XCTAssertNil(axManager.verifiedParkFrame(for: pendingWindowId))
    }

    func testCleanupClearsAllParkStateBeforeShutdown() throws {
        let manager = AXManager()
        let pid: pid_t = 961_001
        let verifiedTarget = AXFrameApplicationTarget(
            pid: pid,
            window: AXWindowRef(
                element: AXUIElementCreateApplication(pid),
                windowId: 961_101
            ),
            frame: CGRect(x: 2559, y: 16, width: 800, height: 600)
        )
        let pendingTarget = AXFrameApplicationTarget(
            pid: pid,
            window: AXWindowRef(
                element: AXUIElementCreateApplication(pid),
                windowId: 961_102
            ),
            frame: CGRect(x: 2559, y: 32, width: 800, height: 600)
        )
        let verifiedRequest = try XCTUnwrap(
            manager.prepareParkFrameApplications([verifiedTarget]).first
        )
        _ = manager.processParkFrameApplyResults([
            WindowAdmissionTestSupport.successfulFrameResult(request: verifiedRequest)
        ])
        XCTAssertNotNil(manager.prepareParkFrameApplications([pendingTarget]).first)

        manager.cleanup()

        XCTAssertTrue(manager.pendingParkWindowIds.isEmpty)
        XCTAssertNil(manager.pendingParkFrameRequest(for: verifiedTarget.windowId))
        XCTAssertNil(manager.pendingParkFrameRequest(for: pendingTarget.windowId))
        XCTAssertNil(manager.verifiedParkFrame(for: verifiedTarget.windowId))
        XCTAssertNil(manager.verifiedParkFrame(for: pendingTarget.windowId))
    }

    func testFrameChangedRepairsVerifiedInactiveParkWithoutChangingWorldOrRestoreGeometry() async throws {
        let fixture = try Self.parkDriftFixture()
        let controller = fixture.controller
        let worldSeq = controller.workspaceManager.worldSeq
        let focusedToken = controller.workspaceManager.nativeManagedFocusToken
        var fastFrameReads = 0
        controller.layoutRefreshController.fastFrameProvider = { _, _ in
            fastFrameReads += 1
            return nil
        }
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        await Self.sendFrameEvent(fixture, observedFrame: fixture.visibleFrame)

        let trace = Self.frameTrace(fixture)
        XCTAssertNil(controller.axManager.verifiedParkFrame(for: fixture.token.windowId))
        XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(fixture.token.windowId))
        XCTAssertTrue(trace.contains("outcome=sls-park-intent/settled"), trace)
        XCTAssertTrue(trace.contains("outcome=ax-park-failed/contextUnavailable"), trace)
        XCTAssertTrue(trace.contains("target=\(TraceFormat.rect(fixture.parkFrame))"), trace)
        XCTAssertEqual(fastFrameReads, 0)
        XCTAssertEqual(controller.workspaceManager.worldSeq, worldSeq)
        XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, focusedToken)
        XCTAssertEqual(controller.workspaceManager.workspace(for: fixture.token), fixture.workspaceId)
        XCTAssertEqual(controller.workspaceManager.hiddenState(for: fixture.token), fixture.hiddenState)
        XCTAssertNil(controller.axManager.lastAppliedFrame(for: fixture.token.windowId))
        XCTAssertFalse(controller.axManager.hasPendingFrameWrite(for: fixture.token.windowId))
        XCTAssertNil(controller.layoutRefreshController.layoutState.pendingRefresh)
    }

    func testInactiveNativeSpaceDriftWaitsForMovableOrAlreadyHiddenSettlement() async throws {
        for alreadyHidden in [false, true] {
            let fixture = try Self.parkDriftFixture()
            let controller = fixture.controller
            Self.setNativeDesktopCurrent(false, fixture: fixture)
            FrameApplyTrace.shared.beginCapture()
            defer { FrameApplyTrace.shared.endCapture() }

            await Self.sendFrameEvent(fixture, observedFrame: fixture.visibleFrame)

            XCTAssertNil(controller.axManager.verifiedParkFrame(for: fixture.token.windowId))
            XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(fixture.token.windowId))
            XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: fixture.token.windowId))
            XCTAssertEqual(Self.frameTrace(fixture), "none")
            XCTAssertEqual(controller.axManager.lastAppliedFrame(for: fixture.token.windowId), fixture.visibleFrame)
            Self.setNativeDesktopCurrent(true, fixture: fixture)
            var fastFrameReads = 0
            controller.layoutRefreshController.fastFrameProvider = { _, _ in
                fastFrameReads += 1
                return nil
            }
            let entry = try XCTUnwrap(controller.workspaceManager.entry(for: fixture.token))

            XCTAssertTrue(controller.layoutRefreshController.hideWindow(
                entry,
                monitor: fixture.monitor,
                side: .right,
                reason: .workspaceInactive,
                observedFrame: alreadyHidden ? fixture.parkFrame : fixture.visibleFrame
            ))

            let trace = Self.frameTrace(fixture)
            XCTAssertTrue(trace.contains("outcome=ax-park-failed/contextUnavailable"), trace)
            XCTAssertFalse(trace.contains("park-ledger-noop/verified/terminal"), trace)
            XCTAssertEqual(fastFrameReads, 0)
            XCTAssertEqual(controller.workspaceManager.hiddenState(for: fixture.token), fixture.hiddenState)
            XCTAssertNil(controller.axManager.lastAppliedFrame(for: fixture.token.windowId))
        }
    }

    func testParkFrameEventsInvalidateOnlyAtOrBeyondFrameWriteTolerance() async throws {
        let tolerance = FrameTolerance.frameWrite
        for offset in [
            CGPoint.zero,
            CGPoint(x: -tolerance / 2, y: 0),
            CGPoint(x: 0, y: tolerance / 2),
            CGPoint(x: -tolerance, y: 0),
            CGPoint(x: 0, y: tolerance)
        ] {
            let fixture = try Self.parkDriftFixture()
            FrameApplyTrace.shared.beginCapture()
            defer { FrameApplyTrace.shared.endCapture() }
            await Self.sendFrameEvent(
                fixture,
                observedFrame: fixture.parkFrame.offsetBy(dx: offset.x, dy: offset.y)
            )
            if abs(offset.x) >= tolerance || abs(offset.y) >= tolerance {
                XCTAssertNil(fixture.controller.axManager.verifiedParkFrame(for: fixture.token.windowId))
                XCTAssertTrue(fixture.controller.axManager.pendingParkWindowIds.contains(fixture.token.windowId))
                XCTAssertTrue(Self.frameTrace(fixture).contains("outcome=ax-park-failed/contextUnavailable"))
            } else {
                XCTAssertEqual(
                    fixture.controller.axManager.verifiedParkFrame(for: fixture.token.windowId),
                    fixture.parkFrame
                )
                XCTAssertFalse(fixture.controller.axManager.pendingParkWindowIds.contains(fixture.token.windowId))
                XCTAssertEqual(Self.frameTrace(fixture), "none")
            }
        }
    }

    func testRepeatedFrameEventsAndSettledMovesPreservePendingParkRequest() async throws {
        let fixture = try Self.parkDriftFixture()
        let manager = fixture.controller.axManager
        manager.markParkPending(for: fixture.token.windowId, pid: fixture.token.pid)
        let pending = try XCTUnwrap(manager.prepareParkFrameApplications([fixture.target]).first)
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        await Self.sendFrameEvent(fixture, observedFrame: fixture.visibleFrame)
        await Self.sendFrameEvent(fixture, observedFrame: fixture.visibleFrame)

        XCTAssertEqual(Self.frameTrace(fixture), "none")
        XCTAssertEqual(manager.pendingParkFrameRequest(for: fixture.token.windowId), pending)
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: fixture.token))
        let plan = LayoutRefreshController.WindowPositionPlan(entry: entry, frame: fixture.parkFrame)
        fixture.controller.layoutRefreshController.applyParkPositionPlans(
            [plan], movablePlans: [plan], animationTick: false
        )

        XCTAssertEqual(manager.pendingParkFrameRequest(for: fixture.token.windowId), pending)
        XCTAssertFalse(Self.frameTrace(fixture).contains("outcome=ax-park-failed"))
        XCTAssertTrue(manager.processParkFrameApplyResults([
            WindowAdmissionTestSupport.successfulFrameResult(request: pending)
        ]).isEmpty)
        XCTAssertEqual(manager.verifiedParkFrame(for: fixture.token.windowId), fixture.parkFrame)
    }

    func testSettledMovableParkInvalidatesVerificationWithoutFrameEvent() throws {
        let fixture = try Self.parkDriftFixture()
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: fixture.token))
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        XCTAssertTrue(fixture.controller.layoutRefreshController.hideWindow(
            entry,
            monitor: fixture.monitor,
            side: .right,
            reason: .workspaceInactive,
            observedFrame: fixture.visibleFrame
        ))

        XCTAssertNil(fixture.controller.axManager.verifiedParkFrame(for: fixture.token.windowId))
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=ax-park-failed/contextUnavailable"))
        XCTAssertNil(fixture.controller.axManager.lastAppliedFrame(for: fixture.token.windowId))
    }

    func testParkFrameCorrectionHonorsWorkspaceLayoutAndAppVisibilityExclusions() async throws {
        for exclusion in [
            "active-workspace",
            "native-fullscreen",
            "layout-transient",
            "scratchpad",
            "app-hidden",
            "ax-hidden"
        ] {
            let fixture = try Self.parkDriftFixture()
            let controller = fixture.controller
            switch exclusion {
            case "active-workspace":
                _ = controller.workspaceManager.focusWorkspace(named: "2")
            case "native-fullscreen":
                controller.workspaceManager.setLayoutReason(.nativeFullscreen, for: fixture.token)
            case "layout-transient",
                 "scratchpad":
                controller.workspaceManager.setHiddenState(
                    HiddenState(
                        proportionalPosition: fixture.hiddenState.proportionalPosition,
                        referenceMonitorId: fixture.monitor.id,
                        reason: exclusion == "scratchpad" ? .scratchpad : .layoutTransient(.right)
                    ),
                    for: fixture.token
                )
            case "app-hidden":
                controller.workspaceManager.setAppHidden(true, pid: fixture.token.pid, source: .service)
            default:
                controller.axManager.setMacOSAppHidden(
                    true,
                    pid: fixture.token.pid,
                    entries: [(pid: fixture.token.pid, windowId: fixture.token.windowId)]
                )
            }
            defer {
                controller.axManager.setMacOSAppHidden(
                    false,
                    pid: fixture.token.pid,
                    entries: [(pid: fixture.token.pid, windowId: fixture.token.windowId)]
                )
            }
            try Self.verifyPark(fixture)
            FrameApplyTrace.shared.beginCapture()
            defer { FrameApplyTrace.shared.endCapture() }

            await Self.sendFrameEvent(fixture, observedFrame: fixture.visibleFrame)

            XCTAssertEqual(Self.frameTrace(fixture), "none", exclusion)
            if exclusion == "app-hidden" || exclusion == "ax-hidden" {
                XCTAssertNil(controller.axManager.verifiedParkFrame(for: fixture.token.windowId), exclusion)
                XCTAssertTrue(controller.axManager.pendingParkWindowIds.contains(fixture.token.windowId), exclusion)
            } else {
                XCTAssertEqual(
                    controller.axManager.verifiedParkFrame(for: fixture.token.windowId),
                    fixture.parkFrame,
                    exclusion
                )
            }
        }
    }

    private static func verifiedInactiveParks(count: Int) throws -> (WMController, [WindowToken: CGRect]) {
        let controller = controller()
        let monitor = monitor()
        let manager = controller.workspaceManager
        let axManager = controller.axManager
        let handler = controller.axEventHandler
        let refresh = controller.layoutRefreshController
        refresh.parkFrameRegistrationsAvailableForTesting = true
        handler.windowSubscriptionProvider = { _ in true }
        manager.applyMonitorConfigurationChange([monitor])
        let activeName = "1", inactiveName = "2"
        _ = try XCTUnwrap(manager.workspaceId(for: activeName, createIfMissing: true))
        let inactiveId = try XCTUnwrap(manager.workspaceId(for: inactiveName, createIfMissing: true))
        _ = manager.focusWorkspace(named: activeName)
        let visibleFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        let side = refresh.preferredHideSide(for: monitor)
        let origin = try XCTUnwrap(refresh.liveFrameHideOrigin(
            for: visibleFrame, monitor: monitor, side: side, reason: .workspaceInactive
        ))
        let parkedFrame = CGRect(origin: origin, size: visibleFrame.size)
        let pid: pid_t = 963_010
        var frames: [WindowToken: CGRect] = [:]
        for index in 0 ..< count {
            let windowId = 963_110 + index
            let axRef = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
            let token = manager.addWindow(axRef, pid: pid, windowId: windowId, to: inactiveId)
            manager.setHiddenState(HiddenState(
                proportionalPosition: .zero, referenceMonitorId: monitor.id, reason: .workspaceInactive
            ), for: token)
            axManager.markWindowInactive(windowId)
            axManager.suppressFrameWrites([(pid: pid, windowId: windowId)])
            let target = AXFrameApplicationTarget(pid: pid, window: axRef, frame: parkedFrame)
            let request = try XCTUnwrap(axManager.prepareParkFrameApplications([target]).first)
            let result = WindowAdmissionTestSupport.successfulFrameResult(request: request)
            XCTAssertTrue(axManager.processParkFrameApplyResults([result]).isEmpty)
            frames[token] = parkedFrame
        }
        handler.refreshWindowSubscriptions()
        XCTAssertNotNil(handler.currentWindowSubscriptionRevision)
        return (controller, frames)
    }

    private struct ParkDriftFixture {
        let controller: WMController
        let monitor: Monitor
        let token: WindowToken
        let workspaceId: WorkspaceDescriptor.ID
        let hiddenState: HiddenState
        let visibleFrame: CGRect
        let target: AXFrameApplicationTarget

        var parkFrame: CGRect {
            target.frame
        }
    }

    private static func parkDriftFixture() throws -> ParkDriftFixture {
        let controller = controller()
        let monitor = monitor()
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([monitor])
        let activeId = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        let inactiveId = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        _ = manager.focusWorkspace(named: "1")
        let active = manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(963_001), windowId: 963_101),
            pid: 963_001, windowId: 963_101, to: activeId
        )
        XCTAssertTrue(manager.setManagedFocus(active, in: activeId))
        let axRef = AXWindowRef(element: AXUIElementCreateApplication(963_002), windowId: 963_102)
        let token = manager.addWindow(axRef, pid: 963_002, windowId: 963_102, to: inactiveId)
        let hidden = HiddenState(
            proportionalPosition: CGPoint(x: 0.25, y: 0.5),
            referenceMonitorId: monitor.id,
            reason: .workspaceInactive
        )
        manager.setHiddenState(hidden, for: token)
        let visibleFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        controller.axManager.markWindowInactive(token.windowId)
        controller.axManager.suppressFrameWrites([(pid: token.pid, windowId: token.windowId)])
        controller.axManager.confirmFrameWrite(for: token.windowId, frame: visibleFrame)
        let fixture = ParkDriftFixture(
            controller: controller,
            monitor: monitor,
            token: token,
            workspaceId: inactiveId,
            hiddenState: hidden,
            visibleFrame: visibleFrame,
            target: AXFrameApplicationTarget(
                pid: token.pid,
                window: axRef,
                frame: CGRect(x: monitor.visibleFrame.maxX - 1, y: 16, width: 800, height: 600)
            )
        )
        try verifyPark(fixture)
        return fixture
    }

    private static func verifyPark(_ fixture: ParkDriftFixture) throws {
        let manager = fixture.controller.axManager
        guard manager.verifiedParkFrame(for: fixture.token.windowId) == nil else { return }
        let request = try XCTUnwrap(manager.prepareParkFrameApplications([fixture.target]).first)
        XCTAssertTrue(manager.processParkFrameApplyResults([
            WindowAdmissionTestSupport.successfulFrameResult(request: request)
        ]).isEmpty)
    }

    private static func sendFrameEvent(_ fixture: ParkDriftFixture, observedFrame: CGRect) async {
        let pid = fixture.token.pid
        let frame = ScreenCoordinateSpace.toWindowServer(rect: observedFrame)
        let handler = fixture.controller.axEventHandler
        let windowId = UInt32(fixture.token.windowId)
        handler.frameObservations.query = { windowId in
            WindowServerInfo(id: windowId, pid: pid, level: 0, frame: frame)
        }
        handler.handleCGSEvent(.frameChanged(windowId: windowId))
        await handler.settleFrameObservations(windowId: windowId)
    }

    private static func setNativeDesktopCurrent(_ current: Bool, fixture: ParkDriftFixture) {
        fixture.controller.workspaceManager.commitSpaceTopology(
            SpaceTopology(
                displays: [.init(
                    displayIdentifier: String(fixture.monitor.displayId),
                    spaceIds: [1, 2],
                    currentSpaceId: current ? 1 : 2
                )],
                activeSpaceId: current ? 1 : 2,
                fullscreenSpaceIds: [2],
                windowSpace: [fixture.token.windowId: 1]
            )
        )
    }

    private struct LayoutParkFixture {
        let controller: WMController
        let monitor: Monitor
        let workspaceId: WorkspaceDescriptor.ID
        let token: WindowToken
        let parkedFrame: CGRect
    }

    private static func layoutParkFixture(
        pid: pid_t,
        windowId: Int,
        isAnimationTick: Bool
    ) throws -> LayoutParkFixture {
        let controller = Self.controller()
        let monitor = Self.monitor()
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let token = controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid, windowId: windowId, to: workspaceId
        )
        _ = controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
        controller.layoutRefreshController.resetState()
        let onscreenFrame = CGRect(x: 100, y: 16, width: 800, height: 600)
        controller.layoutRefreshController.fastFrameProvider = { _, _ in onscreenFrame }

        var diff = WorkspaceLayoutDiff()
        diff.visibilityChanges.append(.hide(token, side: .left))
        XCTAssertTrue(controller.layoutRefreshController.executeLayoutPlan(
            plan(workspaceId: workspaceId, monitor: monitor, diff: diff, isAnimationTick: isAnimationTick)
        ))
        XCTAssertEqual(controller.workspaceManager.hiddenState(for: token)?.offscreenSide, .left)

        let parkedFrame = try leftParkFrame(
            for: onscreenFrame,
            monitor: monitor,
            reason: .layoutTransient,
            controller: controller
        )
        XCTAssertEqual(controller.axManager.parkTargetFrame(for: windowId), parkedFrame)
        return LayoutParkFixture(
            controller: controller,
            monitor: monitor,
            workspaceId: workspaceId,
            token: token,
            parkedFrame: parkedFrame
        )
    }

    private static func leftParkFrame(
        for frame: CGRect,
        monitor: Monitor,
        reason: LayoutRefreshController.HideReason,
        controller: WMController
    ) throws -> CGRect {
        CGRect(
            origin: try XCTUnwrap(controller.layoutRefreshController.liveFrameHideOrigin(
                for: frame,
                monitor: monitor,
                side: .left,
                reason: reason
            )),
            size: frame.size
        )
    }

    private static func deliverFrameChange(
        _ frame: CGRect,
        token: WindowToken,
        controller: WMController
    ) async -> CGRect {
        let windowServerFrame = ScreenCoordinateSpace.toWindowServer(rect: frame)
        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        handler.frameObservations.query = { windowId in
            guard windowId == UInt32(token.windowId) else { return nil }
            return WindowServerInfo(id: windowId, pid: token.pid, level: 0, frame: windowServerFrame)
        }
        handler.handleFrameChanged(windowId: windowId)
        await handler.settleFrameObservations(windowId: windowId)
        return ScreenCoordinateSpace.toAppKit(rect: windowServerFrame)
    }

    private static func settledParkEventCount(windowId: Int, target: CGRect) -> Int {
        FrameApplyTrace.shared.dump().split(separator: "\n").filter {
            $0.contains("win=\(windowId) ")
                && $0.contains("outcome=sls-park-intent/settled")
                && $0.contains("target=\(TraceFormat.rect(target))")
        }.count
    }

    private static func hidePlan(
        workspaceId: WorkspaceDescriptor.ID,
        monitor: Monitor,
        token: WindowToken,
        isAnimationTick: Bool = true
    ) -> WorkspaceLayoutPlan {
        var diff = WorkspaceLayoutDiff()
        diff.visibilityChanges.append(.hide(token, side: .right))
        return plan(workspaceId: workspaceId, monitor: monitor, diff: diff, isAnimationTick: isAnimationTick)
    }

    private static func plan(
        workspaceId: WorkspaceDescriptor.ID,
        monitor: Monitor,
        diff: WorkspaceLayoutDiff,
        isAnimationTick: Bool = true
    ) -> WorkspaceLayoutPlan {
        WorkspaceLayoutPlan(
            workspaceId: workspaceId,
            monitor: LayoutMonitorSnapshot(
                monitorId: monitor.id,
                displayId: monitor.displayId,
                frame: monitor.frame,
                visibleFrame: monitor.visibleFrame,
                workingFrame: monitor.visibleFrame,
                fullscreenLayoutFrame: monitor.visibleFrame,
                scale: 1,
                orientation: monitor.autoOrientation
            ),
            sessionPatch: WorkspaceSessionPatch(workspaceId: workspaceId, viewportState: nil),
            diff: diff,
            isAnimationTick: isAnimationTick
        )
    }

    private static func monitor() -> Monitor {
        Monitor(
            id: .init(displayId: 77),
            displayId: 77,
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            hasNotch: false,
            name: "DurablePark"
        )
    }

    private static func controller() -> WMController {
        let root = TestTemporaryDirectory.make(prefix: "OmniWMDurableParkTests")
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
                focusSpecificWindow: { _, _, _ in },
                raiseWindow: { _ in }
            )
        )
        let handler = controller.axEventHandler
        handler.lifecycleQueries.query = { [weak handler] in handler?.windowInfoProvider($0) }
        handler.frameObservations.nativeDragQuery = { [weak handler] in handler?.windowInfoProvider($0) }
        return controller
    }
}

private enum DeferredWindowInfoQueryWaitError: Error {
    case missingRequest(Int)
}

@MainActor
private final class DeferredWindowInfoQueries {
    private(set) var requestedWindowIds: [UInt32] = []
    private var pending: [UInt32: CheckedContinuation<WindowServerInfo?, Never>] = [:]
    var onRequest: ((Int) -> Void)?
    private var isFinished = false

    func query(_ windowId: UInt32) async -> WindowServerInfo? {
        guard !isFinished else { return nil }
        return await withCheckedContinuation { continuation in
            pending[windowId] = continuation
            requestedWindowIds.append(windowId)
            onRequest?(requestedWindowIds.count)
        }
    }

    func answer(_ windowId: UInt32, with info: WindowServerInfo?) {
        pending.removeValue(forKey: windowId)?.resume(returning: info)
    }

    func finish() {
        isFinished = true
        onRequest = nil
        let pending = pending
        self.pending.removeAll()
        for continuation in pending.values { continuation.resume(returning: nil) }
    }
}

extension AXEventHandler {
    func settleFrameObservations(windowId: UInt32) async {
        while let task = frameObservations.byWindowId[windowId]?.task {
            await task.value
        }
    }
}
