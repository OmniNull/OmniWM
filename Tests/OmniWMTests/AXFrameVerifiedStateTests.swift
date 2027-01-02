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
        let writtenTop = target.maxY
        let composed = CGRect(
            x: target.minX, y: writtenTop - priorFrame.height, width: priorFrame.width, height: priorFrame.height
        )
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

    func testSkippingSizeRequiresALiveMatchWithinTolerance() {
        let target = CGRect(x: 10, y: 20, width: 1506.5, height: 1248)
        let rounded = CGRect(x: 90, y: 20, width: 1506, height: 1248)
        let smaller = target.insetBy(dx: target.width / 4, dy: 0)
        let larger = target.insetBy(dx: 0, dy: -target.height / 4)
        let onePointOff = target.insetBy(dx: FrameTolerance.frameWrite / 2, dy: 0)
        XCTAssertEqual(AXWindowService.frameWriteOrder(currentFrame: target, targetFrame: target), .sizeThenPosition)
        for current in [target, rounded] {
            XCTAssertEqual(AXWindowService.frameWriteOrder(
                currentFrame: current, targetFrame: target, canSkipMatchingSize: true
            ), .positionWithMatchingSize)
        }
        for current in [nil, smaller, larger, onePointOff] {
            XCTAssertNotEqual(AXWindowService.frameWriteOrder(
                currentFrame: current, targetFrame: target, canSkipMatchingSize: true
            ), .positionWithMatchingSize)
        }
    }

    func testUnverifiedSizeWriteIsCheckedOnTheNextFrameInsteadOfRepeated() throws {
        let manager = AXManager()
        let ledger = manager.frameLedger
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_508)
        let id = window.windowId
        let first = CGRect(x: 10, y: 20, width: 1506.5, height: 1248)
        let reveal = try assumedRequest(ledger, window: window, frame: first, components: .all)
        _ = ledger.handleFrameApplyResults([success(for: reveal)])
        XCTAssertNil(ledger.trustedVerifiedSize(for: id))

        let second = first.offsetBy(dx: 40, dy: 0)
        let parts = manager.animationFrameComponents(for: id, targetFrame: second)
        XCTAssertEqual(parts, .all)
        let request = try assumedRequest(ledger, window: window, frame: second, components: parts)
        XCTAssertEqual(request.currentFrameHint, first)
        XCTAssertTrue(AXWindowService.readsFrameBeforeWriting(
            second, currentFrameHint: request.currentFrameHint, components: parts, verify: request.verify
        ))
        let live = CGRect(x: 10, y: 20, width: 1506, height: 1248)
        let order = AXWindowService.frameWriteOrder(
            currentFrame: live, targetFrame: second, canSkipMatchingSize: true
        )
        _ = ledger.handleFrameApplyResults([success(for: request, writeOrder: order, matchedSize: live.size)])
        XCTAssertEqual(
            manager.animationFrameComponents(for: id, targetFrame: second.offsetBy(dx: 40, dy: 0)), .position
        )
    }

    func testMatchingSizeRecordsTheLiveSizeInsteadOfTheTarget() throws {
        let manager = AXManager()
        let ledger = manager.frameLedger
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_509)
        let id = window.windowId
        let target = CGRect(x: 10, y: 20, width: 1506.5, height: 1248)
        let live = CGSize(width: 1506, height: 1248)
        let request = try assumedRequest(ledger, window: window, frame: target, components: .all)
        _ = ledger.handleFrameApplyResults([
            success(for: request, writeOrder: .positionWithMatchingSize, matchedSize: live)
        ])
        XCTAssertEqual(ledger.trustedVerifiedSize(for: id), live)
        XCTAssertEqual(ledger.lastAppliedFrame(for: id), CGRect(origin: target.origin, size: live))

        let moved = target.offsetBy(dx: 40, dy: 0)
        let move = try assumedRequest(ledger, window: window, frame: moved, components: .position)
        _ = ledger.handleFrameApplyResults([success(for: move)])
        XCTAssertEqual(ledger.trustedVerifiedSize(for: id), live)

        let onePointWider = CGRect(x: 50, y: 20, width: 1507, height: 1248)
        XCTAssertEqual(manager.animationFrameComponents(for: id, targetFrame: onePointWider), .all)
    }

    func testFrameIsReadBeforeWritingOnlyWhenTheReadCanHelp() {
        let target = CGRect(x: 10, y: 20, width: 1506.5, height: 1248)
        let moved = target.offsetBy(dx: 40, dy: 0)
        let resized = target.insetBy(dx: 40, dy: 0)
        func reads(_ hint: CGRect?, _ components: AXFrameComponents = .all, verify: Bool = false) -> Bool {
            AXWindowService.readsFrameBeforeWriting(
                target, currentFrameHint: hint, components: components, verify: verify
            )
        }
        XCTAssertTrue(reads(nil))
        XCTAssertTrue(reads(nil, verify: true))
        XCTAssertTrue(reads(moved))
        XCTAssertFalse(reads(moved, verify: true))
        XCTAssertFalse(reads(resized))
        XCTAssertFalse(reads(target.insetBy(dx: FrameTolerance.frameWrite / 4, dy: 0)))
        XCTAssertFalse(reads(nil, .position))
        XCTAssertFalse(reads(moved, .size))
    }

    func testMatchingHeightKeepsTheWrittenTopEdge() throws {
        let ledger = AXFrameApplicationLedger()
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_510)
        let target = CGRect(x: 10, y: 20, width: 1506, height: 1248.5)
        let live = CGSize(width: 1506, height: 1248)
        let request = try assumedRequest(ledger, window: window, frame: target, components: .all)
        _ = ledger.handleFrameApplyResults([
            success(for: request, writeOrder: .positionWithMatchingSize, matchedSize: live)
        ])
        XCTAssertEqual(ledger.lastAppliedFrame(for: window.windowId), CGRect(
            origin: CGPoint(x: target.minX, y: target.maxY - live.height), size: live
        ))

        let moved = target.offsetBy(dx: 40, dy: 0)
        let move = try assumedRequest(ledger, window: window, frame: moved, components: .position)
        _ = ledger.handleFrameApplyResults([success(for: move)])
        let applied = try XCTUnwrap(ledger.lastAppliedFrame(for: window.windowId))
        XCTAssertEqual(applied, CGRect(origin: CGPoint(x: moved.minX, y: moved.maxY - live.height), size: live))

        XCTAssertNotNil(ledger.prepareFrameApplication(
            .init(
                pid: getpid(), window: window,
                frame: applied.offsetBy(dx: 0, dy: -FrameTolerance.frameWrite), components: .position
            ),
            isRetry: false, verify: false, terminalObserver: nil
        ).request)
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

    private let settledFrame = CGRect(x: 10, y: 20, width: 640, height: 480)

    private func movedWindow(in ledger: AXFrameApplicationLedger) throws -> AXFrameApplicationTarget {
        let window = AXWindowRef(element: AXUIElementCreateApplication(getpid()), windowId: 467_507)
        let start = settledFrame.offsetBy(dx: settledFrame.width / 4, dy: 0)
        ledger.confirmFrameWrite(for: window.windowId, frame: start)
        let motion = try assumedRequest(ledger, window: window, frame: settledFrame, components: .position)
        XCTAssertFalse(motion.verifyBeforeWrite)
        _ = ledger.handleFrameApplyResults([success(for: motion)])
        return .init(pid: getpid(), window: window, frame: settledFrame)
    }

    private func settlement(
        in ledger: AXFrameApplicationLedger, generations: LockedWindowGenerationMap
    ) throws -> AppAXFrameWriteRequest {
        let target = try movedWindow(in: ledger)
        let request = try XCTUnwrap(ledger.prepareFrameApplication(
            target, isRetry: false, terminalObserver: nil
        ).request)
        XCTAssertTrue(request.verifyBeforeWrite)
        XCTAssertTrue(request.verify)
        XCTAssertEqual(request.components, .all)
        return AppAXFrameWriteRequest(
            requestId: request.requestId, pid: request.pid, windowId: request.windowId,
            expectedWindow: request.expectedWindow, frame: request.frame, currentFrameHint: request.currentFrameHint,
            components: request.components, generation: generations.nextGeneration(for: request.windowId),
            verify: request.verify, verifyBeforeWrite: request.verifyBeforeWrite
        )
    }

    func testExactMotionLandingVerifiesWithoutRewritingEitherAttribute() throws {
        let ledger = AXFrameApplicationLedger()
        let generations = LockedWindowGenerationMap()
        let request = try settlement(in: ledger, generations: generations)
        var reads = 0
        let result = applyFrameWriteRequest(
            request, pid: getpid(), generations: generations,
            writeFrame: { _, _, _, _, _ in
                XCTFail("An exact landing needs no writes")
                return .skipped(targetFrame: self.settledFrame, currentFrameHint: nil, failureReason: .cancelled)
            }, readFrame: { _ in
                reads += 1
                return self.settledFrame
            }
        )
        XCTAssertEqual(reads, 1)
        XCTAssertFalse(result.didAttemptWrite)
        XCTAssertEqual(result.writeResult.observedFrame, settledFrame)
        XCTAssertEqual(result.confirmedFrame, settledFrame)
        let outcome = ledger.handleFrameApplyResults([result])
        XCTAssertTrue(outcome.retries.isEmpty)
        XCTAssertFalse(ledger.hasPendingFrameWrite(for: request.windowId))
        XCTAssertNil(ledger.prepareFrameApplication(
            .init(pid: getpid(), window: request.expectedWindow, frame: settledFrame),
            isRetry: false, terminalObserver: nil
        ).request)
    }

    func testStaleOrUnreadableLandingWritesAndVerifiesTheFullFrame() throws {
        let smaller = settledFrame.insetBy(dx: settledFrame.width / 4, dy: 0)
        let moved = settledFrame.offsetBy(dx: FrameTolerance.frameWrite / 2, dy: 0)
        for observed in [smaller, moved, nil] {
            let ledger = AXFrameApplicationLedger()
            let generations = LockedWindowGenerationMap()
            let request = try settlement(in: ledger, generations: generations)
            var writes = 0
            let result = applyFrameWriteRequest(
                request, pid: getpid(), generations: generations,
                writeFrame: { _, frame, _, components, verify in
                    writes += 1
                    XCTAssertEqual(frame, self.settledFrame)
                    XCTAssertEqual(components, .all)
                    XCTAssertTrue(verify)
                    return .init(
                        observedFrame: smaller, writeOrder: .positionThenSize, sizeError: .success,
                        positionError: .success, failureReason: .verificationMismatch, components: components
                    )
                }, readFrame: { _ in observed }
            )
            XCTAssertEqual(writes, 1)
            XCTAssertTrue(result.didAttemptWrite)
            XCTAssertNil(result.confirmedFrame)
            let outcome = ledger.handleFrameApplyResults([result])
            let retry = try XCTUnwrap(outcome.retries.first)
            let replacement = try XCTUnwrap(ledger.prepareFrameApplication(
                retry.applicationTarget(windowId: request.windowId), isRetry: true, terminalObserver: nil
            ).request)
            XCTAssertFalse(replacement.verifyBeforeWrite)
            XCTAssertEqual(replacement.components, .all)
            XCTAssertTrue(replacement.verify)
        }
    }

    func testNewerMovementDuringVerificationCancelsTheOlderLanding() throws {
        let ledger = AXFrameApplicationLedger()
        let generations = LockedWindowGenerationMap()
        let request = try settlement(in: ledger, generations: generations)
        let result = applyFrameWriteRequest(
            request, pid: getpid(), generations: generations,
            writeFrame: { _, _, _, _, _ in
                XCTFail("Superseded motion must not write")
                return .skipped(targetFrame: self.settledFrame, currentFrameHint: nil, failureReason: .cancelled)
            }, readFrame: { window in
                _ = generations.nextGeneration(for: window.windowId)
                return self.settledFrame.offsetBy(dx: self.settledFrame.width, dy: 0)
            }
        )
        XCTAssertEqual(result.writeResult.failureReason, .cancelled)
        XCTAssertFalse(result.didAttemptWrite)
        XCTAssertNil(result.confirmedFrame)
    }

    func testForcedResizedAndPendingFramesKeepFullWrites() throws {
        let ledger = AXFrameApplicationLedger()
        let target = try movedWindow(in: ledger)
        ledger.forceApplyNextFrame(for: target.windowId)
        let forced = try XCTUnwrap(ledger.prepareFrameApplication(
            target, isRetry: false, terminalObserver: nil
        ).request)
        XCTAssertFalse(forced.verifyBeforeWrite)
        let other = AXFrameApplicationLedger()
        let current = try movedWindow(in: other)
        let resized = settledFrame.insetBy(dx: settledFrame.width / 4, dy: 0)
        let resize = try XCTUnwrap(other.prepareFrameApplication(
            .init(pid: getpid(), window: current.expectedWindow, frame: resized),
            isRetry: false, terminalObserver: nil
        ).request)
        XCTAssertFalse(resize.verifyBeforeWrite)
        let superseding = try XCTUnwrap(other.prepareFrameApplication(
            current, isRetry: false, terminalObserver: nil
        ).request)
        XCTAssertFalse(superseding.verifyBeforeWrite)
        XCTAssertEqual(superseding.components, .all)
        XCTAssertTrue(superseding.verify)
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
        writeOrder: AXFrameWriteOrder = .sizeThenPosition,
        matchedSize: CGSize? = nil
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
                components: request.components,
                matchedSize: matchedSize
            ),
            traceRequestId: request.traceRequestId
        )
    }
}
