// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

@MainActor
final class WorkspaceSwitchParkOrderingTests: XCTestCase {
    private let displayId: CGDirectDisplayID = 818
    private let outgoingPid: pid_t = 818_001
    private let outgoingWindowId = 818_101
    private let incomingPid: pid_t = 818_002
    private let incomingWindowId = 818_102

    func testNiriColumnParkWaitsForTheIncomingColumnInTheSameWorkspace() async throws {
        try await checkColumnPark(incomingWasParked: true)
    }

    func testImmediateNiriColumnParkWaitsForAnIncomingWindowFromTheRevealMargin() async throws {
        try await checkColumnPark(incomingWasParked: false)
    }

    private func checkColumnPark(incomingWasParked: Bool) async throws {
        let created = try await AppAXContextRegistry.getOrCreate(.current, pid: incomingPid)
        let context = try XCTUnwrap(created)
        defer { context.destroy() }
        let controller = WindowAdmissionTestSupport.controller(prefix: "NiriColumnParkOrdering")
        let manager = controller.workspaceManager
        let frame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let monitor = Monitor(
            id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "NiriColumnParkOrdering"
        )
        manager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        XCTAssertTrue(manager.setActiveWorkspace(workspace, on: monitor.id))
        XCTAssertTrue(controller.isNiriStrip(workspace))
        let outgoing = WindowToken(pid: outgoingPid, windowId: outgoingWindowId)
        let incoming = WindowToken(pid: incomingPid, windowId: incomingWindowId)
        _ = WindowAdmissionTestSupport.track(outgoing, in: workspace, controller: controller)
        _ = WindowAdmissionTestSupport.track(incoming, in: workspace, controller: controller)
        let column = frame.insetBy(dx: 32, dy: 16)
        controller.layoutRefreshController.fastFrameProvider = { _, _ in column }
        var visibility: [LayoutVisibilityChange] = [.hide(outgoing, side: .right)]
        if incomingWasParked {
            manager.setHiddenState(HiddenState(
                proportionalPosition: .zero, referenceMonitorId: monitor.id, reason: .layoutTransient(.left)
            ), for: incoming)
            visibility.append(.show(incoming))
        }
        let snapshot = LayoutMonitorSnapshot(
            monitorId: monitor.id, displayId: displayId, frame: frame, visibleFrame: frame,
            workingFrame: column, fullscreenLayoutFrame: frame, scale: 1, orientation: .horizontal
        )
        let diff = WorkspaceLayoutDiff(
            frameChanges: [.init(token: incoming, frame: column, forceApply: false)],
            visibilityChanges: visibility,
            parksFullWidthNeighbors: !incomingWasParked
        )
        var plan = WorkspaceLayoutPlan(
            workspaceId: workspace, monitor: snapshot, sessionPatch: .init(workspaceId: workspace, viewportState: nil),
            diff: diff
        )
        func apply(_ plan: WorkspaceLayoutPlan) {
            var application = LayoutVisibilityApplication(
                plan: plan, monitor: monitor, controller: controller,
                refreshController: controller.layoutRefreshController
            )
            application.execute()
        }
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        apply(plan)

        XCTAssertNil(manager.hiddenState(for: incoming))
        XCTAssertEqual(controller.axManager.pendingFrameWrite(for: incomingWindowId), column)
        XCTAssertNotNil(controller.axManager.pendingParkFrameRequest(for: outgoingWindowId))
        XCTAssertTrue(controller.axManager.hasDeferredPark(for: outgoingWindowId))

        let adjusted = column.insetBy(dx: 8, dy: 0)
        plan.diff.visibilityChanges = [.hide(outgoing, side: .right)]
        plan.diff.frameChanges = [.init(token: incoming, frame: adjusted, forceApply: false)]
        apply(plan)
        XCTAssertEqual(controller.axManager.pendingFrameWrite(for: incomingWindowId), adjusted)
        XCTAssertFalse(FrameApplyTrace.shared.dump().contains("outcome=sls-park-submission"))
        controller.axManager.releaseDeferredParkFrames(force: true)
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=sls-park-submission"))
    }

