// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class AXPostConfirmationReversionTests: XCTestCase {
    func testRepeatedVerifiedWritesSettleAtTheRevertedFrameWithoutReplayingSuccess() throws {
        let scene = Scene()
        let requiredCount = AXAppliedFrameHistory.requiredReversionCount
        for sequence in 1 ... requiredCount {
            try scene.confirmWrite(to: scene.target)
            XCTAssertTrue(scene.observe(scene.target))
            XCTAssertFalse(scene.observe(nil))
            let settled = sequence == requiredCount
            XCTAssertEqual(scene.observe(scene.reverted), settled)
            XCTAssertEqual(scene.observe(scene.reverted), settled)
            XCTAssertEqual(scene.successfulWrites, sequence)
        }

        XCTAssertEqual(scene.ledger.lastAppliedFrame(for: scene.window.windowId), scene.reverted)
        XCTAssertNil(scene.request(to: scene.target))
        XCTAssertFalse(scene.observe(nil))
        XCTAssertTrue(scene.observe(scene.reverted))
        XCTAssertNil(scene.request(to: scene.target))

        let changedTarget = scene.target.offsetBy(dx: scene.target.width, dy: 0)
        XCTAssertEqual(scene.request(to: changedTarget)?.frame, changedTarget)
    }

    func testFillFrameChangesConvergeAcrossVerticalRounding() async throws {
        try await assertFrameChangesConvergeAcrossVerticalRounding(target: Scene.defaultTarget)
    }

    func testLandscapeFillFrameChangesConvergeAcrossVerticalRounding() async throws {
        let standard = Scene.defaultTarget
        let target = CGRect(
            origin: standard.origin,
            size: CGSize(width: standard.height, height: standard.width)
        )
        try await assertFrameChangesConvergeAcrossVerticalRounding(target: target)
    }

    func testFrameChangesConvergeInEveryOtherLoneWindowSize() async throws {
        let area = Scene.defaultTarget
        for fit in [
            SingleWindowFit(mode: .widthPercent),
            SingleWindowFit(mode: .custom, width: area.width / 2, height: area.height)
        ] {
            try await assertFrameChangesConvergeAcrossVerticalRounding(target: fit.frame(in: area), in: area, fit: fit)
        }
    }

    private func assertFrameChangesConvergeAcrossVerticalRounding(
        target: CGRect, in area: CGRect? = nil, fit: SingleWindowFit = .fullScreen
    ) async throws {
        let controller = WindowAdmissionTestSupport.controller(ownedWindowRegistry: OwnedWindowRegistry())
        controller.settings.dwindle.singleWindowFit = fit
        let scene = Scene(ledger: controller.axManager.frameLedger, target: target)
        let refresh = controller.layoutRefreshController
        let handler = controller.axEventHandler
        defer {
            handler.cleanup()
            refresh.resetState()
        }
        refresh.layoutState.isRefreshSuspendedForLockScreen = true
        let displayId = UInt32(scene.pid)
        let monitor = Monitor(
            id: .init(displayId: displayId), displayId: displayId,
            frame: area ?? target, visibleFrame: area ?? target, hasNotch: false,
            name: "Dwindle", isMain: true
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let name = "91"
        let workspace = try XCTUnwrap(
            WindowAdmissionTestSupport.workspace(named: name, layoutType: .dwindle, controller: controller)
        )
        _ = controller.workspaceManager.focusWorkspace(named: name)
        XCTAssertEqual(controller.workspaceManager.activeLayoutKind(for: workspace), .dwindle)
        controller.dwindleLayoutHandler.enableDwindleLayout()
        let layout = controller.dwindleLayoutHandler
        let engine = try XCTUnwrap(controller.dwindleEngine)
        let token = controller.workspaceManager.addWindow(
            scene.window, pid: scene.pid, windowId: scene.window.windowId, to: workspace
        )
        let windowId = UInt32(token.windowId)
        let snapshot = try XCTUnwrap(layout.makeWorkspaceSnapshot(
            workspaceId: workspace, monitor: monitor, resolveConstraints: false, isActiveWorkspace: true
        ))
        XCTAssertEqual(snapshot.settings.singleWindowFit, fit)
        let context = layout.layoutDiffContext(
            snapshot: snapshot, engine: engine, reassertHidden: false, animationTime: nil
        )
        let roundedBy = FrameTolerance.frameWrite
        let roundedTarget = scene.target.offsetBy(dx: 0, dy: roundedBy)
        let requiredCount = AXAppliedFrameHistory.requiredReversionCount
        for cycle in 1 ... requiredCount {
            let target = cycle == 1 ? scene.target : roundedTarget
            let observed = scene.reverted.offsetBy(dx: 0, dy: target.minY - scene.target.minY)
            let diff = layout.layoutDiff(windows: snapshot.windows, frames: [token: target], context: context)
            let preparation = refresh.diffExecutor.prepareFrameOnlyUpdates(diff.frameChanges, controller: controller)
            let update = try XCTUnwrap(preparation.frameUpdates.first)
            XCTAssertTrue(update.allowsPostConfirmationReversion)
            let request = try XCTUnwrap(scene.ledger.prepareFrameApplication(
                update, isRetry: false, terminalObserver: nil
            ).request)
            scene.confirm(request, observedFrame: request.frame, didAttemptWrite: true)
            handler.frameObservations.query = { _ in
                WindowServerInfo(
                    id: windowId,
                    pid: token.pid,
                    level: CGWindowLevelForKey(.normalWindow),
                    frame: observed
                )
            }
            handler.frameObservations.observedFrame = { _ in observed }
            refresh.layoutState.pendingRefresh = nil
            handler.handleCGSEvent(.frameChanged(windowId: windowId))
            let observation = try XCTUnwrap(handler.frameObservations.byWindowId[windowId]?.task)
            await observation.value
            if cycle == requiredCount {
                XCTAssertNil(refresh.layoutState.pendingRefresh)
                XCTAssertEqual(scene.ledger.lastAppliedFrame(for: token.windowId), observed)
            } else {
                XCTAssertEqual(refresh.layoutState.pendingRefresh?.reason, .axWindowChanged)
            }
        }

        XCTAssertNil(scene.request(to: roundedTarget))
        XCTAssertEqual(scene.request(to: scene.target)?.frame, scene.target)
    }

    func testReversionUsesTheVerifiedEdgeWhenTheSetterRoundedItsPosition() throws {
        let scene = Scene()
        let rounding = FrameTolerance.frameWrite / 2
        let readback = scene.target.offsetBy(dx: 0, dy: rounding)
        let reverted = scene.reverted.offsetBy(dx: 0, dy: rounding + rounding)
        let requiredCount = AXAppliedFrameHistory.requiredReversionCount
        for cycle in 1 ... requiredCount {
            let request = try XCTUnwrap(scene.request(to: scene.target))
            scene.confirm(request, observedFrame: readback, didAttemptWrite: true)
            XCTAssertEqual(scene.observe(reverted), cycle == requiredCount)
        }

        XCTAssertNil(scene.request(to: scene.target))
    }

    func testOnePointStepsCannotDriftAwayFromTheFirstTarget() throws {
        let scene = Scene()
        let rounding = FrameTolerance.frameWrite
        for step in 0 ..< AXAppliedFrameHistory.requiredReversionCount {
            let offset = CGFloat(step) * rounding
            try scene.confirmWrite(to: scene.target.offsetBy(dx: 0, dy: offset))
            XCTAssertFalse(scene.observe(scene.reverted.offsetBy(dx: 0, dy: offset)))
        }
    }

    func testSupersedingTheTargetDiscardsEarlierReversionsEvenBeforeTheWrite() throws {
        let scene = Scene()
        try scene.seedReversionsBeforeSettlement()
        let changedTarget = scene.target.offsetBy(dx: scene.target.width, dy: 0)
        XCTAssertEqual(scene.request(to: changedTarget)?.frame, changedTarget)

        try scene.confirmWrite(to: scene.target)
        XCTAssertFalse(scene.observe(scene.reverted))
        XCTAssertNotNil(scene.request(to: scene.target))
    }

    func testDifferentObservedFrameStartsANewCount() throws {
        let scene = Scene()
        try scene.seedReversionsBeforeSettlement()
        let differentReversion = CGRect(
            origin: scene.reverted.origin,
            size: CGSize(width: scene.reverted.width, height: scene.reverted.height / 2)
        )
        try scene.confirmWrite(to: scene.target)
        XCTAssertFalse(scene.observe(differentReversion))
        XCTAssertNotNil(scene.request(to: scene.target))
    }

    func testSettledExceptionEndsAtAnIneligibleWriteOfTheSameTarget() throws {
        let scene = Scene()
        try scene.seedSettledReversions()
        XCTAssertNil(scene.request(to: scene.target))

        XCTAssertEqual(scene.request(to: scene.target, isEligible: false)?.frame, scene.target)
    }

    func testExactTargetChangeEndsTheSettledExceptionEvenWithinFrameTolerance() throws {
        let scene = Scene()
        try scene.seedSettledReversions()
        let changed = scene.target.offsetBy(dx: FrameTolerance.frameWrite / 2, dy: 0)

        try scene.confirmWrite(to: changed)
        XCTAssertFalse(scene.observe(scene.reverted))
        XCTAssertNotNil(scene.request(to: scene.target))
    }

    func testOnlyVerifiedFullWritesInAnEligibleLayoutCanSettle() throws {
        for input in [
            Input(didAttemptWrite: false, verifiesFrame: true, isEligible: true),
            Input(didAttemptWrite: true, verifiesFrame: false, isEligible: true),
            Input(didAttemptWrite: true, verifiesFrame: true, isEligible: false)
        ] {
            let scene = Scene()
            for _ in 0 ..< AXAppliedFrameHistory.requiredReversionCount {
                try scene.confirmWrite(to: scene.target, input: input)
                XCTAssertFalse(scene.observe(scene.reverted))
            }
            XCTAssertNotNil(scene.request(to: scene.target, isEligible: input.isEligible))
        }
    }

    private struct Input {
        let didAttemptWrite: Bool
        let verifiesFrame: Bool
        let isEligible: Bool
    }

    @MainActor
    private final class Scene {
        static let defaultTarget = CGRect(x: -1_600, y: -1_200, width: 1_580, height: 2_000)

        let ledger: AXFrameApplicationLedger
        let pid = ProcessInfo.processInfo.processIdentifier
        let target: CGRect
        let window: AXWindowRef
        private(set) var successfulWrites = 0

        var reverted: CGRect {
            CGRect(
                origin: target.origin,
                size: CGSize(width: target.width + FrameTolerance.frameWrite, height: target.height / 2)
            )
        }

        init(ledger: AXFrameApplicationLedger = AXFrameApplicationLedger(), target: CGRect = Scene.defaultTarget) {
            self.ledger = ledger
            self.target = target
            let token = WindowToken(pid: pid, windowId: Int(pid))
            window = WindowAdmissionTestSupport.axRef(for: token)
        }

        func request(to frame: CGRect, isEligible: Bool = true) -> AXFrameApplicationRequest? {
            ledger.prepareFrameApplication(
                .init(pid: pid, window: window, frame: frame, allowsPostConfirmationReversion: isEligible),
                isRetry: false,
                terminalObserver: nil
            ).request
        }

        func confirmWrite(
            to frame: CGRect,
            input: Input = .init(didAttemptWrite: true, verifiesFrame: true, isEligible: true)
        ) throws {
            let request = try XCTUnwrap(request(to: frame, isEligible: input.isEligible))
            confirm(
                request,
                observedFrame: input.verifiesFrame ? request.frame : nil,
                didAttemptWrite: input.didAttemptWrite
            )
        }

        func confirm(_ request: AXFrameApplicationRequest, observedFrame: CGRect?, didAttemptWrite: Bool) {
            let confirmed = AXFrameApplyResult(
                requestId: request.requestId,
                pid: request.pid,
                windowId: request.windowId,
                expectedWindow: request.expectedWindow,
                targetFrame: request.frame,
                currentFrameHint: request.currentFrameHint,
                writeResult: AXFrameWriteResult(
                    observedFrame: observedFrame,
                    writeOrder: .sizeThenPosition,
                    sizeError: .success,
                    positionError: .success,
                    failureReason: nil,
                    components: request.components
                ),
                didAttemptWrite: didAttemptWrite
            )
            _ = ledger.handleFrameApplyResults([confirmed], onAcceptedSuccess: { _ in successfulWrites += 1 })
        }

        func observe(_ frame: CGRect?) -> Bool {
            ledger.shouldSuppressFrameChangeRelayout(for: window.windowId, observedFrame: frame)
        }

        func seedReversionsBeforeSettlement() throws {
            for _ in 1 ..< AXAppliedFrameHistory.requiredReversionCount {
                try confirmWrite(to: target)
                XCTAssertFalse(observe(reverted))
            }
        }

        func seedSettledReversions() throws {
            try seedReversionsBeforeSettlement()
            try confirmWrite(to: target)
            XCTAssertTrue(observe(reverted))
        }
    }
}
