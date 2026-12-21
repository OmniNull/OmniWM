// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class MultitouchFrameMailboxTests: XCTestCase {
    func testBurstKeepsTheLastPositionBelowRecognitionAcrossLaterChanges() throws {
        let mailbox = MultitouchFrameMailbox()
        let generation: UInt = 1
        mailbox.activate(generation: generation)
        let threshold = TrackpadGestureIntent.recognitionThreshold
            / MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let origin = Float(0.5)
        let before = origin + Float(threshold * 0.75)
        let after = origin + Float(threshold * 1.25)
        let end = origin + Float(threshold * 2)
        let positions = [origin, origin + Float(threshold / 2), before, after, end]
        let sampleRate = 120.0
        for (index, y) in positions.enumerated() {
            let touches = Array(
                repeating: MultitouchGestureSource.RawTouch(x: origin, y: y),
                count: ThreeOrFourFingerCount.three.rawValue
            )
            _ = mailbox.offer(
                .init(touches: touches, timestamp: Double(index) / sampleRate), generation: generation, slot: 0
            )
        }
        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .changed])
        let change = try XCTUnwrap(deliveries.last)
        XCTAssertEqual(change.frame.touches.first?.y, end)
        XCTAssertEqual(change.lastBelowThreshold, CGPoint(x: CGFloat(origin), y: CGFloat(before)))
    }

    func testPartialLiftPreservesLatestMovementForEachFingerCount() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)
        mailbox.beginPerformanceCapture()
        for (index, fingers) in [4, 4, 4, 3, 3, 2, 1, 0].enumerated() {
            _ = offer(mailbox, touches: fingers, at: 1 + Double(index) / 100, generation: 7)
        }

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .changed, .changed, .changed, .changed, .ended])
        XCTAssertEqual(deliveries.map(\.frame.touches.count), [4, 4, 3, 2, 1, 0])
        XCTAssertEqual(deliveries.map(\.frame.timestamp), [1, 1.02, 1.04, 1.05, 1.06, 1.07])
        XCTAssertEqual(mailbox.endPerformanceCapture()?.overwrittenChanges, 2)
    }

    func testBurstPreservesTransitionsAndKeepsLatestChange() {
        let mailbox = MultitouchFrameMailbox(capacity: 6)
        mailbox.activate(generation: 7)
        mailbox.beginPerformanceCapture()

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1, generation: 7))
        for tick in 2 ... 10_001 {
            XCTAssertFalse(offer(mailbox, touches: 1, at: 1 + Double(tick - 1) / 1_000, generation: 7))
        }
        XCTAssertFalse(offer(mailbox, touches: 0, at: 11.001, generation: 7))

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .changed, .ended])
        XCTAssertEqual(deliveries[1].frame.timestamp, 11)
        let snapshot = mailbox.endPerformanceCapture()
        XCTAssertEqual(snapshot?.rawCallbacks, 10_002)
        XCTAssertEqual(snapshot?.overwrittenChanges, 9_999)
        XCTAssertEqual(snapshot?.transitionsQueued, 2)
        XCTAssertEqual(snapshot?.drainBatches, 1)
        XCTAssertEqual(snapshot?.cursorSamples, 0)
    }

    func testBoundDropsOnlyCompleteOldGestures() {
        let mailbox = MultitouchFrameMailbox(capacity: 6)
        mailbox.activate(generation: 9)

        for gesture in 0 ..< 10 {
            XCTAssertEqual(
                offer(mailbox, touches: 1, at: Double(gesture * 2), generation: 9),
                gesture == 0
            )
            XCTAssertFalse(offer(mailbox, touches: 0, at: Double(gesture * 2 + 1), generation: 9))
        }

        let deliveries = mailbox.take().deliveries
        XCTAssertLessThanOrEqual(deliveries.count, mailbox.capacity)
        XCTAssertEqual(deliveries.map(\.kind), [.began, .ended, .began, .ended])
        XCTAssertEqual(deliveries.map(\.frame.timestamp), [16, 17, 18, 19])
    }

    func testEndAtCapacityEvictsACompleteGestureInsteadOfStrandingBegin() {
        let mailbox = MultitouchFrameMailbox(capacity: 3)
        mailbox.activate(generation: 10)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1, generation: 10))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 2, generation: 10))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 3, generation: 10))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 4, generation: 10))

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .ended])
        XCTAssertEqual(deliveries.map(\.frame.timestamp), [3, 4])
    }

    func testStaleGenerationNeverSchedulesDrain() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 2)
        mailbox.beginPerformanceCapture()

        XCTAssertFalse(offer(mailbox, touches: 1, at: 1, slot: 0, generation: 1))
        XCTAssertEqual(mailbox.pendingCount, 0)
        XCTAssertEqual(mailbox.endPerformanceCapture()?.staleCallbacks, 1)
    }

    func testCaptureSeedsPreexistingPendingFramesAndRetainsHighWaterAfterDrain() {
        let mailbox = MultitouchFrameMailbox(capacity: 6)
        mailbox.activate(generation: 11)
        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, generation: 11))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.01, generation: 11))

        mailbox.beginPerformanceCapture()
        let initial = mailbox.performanceSnapshot()

        XCTAssertEqual(initial?.pendingFrames, 2)
        XCTAssertEqual(initial?.maximumPendingFrames, 2)
        XCTAssertEqual(initial?.rawCallbacks, 0)

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.count, 2)
        let final = mailbox.endPerformanceCapture()
        XCTAssertEqual(final?.pendingFrames, 0)
        XCTAssertEqual(final?.maximumPendingFrames, 2)
        XCTAssertEqual(final?.drainBatches, 1)
        XCTAssertEqual(final?.cursorSamples, 0)
    }

    func testSecondDeviceCannotOverwriteOrEndOwnerGesture() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.01, slot: 1, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.02, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 1.03, slot: 1, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 1.04, slot: 0, generation: 7))

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .changed, .ended])
        XCTAssertEqual(deliveries.map(\.frame.timestamp), [1.00, 1.02, 1.04])
    }

    func testQuarantinedDeviceBeginsOnlyAfterItLifts() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.01, slot: 1, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 1.02, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.03, slot: 1, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 1.04, slot: 1, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.05, slot: 1, generation: 7))

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .ended, .began])
        XCTAssertEqual(deliveries.last?.frame.timestamp, 1.05)
    }

    func testActivateClearsOwnerAndQuarantine() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.01, slot: 1, generation: 7))
        mailbox.activate(generation: 8)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.02, slot: 1, generation: 8))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.03, slot: 0, generation: 8))

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began])
        XCTAssertEqual(deliveries.first?.frame.timestamp, 1.02)
    }

    func testQuarantinedDeviceQueuesNoWork() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)
        mailbox.beginPerformanceCapture()

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.000, slot: 0, generation: 7))
        for tick in 1 ... 1_000 {
            let timestamp = 1 + Double(tick) / 1_000
            XCTAssertFalse(offer(mailbox, touches: 1, at: timestamp, slot: 0, generation: 7))
            XCTAssertFalse(offer(mailbox, touches: 1, at: timestamp, slot: 1, generation: 7))
        }
        XCTAssertFalse(offer(mailbox, touches: 0, at: 2.001, slot: 0, generation: 7))

        XCTAssertEqual(mailbox.take().deliveries.map(\.kind), [.began, .changed, .ended])
        let snapshot = mailbox.endPerformanceCapture()
        XCTAssertEqual(snapshot?.rawCallbacks, 2_002)
        XCTAssertEqual(snapshot?.overwrittenChanges, 999)
        XCTAssertEqual(snapshot?.transitionsQueued, 2)
        XCTAssertEqual(snapshot?.maximumPendingFrames, 3)
        XCTAssertEqual(snapshot?.pendingFrames, 0)
        XCTAssertEqual(snapshot?.drainBatches, 1)
    }

    func testOwnerFrameAfterMissingLiftCancelsAndRestarts() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)
        mailbox.beginPerformanceCapture()

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.01, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.20, slot: 0, generation: 7))

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .changed, .cancelled, .began])
        XCTAssertEqual(deliveries.map(\.frame.timestamp), [1.00, 1.01, 1.20, 1.20])
        XCTAssertTrue(deliveries[2].frame.touches.isEmpty)
        XCTAssertEqual(deliveries[3].frame.touches.count, 1)
        XCTAssertEqual(mailbox.endPerformanceCapture()?.transitionsQueued, 3)
    }

    func testSecondDeviceAfterMissingLiftCancelsOwnerAndBegins() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.01, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.20, slot: 1, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.21, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 1.22, slot: 1, generation: 7))

        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.kind), [.began, .changed, .cancelled, .began, .ended])
        XCTAssertEqual(deliveries.map(\.frame.timestamp), [1.00, 1.01, 1.20, 1.20, 1.22])
    }

    func testLateLiftFrameEndsWithoutCancel() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 0, at: 1.50, slot: 0, generation: 7))

        XCTAssertEqual(mailbox.take().deliveries.map(\.kind), [.began, .ended])
    }

    func testGapWithinBoundaryKeepsGestureContinuous() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.11, slot: 0, generation: 7))

        XCTAssertEqual(mailbox.take().deliveries.map(\.kind), [.began, .changed])
    }

    func testPhysicalSessionDoesNotAdvanceOnTimeoutRestart() {
        for gap in [0.01, 0.2, 20.0] {
            let mailbox = MultitouchFrameMailbox()
            mailbox.activate(generation: 7)
            XCTAssertTrue(offer(mailbox, touches: 3, at: 100, generation: 7))
            _ = mailbox.take()
            XCTAssertTrue(offer(mailbox, touches: 3, at: 100 + gap, generation: 7))
            let batch = mailbox.take()
            XCTAssertEqual(batch.contacts.sessions[0], 1)
            XCTAssertFalse(batch.contactsChanged)
            XCTAssertTrue(batch.deliveries.allSatisfy { $0.slot == 0 && $0.contactSession == 1 })
            XCTAssertEqual(batch.deliveries.map(\.kind), gap > 0.12 ? [.cancelled, .began] : [.changed])
        }
    }

    func testNonOwnerPhysicalStartPublishesMetadataWithoutGestureControl() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)
        XCTAssertTrue(offer(mailbox, touches: 3, at: 100, generation: 7))
        _ = mailbox.take()
        XCTAssertTrue(offer(mailbox, touches: 2, at: 100.01, slot: 1, generation: 7))
        let batch = mailbox.take()
        XCTAssertTrue(batch.deliveries.isEmpty)
        XCTAssertTrue(batch.contactsChanged)
        XCTAssertEqual(batch.contacts.sessions[0], 1)
        XCTAssertEqual(batch.contacts.sessions[1], 1)
        XCTAssertFalse(offer(mailbox, touches: 2, at: 100.02, slot: 1, generation: 7))
    }

    func testLatestPhysicalSessionsSurviveQueueEvictionAndGenerationReplacement() {
        let mailbox = MultitouchFrameMailbox(capacity: 3)
        mailbox.activate(generation: 7)
        for index in 0 ..< 10 {
            _ = offer(mailbox, touches: 3, at: Double(index), generation: 7)
            _ = offer(mailbox, touches: 0, at: Double(index) + 0.01, generation: 7)
        }
        let batch = mailbox.take()
        XCTAssertEqual(batch.contacts.sessions[0], 10)
        XCTAssertEqual(batch.deliveries.map(\.kind), [.began, .ended])
        XCTAssertEqual(batch.deliveries.map(\.frame.timestamp), [9, 9.01])
        XCTAssertEqual(batch.deliveries.map(\.contactSession), [10, 10])
        XCTAssertLessThanOrEqual(batch.deliveries.count, 3)
        XCTAssertTrue(batch.deliveries.allSatisfy { $0.contactSession == 10 })
        mailbox.activate(generation: 8)
        XCTAssertFalse(offer(mailbox, touches: 3, at: 11, generation: 7))
        let replacement = mailbox.take()
        XCTAssertEqual(replacement.contacts.generation, 8)
        XCTAssertEqual(replacement.contacts.sessions[0], 0)
        XCTAssertTrue(replacement.deliveries.isEmpty)
    }

    func testSteadyFramesBelowFloorScheduleNoDrainWhileCountChangesStillDeliver() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)
        mailbox.setSteadyFrameFloor(3)
        mailbox.beginPerformanceCapture()

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, generation: 7))
        XCTAssertEqual(mailbox.take().deliveries.map(\.kind), [.began])
        for tick in 1 ... 100 {
            XCTAssertFalse(offer(mailbox, touches: 1, at: 1 + Double(tick) / 1_000, generation: 7))
        }
        XCTAssertTrue(mailbox.take().deliveries.isEmpty)

        XCTAssertTrue(offer(mailbox, touches: 2, at: 1.15, generation: 7))
        XCTAssertEqual(mailbox.take().deliveries.map(\.frame.touches.count), [2])
        XCTAssertFalse(offer(mailbox, touches: 2, at: 1.16, generation: 7))

        XCTAssertTrue(offer(mailbox, touches: 3, at: 1.20, generation: 7))
        _ = mailbox.take()
        XCTAssertTrue(offer(mailbox, touches: 3, at: 1.21, generation: 7))
        _ = mailbox.take()

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.30, generation: 7))
        _ = mailbox.take()
        XCTAssertFalse(offer(mailbox, touches: 1, at: 1.31, generation: 7))
        XCTAssertTrue(offer(mailbox, touches: 0, at: 1.40, generation: 7))
        XCTAssertEqual(mailbox.take().deliveries.map(\.kind), [.ended])

        let snapshot = mailbox.endPerformanceCapture()
        XCTAssertEqual(snapshot?.overwrittenChanges, 0)
        XCTAssertEqual(snapshot?.drainBatches, 6)
    }

    func testSkippedSteadyFramesKeepTheOwnerAliveAgainstASecondDevice() {
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 7)
        mailbox.setSteadyFrameFloor(3)

        XCTAssertTrue(offer(mailbox, touches: 1, at: 1.00, slot: 0, generation: 7))
        _ = mailbox.take()
        for tick in 1 ... 30 {
            XCTAssertFalse(offer(mailbox, touches: 1, at: 1 + Double(tick) / 100, slot: 0, generation: 7))
        }
        _ = offer(mailbox, touches: 1, at: 1.30, slot: 1, generation: 7)

        XCTAssertTrue(mailbox.take().deliveries.isEmpty)
    }

    private func offer(
        _ mailbox: MultitouchFrameMailbox,
        touches: Int,
        at timestamp: Double,
        slot: Int = 0,
        generation: UInt
    ) -> Bool {
        mailbox.offer(
            MultitouchGestureSource.RawFrame(
                touches: Array(repeating: .init(x: 0.5, y: 0.5), count: touches),
                timestamp: timestamp
            ),
            generation: generation,
            slot: slot
        )
    }
}
