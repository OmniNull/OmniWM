// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class AXFrameVerifiedStateTests: XCTestCase {
    func testAssumedPositionPreservesVerifiedSizeBeforeAcceptedCallback() throws {
        let ledger = AXFrameApplicationLedger()
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_501)
        let priorFrame = CGRect(x: 10, y: 20, width: 300, height: 200)
        let target = CGRect(x: 40, y: 50, width: 500, height: 400)
        let composed = CGRect(x: 40, y: 50, width: 300, height: 200)
        ledger.confirmFrameWrite(for: window.windowId, frame: priorFrame)
        var events: [String] = []
        let request = try XCTUnwrap(ledger.prepareFrameApplication(
            .init(pid: getpid(), window: window, frame: target, components: .position),
            isRetry: false,
            verify: false,
            terminalObserver: { _ in events.append("terminal") }
        ).request)

        let outcome = ledger.handleFrameApplyResults([success(for: request)]) { result in
            XCTAssertEqual(result.targetFrame, target)
            XCTAssertEqual(ledger.lastAppliedFrame(for: window.windowId), composed)
            XCTAssertEqual(ledger.trustedVerifiedSize(for: window.windowId), priorFrame.size)
            XCTAssertFalse(ledger.hasPendingFrameWrite(for: window.windowId))
            events.append("accepted")
        }

        XCTAssertEqual(events, ["accepted"])
        XCTAssertEqual(outcome.deliveries.count, 1)
        XCTAssertTrue(outcome.retries.isEmpty)
        XCTAssertTrue(outcome.terminalFailures.isEmpty)
        for delivery in outcome.deliveries { delivery.deliver() }
        XCTAssertEqual(events, ["accepted", "terminal"])
    }

    func testAssumedSizePreservesOriginAndRequiresSizeVerification() throws {
        let ledger = AXFrameApplicationLedger()
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_502)
        let priorFrame = CGRect(x: 10, y: 20, width: 300, height: 200)
        let target = CGRect(x: 40, y: 50, width: 500, height: 400)
        ledger.confirmFrameWrite(for: window.windowId, frame: priorFrame)
        let request = try assumedRequest(ledger, window: window, frame: target, components: .size)

        _ = ledger.handleFrameApplyResults([success(for: request)])

        XCTAssertEqual(ledger.lastAppliedFrame(for: window.windowId), CGRect(x: 10, y: 20, width: 500, height: 400))
        XCTAssertNil(ledger.trustedVerifiedSize(for: window.windowId))
        let verification = ledger.prepareFrameApplication(
            .init(pid: getpid(), window: window, frame: target, components: .size),
            isRetry: false,
            terminalObserver: nil
        )
        XCTAssertTrue(try XCTUnwrap(verification.request).verify)
    }

    func testObservedPartialWriteAdoptsTheFullReadbackAsVerified() throws {
        let ledger = AXFrameApplicationLedger()
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_503)
        let priorFrame = CGRect(x: 10, y: 20, width: 300, height: 200)
        let target = CGRect(x: 40, y: 50, width: 500, height: 400)
        let observed = CGRect(x: 40, y: 50, width: 320, height: 240)
        ledger.confirmFrameWrite(for: window.windowId, frame: priorFrame)
        let request = try assumedRequest(ledger, window: window, frame: target, components: .position)
        var accepted: [AXFrameApplyResult] = []

        let outcome = ledger.handleFrameApplyResults([success(for: request, observedFrame: observed)]) {
            accepted.append($0)
        }

        XCTAssertEqual(accepted.map(\.confirmedFrame), [observed])
        XCTAssertEqual(ledger.lastAppliedFrame(for: window.windowId), observed)
        XCTAssertEqual(ledger.trustedVerifiedSize(for: window.windowId), observed.size)
        XCTAssertTrue(outcome.retries.isEmpty)
        XCTAssertTrue(outcome.terminalFailures.isEmpty)
    }

    func testParkedSizeIsDiscardedOnPendingResizeOrExternalSizeChange() throws {
        let ledger = AXFrameApplicationLedger()
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_505)
        let id = window.windowId
        let frame = CGRect(x: 10, y: 20, width: 300, height: 200)
        let resized = frame.insetBy(dx: 10, dy: 10)
        ledger.confirmFrameWrite(for: id, frame: frame)
        _ = try assumedRequest(ledger, window: window, frame: resized, components: .all)
        _ = ledger.suppressFrameWrite(windowId: id, preservingVerifiedSize: true)
        XCTAssertNil(ledger.trustedVerifiedSize(for: id))

        ledger.confirmFrameWrite(for: id, frame: frame)
        _ = ledger.suppressFrameWrite(windowId: id, preservingVerifiedSize: true)
        XCTAssertFalse(ledger.shouldSuppressFrameChangeRelayout(for: id, observedFrame: frame))
        XCTAssertEqual(ledger.trustedVerifiedSize(for: id), frame.size)
        XCTAssertFalse(ledger.shouldSuppressFrameChangeRelayout(for: id, observedFrame: resized))
        XCTAssertNil(ledger.trustedVerifiedSize(for: id))
    }

    func testAssumedWritesWithoutPriorStateDoNotInventVerification() throws {
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_504)
        let target = CGRect(x: 40, y: 50, width: 500, height: 400)
        for components in [AXFrameComponents.position, .size, .all] {
            let ledger = AXFrameApplicationLedger()
            let request = try assumedRequest(ledger, window: window, frame: target, components: components)

            _ = ledger.handleFrameApplyResults([success(for: request)])

            XCTAssertEqual(ledger.lastAppliedFrame(for: window.windowId), target)
            XCTAssertNil(ledger.trustedVerifiedSize(for: window.windowId))
            XCTAssertFalse(ledger.hasPendingFrameWrite(for: window.windowId))
        }
    }

    func testFreshMatchingSizeSurvivesUnverifiedMotionAfterSuppression() throws {
        let manager = AXManager()
        let ledger = manager.frameLedger
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_505)
        let id = window.windowId
        let start = CGRect(x: 10, y: 20, width: 640, height: 480)
        let target = start.offsetBy(dx: start.width / 4, dy: 0)
        ledger.confirmFrameWrite(for: id, frame: start)
        _ = ledger.suppressFrameWrite(windowId: id)
        XCTAssertNil(ledger.trustedVerifiedSize(for: id))
        let parts = manager.animationFrameComponents(for: id, targetFrame: target)
        XCTAssertEqual(parts, .all)
        let request = try assumedRequest(ledger, window: window, frame: target, components: parts)
        XCTAssertNil(request.currentFrameHint)
        let order = AXWindowService.frameWriteOrder(
            currentFrame: start, targetFrame: target, canSkipMatchingSize: true
        )
        XCTAssertEqual(order, .positionWithMatchingSize)
        _ = ledger.handleFrameApplyResults([success(for: request, writeOrder: order)])
        XCTAssertEqual(ledger.trustedVerifiedSize(for: id), start.size)
        let next = target.offsetBy(dx: target.width / 4, dy: 0)
        let movement = manager.animationFrameComponents(for: id, targetFrame: next)
        XCTAssertEqual(movement, .position)
        let move = try assumedRequest(ledger, window: window, frame: next, components: movement)
        _ = ledger.handleFrameApplyResults([success(for: move)])
        XCTAssertEqual(ledger.trustedVerifiedSize(for: id), start.size)
        let resized = next.insetBy(dx: next.width / 4, dy: 0)
        XCTAssertEqual(manager.animationFrameComponents(for: id, targetFrame: resized), .all)
        XCTAssertTrue(try XCTUnwrap(ledger.prepareFrameApplication(
            .init(pid: getpid(), window: window, frame: next, components: .all),
            isRetry: false, terminalObserver: nil
        ).request).verify)
    }

    func testSkippingSizeRequiresAnExactLiveMatch() {
        let target = CGRect(x: 10, y: 20, width: 640, height: 480)
        let smaller = target.insetBy(dx: target.width / 4, dy: 0)
        let larger = target.insetBy(dx: 0, dy: -target.height / 4)
        let almost = target.insetBy(dx: FrameTolerance.frameWrite / 4, dy: 0)
        XCTAssertEqual(AXWindowService.frameWriteOrder(currentFrame: target, targetFrame: target), .sizeThenPosition)
        for current in [nil, smaller, larger, almost] {
            XCTAssertNotEqual(AXWindowService.frameWriteOrder(
                currentFrame: current, targetFrame: target, canSkipMatchingSize: true
            ), .positionWithMatchingSize)
        }
    }

    func testSuppressionDiscardsAnInFlightMatchingSize() throws {
        let ledger = AXFrameApplicationLedger()
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_506)
        let target = CGRect(x: 10, y: 20, width: 640, height: 480)
        let request = try assumedRequest(ledger, window: window, frame: target, components: .all)
        _ = ledger.suppressFrameWrite(windowId: window.windowId)
        _ = ledger.handleFrameApplyResults([success(for: request, writeOrder: .positionWithMatchingSize)])
        XCTAssertNil(ledger.trustedVerifiedSize(for: window.windowId))
        XCTAssertNil(ledger.lastAppliedFrame(for: window.windowId))
    }

    private func assumedRequest(
        _ ledger: AXFrameApplicationLedger,
        window: AXWindowRef,
        frame: CGRect,
        components: AXFrameComponents
    ) throws -> AXFrameApplicationRequest {
        try XCTUnwrap(ledger.prepareFrameApplication(
            .init(pid: getpid(), window: window, frame: frame, components: components),
            isRetry: false,
            verify: false,
            terminalObserver: nil
        ).request)
    }

    private func success(
        for request: AXFrameApplicationRequest,
        observedFrame: CGRect? = nil,
        writeOrder: AXFrameWriteOrder = .sizeThenPosition
    ) -> AXFrameApplyResult {
        AXFrameApplyResult(
            requestId: request.requestId,
            pid: request.pid,
            windowId: request.windowId,
            expectedWindow: request.expectedWindow,
            targetFrame: request.frame,
            currentFrameHint: request.currentFrameHint,
            writeResult: AXFrameWriteResult(
                observedFrame: observedFrame,
                writeOrder: writeOrder,
                sizeError: .success,
                positionError: .success,
                failureReason: nil,
                components: request.components
            ),
            traceRequestId: request.traceRequestId
        )
    }
}
