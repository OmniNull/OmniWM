// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class FingerPositionTests: XCTestCase {
    private let interval = 0.015
    private let step = 30.0
    private var trailing: Double {
        interval * SwipeTracker.trailingShare
    }

    private var reach: Double {
        interval * SwipeTracker.reachShare
    }

    private func tracker(steps: [Double]) -> (tracker: SwipeTracker, last: Double) {
        let tracker = SwipeTracker()
        tracker.push(delta: 0, timestamp: 1)
        for (index, delta) in steps.enumerated() {
            tracker.push(delta: delta, timestamp: 1 + Double(index + 1) * interval)
        }
        return (tracker, 1 + Double(steps.count) * interval)
    }

    func testAPositionBetweenTwoReportsLiesOnTheLineBetweenThem() {
        let (tracker, last) = tracker(steps: [step, step, step])
        for share in [0.25, 0.5, 0.75] {
            XCTAssertEqual(
                tracker.position(seenAt: last - interval * (1 - share) + trailing), step * (2 + share), accuracy: 1e-6
            )
            XCTAssertEqual(
                tracker.position(seenAt: last - interval * (2 - share) + trailing), step * (1 + share), accuracy: 1e-6
            )
        }
        XCTAssertEqual(tracker.position(seenAt: last + trailing), tracker.position, accuracy: 1e-6)
    }

    func testAfterTheNewestReportItGoesOnForHalfAnIntervalAtMost() {
        let (tracker, last) = tracker(steps: [step, step])
        XCTAssertEqual(
            tracker.position(seenAt: last + trailing + reach / 2), tracker.position + step / interval * reach / 2,
            accuracy: 1e-6
        )
        let farthest = tracker.position + step / interval * reach
        for late in [reach, interval, interval * 10] {
            XCTAssertEqual(tracker.position(seenAt: last + trailing + late), farthest, accuracy: 1e-6)
        }
    }

    func testARestingFingerStaysWhereItIs() {
        let (tracker, last) = tracker(steps: [step, 0])
        XCTAssertEqual(tracker.position(seenAt: last + trailing + reach), tracker.position)
    }

    func testATurnFollowsTheNewDirectionFromTheReportOn() {
        let (tracker, last) = tracker(steps: [step, step, -step])
        XCTAssertLessThan(tracker.position(seenAt: last + trailing + reach), tracker.position)
        XCTAssertEqual(tracker.position(seenAt: last - interval + trailing), step * 2, accuracy: 1e-6)
    }

    func testTheFingerOnlyOutrunsASmallStepAgainstItsNewestMovement() {
        let limit = step * SwipeTracker.reachShare
        for direction in [1.0, -1.0] {
            let (moving, _) = tracker(steps: [step * direction])
            XCTAssertTrue(moving.outruns(-direction * limit / 2))
            XCTAssertFalse(moving.outruns(-direction * limit))
            XCTAssertFalse(moving.outruns(direction * limit / 2))
        }
        XCTAssertFalse(tracker(steps: [step, 0]).tracker.outruns(-limit / 2))
        XCTAssertFalse(SwipeTracker().outruns(-limit / 2))
    }

    func testAMissingReportKeepsTheSpeedOfTheLongerGap() {
        let tracker = SwipeTracker()
        tracker.push(delta: 0, timestamp: 1)
        tracker.push(delta: step, timestamp: 1 + interval)
        let last = 1 + interval * 3
        tracker.push(delta: step * 2, timestamp: last)
        XCTAssertEqual(tracker.position(seenAt: last - interval + trailing), step * 2, accuracy: 1e-6)
        XCTAssertEqual(
            tracker.position(seenAt: last + trailing + reach), step * 3 + step / interval * reach, accuracy: 1e-6
        )
    }

    func testWithoutTwoReportsThereIsOnlyTheRawPosition() {
        let tracker = SwipeTracker()
        XCTAssertEqual(tracker.position(seenAt: 1), 0)
        tracker.push(delta: step, timestamp: 1)
        XCTAssertEqual(tracker.position(seenAt: 1 + interval), step)
        tracker.push(delta: step, timestamp: 1)
        XCTAssertEqual(tracker.position(seenAt: 1 + interval), step * 2)
        XCTAssertEqual(tracker.position(seenAt: .infinity), step * 2)
    }

    func testTheClockFollowsTheFastestReportAndForgivesLateOnes() throws {
        var clock = FingerClock()
        XCTAssertNil(clock.offset)
        let ahead = 500.0, fastest = 0.004
        for (index, late) in [0.009, 0, 0.012, 0.003].enumerated() {
            let arrival = 10 + Double(index) * interval
            clock.note(report: arrival + ahead - fastest - late, arrivingAt: arrival)
        }
        let drift = interval * 2 * FingerClock.driftAllowance
        XCTAssertEqual(try XCTUnwrap(clock.offset), ahead - fastest, accuracy: drift + 1e-9)
    }

    func testTheClockStartsOverWhenTheTrackpadCountsAnew() throws {
        var clock = FingerClock()
        clock.note(report: 900, arrivingAt: 10)
        clock.note(report: 3, arrivingAt: 10 + interval)
        XCTAssertEqual(try XCTUnwrap(clock.offset), 3 - (10 + interval), accuracy: 1e-9)
    }

    func testEveryReportBringsTheClockOfItsOwnTrackpad() throws {
        let ahead = [500, 500 + interval], silence = MultitouchFrameMailbox.liftTimeout + interval
        for (lifts, kinds) in [
            (true, [.began, .changed, .ended, .began]), (false, [.began, .changed, .cancelled, .began])
        ] as [(Bool, [MultitouchFrameMailbox.Kind])] {
            let mailbox = MultitouchFrameMailbox()
            mailbox.activate(generation: 1)
            func report(at arrival: TimeInterval, slot: Int, touching: Bool = true) {
                _ = mailbox.offer(
                    .init(touches: touching ? [.init(x: 0.5, y: 0.5)] : [], timestamp: arrival + ahead[slot]),
                    generation: 1, slot: slot, arrival: arrival
                )
            }
            report(at: 10, slot: 0)
            report(at: 10 + interval, slot: 0)
            if lifts { report(at: 10 + interval * 2, slot: 0, touching: false) }
            report(at: 10 + interval + silence, slot: 1)
            let deliveries = mailbox.take().deliveries
            XCTAssertEqual(deliveries.map(\.kind), kinds)
            XCTAssertEqual(deliveries.map(\.slot), [0, 0, 0, 1])
            for delivery in deliveries {
                XCTAssertEqual(try XCTUnwrap(delivery.clockOffset), ahead[delivery.slot], accuracy: 1e-9)
            }
        }
    }
}