    func testOutgoingParkWaitsForIncomingFrameWrite() throws {
        let staged = try stageWorkspaceSwitch()
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }

        staged.controller.axManager.handleFrameApplyResults([
            WindowAdmissionTestSupport.successfulFrameResult(request: staged.incomingWrite)
        ])

        XCTAssertNil(staged.controller.axManager.pendingParkFrameRequest(for: staged.outgoing.windowId))
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=sls-park-submission"))
    }

    func testDirectWorkspaceSwitchParksAfterSkyLightRevealWithoutAXConfirmation() throws {
        let staged = try stageWorkspaceSwitch(hideInactiveWorkspace: false)
        let controller = staged.controller
        let incoming = WindowToken(pid: incomingPid, windowId: incomingWindowId)
        controller.axManager.applyPositionsViaSkyLight(
            [SkyLightPositionTarget(token: incoming, frame: staged.incomingFrame)],
            allowInactive: true
        )

        var plan = EffectPlan()
        plan.effects.visibility = .init()
        let refresh = LayoutRefreshController.ScheduledRefresh(
            kind: .relayout, reason: .workspaceTransition
        )
        let waits = controller.layoutRefreshController.waitsForActiveFrameWritesBeforeParking(
            refresh: refresh, plan: plan
        )
        XCTAssertFalse(waits)
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        XCTAssertTrue(
            controller.layoutRefreshController.executeEffectPlan(
                plan,
                generation: controller.layoutRefreshController.layoutState.refreshGeneration,
                waitsForActiveFrameWritesBeforeParking: waits
            )
        )

        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: staged.outgoing.windowId))
        XCTAssertTrue(FrameApplyTrace.shared.dump().contains("outcome=sls-park-submission"))
    }

    func testWorkspaceTransitionWaitsForExplicitScopesAndSlideInPlans() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMWorkspaceSwitchWaitDecisionTests")
        let monitor = Monitor(
            id: .init(displayId: displayId), displayId: displayId,
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            hasNotch: false, name: "WaitDecision"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        let refreshController = controller.layoutRefreshController
        let direct = LayoutRefreshController.ScheduledRefresh(
            kind: .relayout, reason: .workspaceTransition
        )
        XCTAssertFalse(
            refreshController.waitsForActiveFrameWritesBeforeParking(
                refresh: direct, plan: .init()
            )
        )

        var explicit = direct
        explicit.additionalAffectedWorkspaceIds = [workspaceId]
        XCTAssertTrue(
            refreshController.waitsForActiveFrameWritesBeforeParking(
                refresh: explicit, plan: .init()
            )
        )

        let slideInPlan = WorkspaceLayoutPlan(
            workspaceId: workspaceId,
            monitor: refreshController.buildMonitorSnapshot(for: monitor),
            sessionPatch: .init(workspaceId: workspaceId),
            diff: .init(),
            isSlideInFlight: true
        )
        XCTAssertTrue(
            refreshController.waitsForActiveFrameWritesBeforeParking(
                refresh: direct, plan: .init(workspacePlans: [slideInPlan])
            )
        )
    }

    func testDirectWorkspaceSwitchWaitsForAXOnlyFloatingRestore() throws {
        let staged = try stageWorkspaceSwitch(hideInactiveWorkspace: false)
        let controller = staged.controller
        let manager = controller.workspaceManager
        XCTAssertTrue(manager.setWindowMode(.floating, for: staged.incoming))
        manager.updateFloatingGeometry(
            frame: staged.incomingFrame,
            for: staged.incoming,
            referenceMonitor: manager.monitor(for: staged.incomingWorkspace)
        )
        manager.setHiddenState(
            HiddenState(
                proportionalPosition: .zero,
                referenceMonitorId: manager.monitor(for: staged.incomingWorkspace)?.id,
                reason: .workspaceInactive
            ),
            for: staged.incoming
        )

        var plan = EffectPlan()
        plan.effects.visibility = .init()
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        XCTAssertTrue(
            controller.layoutRefreshController.executeEffectPlan(
                plan,
                generation: controller.layoutRefreshController.layoutState.refreshGeneration,
                waitsForActiveFrameWritesBeforeParking: false
            )
        )

        XCTAssertTrue(controller.axManager.isAwaitingFrameWrite(staged.incoming.windowId))
        XCTAssertTrue(controller.axManager.hasDeferredPark(for: staged.outgoing.windowId))
    }

    func testExternalHandoffCancelsUnsubmittedParkBeforeIncomingWriteCompletes() async throws {
        let staged = try stageWorkspaceSwitch()
        let controller = staged.controller
        let manager = controller.axManager
        let token = staged.outgoing
        let id = UInt32(token.windowId)
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        let ref = try XCTUnwrap(entry.axRef)
        XCTAssertTrue(manager.hasDeferredPark(for: token.windowId))
        let info = WindowServerInfo(id: id, pid: token.pid, level: 0, frame: staged.incomingFrame)
        controller.axEventHandler.windowSubscriptionProvider = { _ in true }
        controller.layoutRefreshController.layoutState.isRefreshSuspendedForLockScreen = true
        let runtime = ExternalClaims(controller: controller, platform: ClaimPlatform(
            screens: { [] }, inventory: { _ in [id: info] }, settledInventory: { _ in [id: info] },
            resolve: { _, _ in ref }
        ))
        let producer = ProducerClaims(
            producerID: UUID(), process: try XCTUnwrap(.init(livePID: getpid())), generation: 1,
            windows: [ClaimedWindow(id: id, ownerPID: token.pid)]
        )
        let snapshot = ClaimSnapshot(session: UUID(), revision: producer.generation, producers: [producer])
        runtime.snapshot = snapshot
        await runtime.apply(snapshot)
        XCTAssertEqual(runtime.windows.bindings[token]?.state, .settled)
        XCTAssertNil(runtime.windows.bindings[token]?.target)
        XCTAssertNil(controller.workspaceManager.entry(for: token))
        XCTAssertFalse(manager.hasDeferredPark(for: token.windowId))
        XCTAssertNil(manager.pendingParkFrameRequest(for: token.windowId))
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        manager
            .handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: staged.incomingWrite)])
        XCTAssertFalse(FrameApplyTrace.shared.dump().contains("outcome=sls-park-submission"))
        XCTAssertEqual(manager.lastAppliedFrame(for: staged.incomingWrite.windowId), staged.incomingFrame)
        runtime.retire(token)
        await runtime.stop()
    }

    func testRevealingAWindowCancelsItsDeferredSkyLightMove() throws {
        let staged = try stageWorkspaceSwitch()
        let manager = staged.controller.axManager
        manager.unsuppressFrameWrites([(staged.outgoing.pid, staged.outgoing.windowId)])
        FrameApplyTrace.shared.beginCapture()
        defer { FrameApplyTrace.shared.endCapture() }
        manager
            .handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: staged.incomingWrite)])
        XCTAssertNil(manager.pendingParkFrameRequest(for: staged.outgoing.windowId))
        XCTAssertFalse(FrameApplyTrace.shared.dump().contains("outcome=sls-park-submission"))
    }

    func testOutgoingParkKeepsWaitingWhileIncomingWriteRetries() throws {
        let staged = try stageWorkspaceSwitch()

        staged.controller.axManager.handleFrameApplyResults([
            WindowAdmissionTestSupport.verificationMismatchFrameResult(
                request: staged.incomingWrite,
                observed: staged.incomingParkedFrame
            )
        ])

        XCTAssertNotNil(staged.controller.axManager.pendingParkFrameRequest(for: staged.outgoing.windowId))
    }

    func testTitleChangePreservesPendingIncomingFrameWrite() throws {
        let staged = try stageWorkspaceSwitch()
        let controller = staged.controller
        let write = staged.incomingWrite
        let incoming = WindowToken(pid: write.pid, windowId: write.windowId)
        let newTitle = staged.incomingTitle + " renamed"
        XCTAssertEqual(
            controller.workspaceManager.managedReplacementMetadata(for: incoming)?.title,
            staged.incomingTitle
        )
        controller.axEventHandler.windowTitleProvider = { _ in newTitle }

        controller.axEventHandler.handleWindowTitleChanged(windowId: UInt32(write.windowId), pid: write.pid)

        XCTAssertEqual(controller.workspaceManager.managedReplacementMetadata(for: incoming)?.title, newTitle)
        XCTAssertEqual(controller.axManager.pendingFrameWrite(for: write.windowId), staged.incomingFrame)
        XCTAssertNotNil(controller.axManager.pendingParkFrameRequest(for: staged.outgoing.windowId))

        controller.axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: write)])

        XCTAssertEqual(controller.axManager.lastAppliedFrame(for: write.windowId), staged.incomingFrame)
        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: staged.outgoing.windowId))
    }

    private struct StagedSwitch {
        let controller: WMController
        let outgoing: WindowToken
        let incoming: WindowToken
        let incomingWorkspace: WorkspaceDescriptor.ID
        let incomingWrite: AXFrameApplicationRequest
        let incomingFrame: CGRect
        let incomingTitle: String
        let incomingParkedFrame: CGRect
    }

    private func stageWorkspaceSwitch(hideInactiveWorkspace: Bool = true) throws -> StagedSwitch {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMWorkspaceSwitchParkOrderingTests")
        let monitor = Monitor(
            id: .init(displayId: displayId),
            displayId: displayId,
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            hasNotch: false,
            name: "ParkOrdering"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let outgoingWorkspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let incomingWorkspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "2", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")

        let outgoingRef = AXWindowRef(element: AXUIElementCreateApplication(outgoingPid), windowId: outgoingWindowId)
        let outgoing = controller.workspaceManager.addWindow(
            outgoingRef, pid: outgoingPid, windowId: outgoingWindowId, to: outgoingWorkspace
        )
        let incomingTitle = "Original title"
        let incomingRef = AXWindowRef(element: AXUIElementCreateApplication(incomingPid), windowId: incomingWindowId)
        let incoming = controller.workspaceManager.addWindow(
            incomingRef, pid: incomingPid, windowId: incomingWindowId, to: incomingWorkspace,
            managedReplacementMetadata: .init(workspaceId: incomingWorkspace, mode: .tiling, title: incomingTitle)
        )
        let onscreenFrame = CGRect(x: 100, y: 16, width: 1200, height: 900)
        controller.layoutRefreshController.fastFrameProvider = { _, _ in onscreenFrame }

        XCTAssertTrue(controller.workspaceManager.setActiveWorkspace(incomingWorkspace, on: monitor.id))
        let incomingWrite = try XCTUnwrap(controller.axManager.stageFrameWrite(
            for: AXFrameApplicationTarget(pid: incomingPid, window: incomingRef, frame: onscreenFrame)
        ))
        let parkedOrigin = try XCTUnwrap(controller.layoutRefreshController.liveFrameHideOrigin(
            for: onscreenFrame,
            monitor: monitor,
            side: controller.layoutRefreshController.preferredHideSide(for: monitor),
            reason: .workspaceInactive
        ))

        if hideInactiveWorkspace {
            controller.layoutRefreshController.hideInactiveWorkspacesSync()
        }

        if hideInactiveWorkspace {
            XCTAssertEqual(controller.workspaceManager.hiddenState(for: outgoing)?.workspaceInactive, true)
            XCTAssertNotNil(controller.axManager.pendingParkFrameRequest(for: outgoing.windowId))
        }
        return StagedSwitch(
            controller: controller,
            outgoing: outgoing,
            incoming: incoming,
            incomingWorkspace: incomingWorkspace,
            incomingWrite: incomingWrite,
            incomingFrame: onscreenFrame,
            incomingTitle: incomingTitle,
            incomingParkedFrame: CGRect(origin: parkedOrigin, size: onscreenFrame.size)
        )
    }
}
