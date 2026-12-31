// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class SpringAnimationTests: XCTestCase {
    func testInterruptedColumnMovePreservesSpeedAndKeepsTheReversalRate() throws {
        let config = SpringConfig.niriWindowMovement
        let frequency = sqrt(config.stiffness)
        let columnWidth: CGFloat = 1
        for displacement in [columnWidth, -columnWidth] {
            let column = NiriContainer()
            let clock = AnimationClock()
            let prior = SpringAnimation.UnitDecay(startTime: clock.now(), config: config, initialVelocity: -frequency)
            column.shift(by: columnWidth, orientation: .horizontal, timing: prior)
            column.animateMoveFrom(
                displacement: CGPoint(x: displacement, y: 0), clock: clock, config: config, animated: true
            )

            let move = try XCTUnwrap(column.moveAnimation)
            let interruption = move.animation.startTime
            let rate = prior.velocity(at: interruption)
            XCTAssertLessThan(rate, 0)
            XCTAssertEqual(move.fromOffset, displacement + columnWidth * prior.value(at: interruption))
            if displacement > 0 {
                XCTAssertEqual(move.speed(at: interruption), columnWidth * rate, accuracy: config.velocityEpsilon)
            } else {
                XCTAssertEqual(move.animation.velocity(at: interruption), rate, accuracy: config.velocityEpsilon)
            }
        }
    }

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
        let base = SpringConfig.niriHorizontalViewMovement
        for feel in MotionFeel.allCases {
            checkReversal(MotionSnapshot(animationsEnabled: true, animationFeel: feel).scaled(base))
        }
        checkReversal(SpringConfig(
            dampingRatio: 1 / MotionFeel.gentle.dampingScale, stiffness: base.stiffness, epsilon: base.epsilon
        ))
    }

    private func checkReversal(_ config: SpringConfig) {
        let period = 1 / (config.dampingRatio * sqrt(config.stiffness))
        let step = period * cbrt(Double.ulpOfOne)
        for direction in [-1.0, 1.0] {
            let speed = direction / period
            let forward = SpringAnimation(
                from: direction, to: 0, initialVelocity: speed, startTime: 0, config: config, navigation: .forward
            )
            let spring = SpringAnimation(
                from: direction, to: 0, initialVelocity: speed, startTime: 0, config: config, navigation: .reversal
            )
            XCTAssertEqual(spring.value(at: 0), direction)
            XCTAssertEqual(spring.velocity(at: 0), speed, accuracy: abs(speed) * sqrt(Double.ulpOfOne))
            let time = period / 2
            XCTAssertLessThan(direction * spring.value(at: time), direction * forward.value(at: time))
            XCTAssertLessThan(direction * spring.velocity(at: time), direction * forward.velocity(at: time))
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

    func testNoFeelEndsWithALargerStepThanTheOneBefore() {
        let way = 2560.0
        for feel in MotionFeel.allCases {
            let motion = MotionSnapshot(animationsEnabled: true, animationFeel: feel)
            for velocity in [0, way] {
                let spring = SpringAnimation(
                    from: 0, to: way, initialVelocity: velocity, startTime: 0,
                    config: motion.scaled(.niriHorizontalViewMovement)
                )
                for refreshRate in [60.0, 120, 144] {
                    let refresh = 1 / refreshRate
                    let last = spring.value(at: spring.duration - refresh)
                    let previous = spring.value(at: spring.duration - 2 * refresh)
                    XCTAssertLessThanOrEqual(abs(way - last), abs(last - previous), "\(feel) \(refreshRate)")
                }
            }
        }
    }

    func testVelocityStaysTheSlopeOfThePositionUntilTheEnd() {
        let config = SpringConfig.niriHorizontalViewMovement
        let period = 1 / (config.dampingRatio * sqrt(config.stiffness))
        let step = period * cbrt(Double.ulpOfOne)
        let spring = SpringAnimation(from: 1, to: 0, startTime: 0, config: config)
        for time in [period / 2, spring.duration / 2, spring.duration - period, spring.duration - 2 * step] {
            let slope = (spring.value(at: time + step) - spring.value(at: time - step)) / (2 * step)
            XCTAssertEqual(spring.velocity(at: time), slope, accuracy: sqrt(Double.ulpOfOne) / period)
        }
    }

    func testUnitDecayReachesItsEndWithoutAJump() {
        let decay = SpringAnimation.UnitDecay(startTime: 0, config: .default)
        let refresh = 1 / 144.0
        let last = decay.value(at: decay.duration - refresh)
        XCTAssertLessThanOrEqual(last, decay.value(at: decay.duration - 2 * refresh) - last)
    }
}
