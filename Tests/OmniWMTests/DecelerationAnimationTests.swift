// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class DecelerationAnimationTests: XCTestCase {
    private let decay = 1000.0 * log(DecelerationAnimation.decelerationRate)

    func testSettlesAtProjectedEndpoint() {
        let animation = DecelerationAnimation(from: 0, velocity: 300, startTime: 0)
        let expected = 0 - 300 / decay

        XCTAssertEqual(animation.restingOffset, expected)
        XCTAssertEqual(animation.value(at: 0), 0)
        XCTAssertEqual(animation.velocity(at: 0), 300)
        XCTAssertEqual(animation.value(at: 10), expected)
        XCTAssertTrue(animation.isComplete(at: 10))
    }

    func testZeroVelocitySettlesImmediately() {
        let animation = DecelerationAnimation(from: 42, velocity: 0, startTime: 0)

        XCTAssertEqual(animation.restingOffset, 42)
        XCTAssertEqual(animation.value(at: 0), 42)
        XCTAssertTrue(animation.isComplete(at: 0))
    }

    func testOffsetByShiftsLiveValue() {
        let animation = DecelerationAnimation(from: 0, velocity: 300, startTime: 0)
        let before = animation.value(at: 1.0)
        animation.offsetBy(25)

        XCTAssertEqual(animation.value(at: 1.0), before + 25)
    }

    func testNonfiniteInputsSettleImmediatelyAtFiniteValue() {
        let invalidOrigin = DecelerationAnimation(from: .nan, velocity: .infinity, startTime: .nan)
        XCTAssertTrue(invalidOrigin.value(at: 0).isFinite)
        XCTAssertTrue(invalidOrigin.restingOffset.isFinite)
        XCTAssertTrue(invalidOrigin.isComplete(at: 0))

        let invalidTime = DecelerationAnimation(from: 42, velocity: 300, startTime: 0)
        XCTAssertEqual(invalidTime.value(at: .nan), invalidTime.restingOffset)
        XCTAssertTrue(invalidTime.isComplete(at: .infinity))
    }

    func testNonfiniteRebaseEndsAnimation() {
        let velocity = 300.0
        let animation = DecelerationAnimation(from: 0, velocity: velocity, startTime: 0)
        animation.offsetBy(.nan)

        XCTAssertTrue(animation.isComplete(at: 0))
        XCTAssertTrue(animation.value(at: 0).isFinite)

        let translation = -velocity / decay
        animation.offsetBy(translation)
        XCTAssertTrue(animation.isComplete(at: 0))
        XCTAssertEqual(animation.value(at: 0), translation + translation)
    }

    func testNonfiniteProjectionSettlesAtTheOrigin() {
        let origin = Double.greatestFiniteMagnitude
        let animation = DecelerationAnimation(from: origin, velocity: origin, startTime: 0)

        XCTAssertTrue(animation.isComplete(at: 0))
        XCTAssertEqual(animation.restingOffset, origin)
        XCTAssertEqual(animation.value(at: 0), origin)
    }
}
