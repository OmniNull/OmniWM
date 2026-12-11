// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class ScratchpadSlideMotionTests: XCTestCase {
    private let parked = CGPoint(x: 2559, y: 80)
    private let restored = CGPoint(x: 120, y: 80)

    func testMotionLandsExactlyOnTheTargetAndNeverOvershoots() {
        let motion = ScratchpadSlideMotion(from: parked, to: restored, startTime: 10)

        XCTAssertEqual(motion.origin(at: 9), parked)
        XCTAssertEqual(motion.origin(at: 10), parked)
        var previousX = parked.x
        for step in 1 ..< 30 {
            let origin = motion.origin(at: 10 + motion.duration * Double(step) / 30)
            XCTAssertLessThanOrEqual(origin.x, previousX)
            XCTAssertGreaterThanOrEqual(origin.x, restored.x)
            XCTAssertEqual(origin.y, 80)
            previousX = origin.x
        }
        XCTAssertFalse(motion.isComplete(at: 10 + motion.duration * 0.99))
        XCTAssertTrue(motion.isComplete(at: 10 + motion.duration))
        XCTAssertEqual(motion.origin(at: 10 + motion.duration), restored)
        XCTAssertEqual(motion.origin(at: 1000), restored)
    }

    func testAnimationSpeedScalesTheDuration() {
        let normal = ScratchpadSlideMotion(from: parked, to: restored, startTime: 0)
        let fast = ScratchpadSlideMotion(
            from: parked,
            to: restored,
            startTime: 0,
            config: MotionSnapshot(animationsEnabled: true, animationSpeed: 2).scaled(ScratchpadSlideMotion.config)
        )

        XCTAssertEqual(normal.duration, ScratchpadSlideMotion.config.duration, accuracy: 1e-9)
        XCTAssertEqual(fast.duration, normal.duration / 2, accuracy: 1e-9)
    }

    func testRetargetStartsFromThePresentedOriginAndTakesTimeForTheRemainingDistance() {
        let reveal = ScratchpadSlideMotion(from: parked, to: restored, startTime: 0)
        let interruptedAt = reveal.duration * 0.25
        let presented = reveal.origin(at: interruptedAt)

        let back = reveal.retargeted(to: parked, at: interruptedAt)

        XCTAssertEqual(back.origin(at: interruptedAt), presented)
        XCTAssertLessThan(back.duration, reveal.duration)
        XCTAssertGreaterThanOrEqual(
            back.duration,
            reveal.duration * Double(ScratchpadSlideMotion.minimumRetargetFraction) - 1e-9
        )
        XCTAssertEqual(back.origin(at: interruptedAt + back.duration), parked)
    }

    func testRetargetNearTheTargetStillTakesTheMinimumFraction() {
        let reveal = ScratchpadSlideMotion(from: parked, to: restored, startTime: 0)
        let nearlyThere = reveal.duration * 0.99

        let back = reveal.retargeted(to: restored, at: nearlyThere)

        XCTAssertEqual(
            back.duration,
            reveal.duration * Double(ScratchpadSlideMotion.minimumRetargetFraction),
            accuracy: 1e-9
        )
        XCTAssertEqual(back.origin(at: nearlyThere + back.duration), restored)
    }

    func testZeroDistanceMotionIsAlreadyComplete() {
        let motion = ScratchpadSlideMotion(from: restored, to: restored, startTime: 5)

        XCTAssertTrue(motion.isComplete(at: 5))
        XCTAssertEqual(motion.origin(at: 5), restored)
    }

    func testPathThatCrossesANeighbouringDisplayIsDetected() {
        let home = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let right = CGRect(x: 2560, y: 0, width: 1920, height: 1080)
        let above = CGRect(x: 0, y: 1440, width: 2560, height: 1440)
        let window = CGRect(x: 120, y: 80, width: 900, height: 620)
        let parkedRight = CGRect(origin: CGPoint(x: 2559, y: 80), size: window.size)
        let parkedLeft = CGRect(origin: CGPoint(x: -899, y: 80), size: window.size)

        XCTAssertTrue(ScratchpadSlidePath.crossesOtherDisplay(
            from: window, to: parkedRight, otherDisplays: [right]
        ))
        XCTAssertFalse(ScratchpadSlidePath.crossesOtherDisplay(
            from: window, to: parkedLeft, otherDisplays: [right]
        ))
        XCTAssertFalse(ScratchpadSlidePath.crossesOtherDisplay(
            from: window, to: parkedLeft, otherDisplays: [above]
        ))
        XCTAssertFalse(ScratchpadSlidePath.crossesOtherDisplay(
            from: window, to: parkedRight, otherDisplays: []
        ))
        XCTAssertFalse(ScratchpadSlidePath.crossesOtherDisplay(
            from: window,
            to: CGRect(origin: CGPoint(x: 1660, y: 80), size: window.size),
            otherDisplays: [right, home.offsetBy(dx: -2560, dy: 0)]
        ))
    }

    func testBookStartsFreshFlightsAndRetargetsInterruptedOnes() throws {
        var book = ScratchpadSlideBook<String>()

        XCTAssertNil(book.start(
            windowId: 1,
            route: .init(from: parked, to: restored, size: CGSize(width: 900, height: 620), displayId: 7),
            payload: "reveal", at: 0
        ))
        let midway = ScratchpadSlideMotion.config.duration / 2
        let presented = try XCTUnwrap(book.presentedOrigin(for: 1, at: midway))

        let superseded = book.start(
            windowId: 1,
            route: .init(
                from: CGPoint(x: -5000, y: -5000),
                to: parked,
                size: CGSize(width: 900, height: 620),
                displayId: 7
            ),
            payload: "park", at: midway
        )

        XCTAssertEqual(superseded, "reveal")
        XCTAssertEqual(book.flight(for: 1)?.payload, "park")
        XCTAssertEqual(book.presentedOrigin(for: 1, at: midway), presented)
        XCTAssertEqual(book.flight(for: 1)?.motion.to, parked)
    }

    func testAdvanceMovesEveryFlightOnTheDisplayAndLandsThemOnTheirExactTargets() throws {
        var book = ScratchpadSlideBook<String>()
        let size = CGSize(width: 900, height: 620)
        book.start(
            windowId: 1,
            route: .init(from: parked, to: restored, size: size, displayId: 7),
            payload: "a", at: 0
        )
        book.start(
            windowId: 2,
            route: .init(from: CGPoint(x: 2559, y: 400), to: CGPoint(x: 600, y: 400), size: size, displayId: 7),
            payload: "b", at: 0
        )
        book.start(
            windowId: 3,
            route: .init(from: parked, to: restored, size: size, displayId: 8),
            payload: "c", at: 0
        )

        let midway = book.advance(onDisplay: 7, at: 0.1)
        XCTAssertEqual(midway.moves.map(\.windowId), [1, 2])
        XCTAssertTrue(midway.landed.isEmpty)
        XCTAssertTrue(book.hasFlights(onDisplay: 7))

        let end = book.advance(onDisplay: 7, at: 1)
        XCTAssertEqual(end.moves, [
            .init(windowId: 1, origin: restored),
            .init(windowId: 2, origin: CGPoint(x: 600, y: 400))
        ])
        XCTAssertEqual(end.landed.map(\.payload), ["a", "b"])
        XCTAssertFalse(book.hasFlights(onDisplay: 7))
        XCTAssertTrue(book.hasFlights(onDisplay: 8))
        XCTAssertEqual(try XCTUnwrap(book.flight(for: 3)).payload, "c")
    }

    func testRemovingFlightsByDisplayLeavesOtherDisplaysAlone() {
        var book = ScratchpadSlideBook<String>()
        let size = CGSize(width: 10, height: 10)
        book.start(
            windowId: 1,
            route: .init(from: parked, to: restored, size: size, displayId: 7),
            payload: "a", at: 0
        )
        book.start(
            windowId: 2,
            route: .init(from: parked, to: restored, size: size, displayId: 8),
            payload: "b", at: 0
        )

        XCTAssertEqual(book.removeAll(onDisplay: 7).map(\.payload), ["a"])
        XCTAssertNil(book.flight(for: 1))
        XCTAssertEqual(book.removeAll().map(\.payload), ["b"])
        XCTAssertTrue(book.isEmpty)
    }
}
