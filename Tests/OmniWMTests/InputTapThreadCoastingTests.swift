// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
final class InputTapThreadCoastingTests: XCTestCase {
    func testClaimedCoastingIsSwallowedWithoutTheMainThread() {
        let handler = makeHandler()
        handler.tapInputs.suppressTrackpadMomentumScroll = true

        let answer = Mutex<Bool?>(nil)
        let answered = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { answered.signal() }
            guard let event = Self.scroll(momentum: .continuous) else { return }
            let isSwallowed = MouseEventHandler.processTapCallback(type: .scrollWheel, event: event)
            answer.withLock { $0 = isSwallowed }
        }
        XCTAssertEqual(answered.wait(timeout: .now() + failureBound), .success, "the main thread was asked")

        XCTAssertEqual(answer.withLock { $0 }, true)
    }

    func testACaptureCountsTheCoastingSwallowedSinceItBegan() throws {
        let handler = makeHandler()
        handler.tapInputs.suppressTrackpadMomentumScroll = true
        XCTAssertTrue(try isSwallowed(momentum: .begin))

        handler.beginPerformanceCapture()
        try assertCoasting(0, in: handler.performanceSnapshot())
        XCTAssertTrue(try isSwallowed(momentum: .continuous))
        try assertCoasting(1, in: handler.performanceSnapshot())
        try assertCoasting(1, in: handler.performanceSnapshot())
        XCTAssertTrue(try isSwallowed(momentum: .end))
        try assertCoasting(2, in: handler.endPerformanceCapture())

        handler.beginPerformanceCapture()
        try assertCoasting(0, in: handler.endPerformanceCapture())
    }

    func testCoastingIsSwallowedExactlyWhileASwipeOwnsIt() throws {
        let handler = makeHandler()
        let tap = handler.inputTapThread
        for phase in [MouseInputState.GesturePhase.idle, .armed, .committed] {
            for consumesUntilLift in [false, true] {
                for claimsMomentum in [false, true] {
                    handler.tapInputs = TapFilterInputs(
                        gesturePhase: phase, consumeTrackpadScrollUntilAllTouchesLift: consumesUntilLift,
                        suppressTrackpadMomentumScroll: claimsMomentum
                    )
                    let state = "\(phase), until lift \(consumesUntilLift), claimed \(claimsMomentum)"
                    let answeredBefore = tap.swallowedCoasting.load(ordering: .relaxed)
                    let isOwned = phase != .idle || consumesUntilLift || claimsMomentum
                    XCTAssertEqual(try isSwallowed(momentum: .continuous), isOwned, state)

                    let skipsMain = claimsMomentum && phase == .idle && !consumesUntilLift
                    let answered = tap.swallowedCoasting.load(ordering: .relaxed) - answeredBefore
                    XCTAssertEqual(answered, skipsMain ? 1 : 0, state)
                }
            }
        }
        handler.tapInputs = TapFilterInputs()
    }

    func testANewScrollGetsItsOwnCoastingBack() throws {
        let handler = makeHandler()
        handler.tapInputs.suppressTrackpadMomentumScroll = true
        XCTAssertTrue(try isSwallowed(phase: .changed), "the end of the swipe itself")
        XCTAssertTrue(try isSwallowed(momentum: .begin))
        XCTAssertTrue(try isSwallowed(momentum: .end))

        XCTAssertFalse(try isSwallowed(phase: .began))
        XCTAssertFalse(try isSwallowed(momentum: .begin))
        XCTAssertFalse(try isSwallowed(momentum: .continuous))
    }

    func testTheLockScreenGetsAllInputAndUnlockingEndsThat() throws {
        for latches in [
            TapFilterInputs(suppressTrackpadMomentumScroll: true),
            TapFilterInputs(consumeTrackpadScrollUntilAllTouchesLift: true),
            TapFilterInputs(gesturePhase: .armed)
        ] {
            let handler = makeHandler()
            let controller = try XCTUnwrap(handler.controller)
            handler.tapInputs = latches
            XCTAssertTrue(try isSwallowed(momentum: .continuous), "\(latches)")

            controller.isLockScreenActive = true
            XCTAssertFalse(try isSwallowed(momentum: .continuous), "\(latches)")
            XCTAssertTrue(handler.inputTapThread.filterSnapshot.isInputSuppressed, "\(latches)")

            controller.isLockScreenActive = false
            XCTAssertFalse(handler.inputTapThread.filterSnapshot.isInputSuppressed, "\(latches)")
        }
    }

    func testSwallowedCoastingStaysInTheTrace() throws {
        let recorder = TrackpadScrollTrace.shared
        recorder.beginCapture()
        defer {
            recorder.endCapture()
            recorder.releaseStorage()
        }
        let handler = makeHandler()
        handler.tapInputs.suppressTrackpadMomentumScroll = true
        XCTAssertTrue(try isSwallowed(momentum: .continuous))

        let line = try XCTUnwrap(recorder.dump().split(separator: "\n").first { $0.contains(" scroll ") })
        XCTAssertTrue(line.contains(" momentum=\(CGMomentumScrollPhase.continuous.rawValue) "), String(line))
        XCTAssertTrue(line.hasSuffix(" suppressed=true reason=momentumTail decidedOn=inputThread"), String(line))
    }

    private func makeHandler() -> MouseEventHandler {
        let previous = MouseEventHandler._instance
        addTeardownBlock { @MainActor in MouseEventHandler._instance = previous }
        let handler = InputControllerTestSupport.controller(for: self).mouseEventHandler
        MouseEventHandler._instance = handler
        handler.syncTapFilterSnapshot()
        return handler
    }

    private func assertCoasting(
        _ count: UInt64, in capture: MouseEventHandler.PerformanceSnapshot?, line: UInt = #line
    ) throws {
        let capture = try XCTUnwrap(capture, line: line)
        XCTAssertEqual(capture.cgEvents, count, line: line)
        XCTAssertEqual(capture.scrollEvents, count, line: line)
        XCTAssertEqual(capture.droppedTrackpadScrollEvents, count, line: line)
    }

    private func isSwallowed(phase: CGScrollPhase? = nil, momentum: CGMomentumScrollPhase = .none) throws -> Bool {
        let event = try XCTUnwrap(Self.scroll(phase: phase, momentum: momentum))
        return MouseEventHandler.processTapCallback(type: .scrollWheel, event: event)
    }

    private nonisolated static func scroll(
        phase: CGScrollPhase? = nil, momentum: CGMomentumScrollPhase = .none
    ) -> CGEvent? {
        let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0
        )
        event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
        event?.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
        return event
    }
}
