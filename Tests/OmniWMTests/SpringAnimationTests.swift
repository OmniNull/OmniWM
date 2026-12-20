// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class SpringAnimationTests: XCTestCase {
    func testNavigationReversalBrakesBeforeTheOrdinarySpringTurns() {
        let config = SpringConfig.niriHorizontalViewMovement
        let frequency = sqrt(config.stiffness)
        let distance = 1.0
        let speed = frequency * distance
        let ordinary = SpringAnimation(from: distance, to: 0, initialVelocity: speed, startTime: 0, config: config)
        let reversal = SpringAnimation(
            from: distance, to: 0, initialVelocity: speed, startTime: 0, config: config, navigation: .reversal
        )
        let ordinaryTurn = speed / (frequency * (frequency * distance + speed))

        XCTAssertEqual(reversal.value(at: 0), distance)
        XCTAssertEqual(reversal.velocity(at: 0), speed)
        XCTAssertLessThan(reversal.value(at: ordinaryTurn), ordinary.value(at: ordinaryTurn))
        XCTAssertLessThan(reversal.velocity(at: ordinaryTurn), 0)
        XCTAssertEqual(reversal.duration, ordinary.duration)
        XCTAssertEqual(reversal.value(at: ordinary.duration), 0)
        XCTAssertEqual(reversal.velocity(at: ordinary.duration), 0)
    }

    func testReversalVelocityTracksTheBrakedPositionInBothDirections() {
        let config = SpringConfig.niriHorizontalViewMovement
        let period = 1 / sqrt(config.stiffness)
        let step = period * cbrt(Double.ulpOfOne)
        for direction in [-1.0, 1.0] {
            let speed = direction / period
            let spring = SpringAnimation(
                from: direction, to: 0, initialVelocity: speed, startTime: 0, config: config, navigation: .reversal
            )
            let time = period / 2
            let slope = (spring.value(at: time + step) - spring.value(at: time - step)) / (2 * step)
            XCTAssertEqual(spring.velocity(at: time), slope, accuracy: abs(speed) * sqrt(Double.ulpOfOne))
        }
    }

    func testZeroDampingSettlesImmediately() {
        let animation = SpringAnimation(
            from: 10,
            to: 100,
            startTime: 0,
            config: SpringConfig(
                dampingRatio: 0,
                stiffness: 800,
                epsilon: 0.0001,
                velocityEpsilon: 0.01
            )
        )

        XCTAssertEqual(animation.value(at: 0), 100)
        XCTAssertEqual(animation.velocity(at: 0), 0)
        XCTAssertTrue(animation.isComplete(at: 0))
    }

    func testNonpositiveCompletionThresholdsSettleImmediately() {
        let animation = SpringAnimation(
            from: 10,
            to: 100,
            startTime: 0,
            config: SpringConfig(
                dampingRatio: 1,
                stiffness: 800,
                epsilon: 0,
                velocityEpsilon: 0
            )
        )

        XCTAssertEqual(animation.value(at: 0), 100)
        XCTAssertTrue(animation.isComplete(at: 0))
    }

    func testNonfiniteInputsAndTimeFailClosed() {
        let animation = SpringAnimation(
            from: .nan,
            to: .infinity,
            initialVelocity: .nan,
            startTime: .infinity,
            config: SpringConfig(
                dampingRatio: .nan,
                stiffness: .infinity,
                epsilon: .nan,
                velocityEpsilon: .infinity
            ),
            displayRefreshRate: .nan
        )

        XCTAssertTrue(animation.value(at: 0).isFinite)
        XCTAssertEqual(animation.velocity(at: 0), 0)
        XCTAssertTrue(animation.isComplete(at: 0))
        XCTAssertTrue(animation.isComplete(at: .nan))
    }

    func testNonfiniteRebaseEndsAnimationAtFiniteTarget() {
        let animation = SpringAnimation(from: 0, to: 100, startTime: 0)
        animation.offsetBy(.infinity)

        XCTAssertTrue(animation.value(at: 0).isFinite)
        XCTAssertTrue(animation.isComplete(at: 0))
    }
}
