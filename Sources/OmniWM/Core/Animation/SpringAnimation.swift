// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SpringConfig: Equatable {
    let dampingRatio: Double
    let stiffness: Double
    let epsilon: Double
    let velocityEpsilon: Double

    init(
        dampingRatio: Double,
        stiffness: Double,
        epsilon: Double,
        velocityEpsilon: Double = 0.01
    ) {
        self.dampingRatio = dampingRatio.isFinite ? max(0, dampingRatio) : dampingRatio
        self.stiffness = stiffness.isFinite ? max(0, stiffness) : stiffness
        self.epsilon = epsilon.isFinite ? max(0, epsilon) : epsilon
        self.velocityEpsilon = velocityEpsilon.isFinite ? max(0, velocityEpsilon) : velocityEpsilon
    }

    init(
        response: Double,
        dampingFraction: Double,
        blendDuration: Double = 0.0,
        epsilon: Double = 0.5,
        velocityEpsilon: Double = 10.0
    ) {
        let response = max(0.001, response)
        let dampingRatio = max(0, dampingFraction)
        let beta = -log(max(epsilon, 0.0001)) / response
        self.init(
            dampingRatio: dampingRatio,
            stiffness: pow(beta / max(dampingRatio, Double.ulpOfOne), 2),
            epsilon: epsilon,
            velocityEpsilon: velocityEpsilon
        )
    }

    static let niriHorizontalViewMovement = SpringConfig(
        dampingRatio: 1.0,
        stiffness: 800.0,
        epsilon: 0.0001,
        velocityEpsilon: 0.01
    )

    static let niriWindowMovement = SpringConfig(
        dampingRatio: 1.0,
        stiffness: 800.0,
        epsilon: 0.0001,
        velocityEpsilon: 0.01
    )

    static let niriWindowResize = SpringConfig(
        dampingRatio: 1.0,
        stiffness: 800.0,
        epsilon: 0.0001,
        velocityEpsilon: 0.01
    )

    static let snappy = SpringConfig.niriHorizontalViewMovement
    static let balanced = SpringConfig.niriWindowMovement
    static let `default` = SpringConfig.snappy

    func with(epsilon: Double, velocityEpsilon: Double) -> SpringConfig {
        return SpringConfig(
            dampingRatio: dampingRatio,
            stiffness: stiffness,
            epsilon: epsilon,
            velocityEpsilon: velocityEpsilon
        )
    }

    var isFiniteAndConvergent: Bool {
        dampingRatio.isFinite
            && dampingRatio > 0
            && stiffness.isFinite
            && stiffness > 0
            && epsilon.isFinite
            && epsilon > 0
            && velocityEpsilon.isFinite
            && velocityEpsilon > 0
    }
}

final class SpringAnimation {
    private(set) var from: Double
    private(set) var target: Double
    private let initialVelocity: Double
    let startTime: TimeInterval
    let config: SpringConfig
    private(set) var latestTickTime: TimeInterval

    enum Navigation {
        case none
        case forward
        case reversal
    }

    let navigation: Navigation
    private var brakesReversal: Bool {
        navigation == .reversal
    }

    private(set) var duration: TimeInterval
    private let endCorrection: EndCorrection

    init(
        from: Double,
        to: Double,
        initialVelocity: Double = 0,
        startTime: TimeInterval,
        config: SpringConfig = .default,
        displayRefreshRate: Double = 60.0,
        navigation: Navigation = .none
    ) {
        let finiteFrom = from.isFinite ? from : (to.isFinite ? to : 0)
        let finiteTarget = to.isFinite ? to : finiteFrom
        let inputsAreFinite = from.isFinite
            && to.isFinite
            && initialVelocity.isFinite
            && startTime.isFinite
            && displayRefreshRate.isFinite
            && displayRefreshRate > 0

        self.from = finiteFrom
        target = finiteTarget
        self.startTime = startTime.isFinite ? startTime : 0
        latestTickTime = self.startTime
        self.initialVelocity = initialVelocity.isFinite ? initialVelocity : 0

        self.config = config
        self.navigation = navigation
        let duration = inputsAreFinite && config.isFiniteAndConvergent
            ? Self.duration(
                from: finiteFrom,
                target: finiteTarget,
                initialVelocity: initialVelocity,
                config: config
            )
            : 0
        self.duration = duration
        endCorrection = EndCorrection(
            duration: duration, displacement: finiteFrom - finiteTarget, initialVelocity: self.initialVelocity,
            config: config, brakesReversal: navigation == .reversal
        )
    }

    func value(at time: TimeInterval) -> Double {
        guard time.isFinite else { return target }
        let elapsed = max(0, time - startTime)
        if elapsed >= duration {
            return target
        }

        let value = Self.oscillate(
            elapsed,
            from: from,
            target: target,
            initialVelocity: initialVelocity,
            config: config,
            brakesReversal: brakesReversal
        )
        return Self.bounded(value - endCorrection.position(at: elapsed), from: from, target: target)
    }

    private static func bounded(_ value: Double, from: Double, target: Double) -> Double {
        guard value.isFinite else { return target }
        let range = (target - from) * 10.0
        let fromLimit = from - range
        let targetLimit = target + range

        if from <= target {
            return value.clamped(to: fromLimit ... targetLimit)
        } else {
            return value.clamped(to: targetLimit ... fromLimit)
        }
    }

    func advanceTick(to time: TimeInterval) {
        latestTickTime = max(latestTickTime, time)
    }

    func isComplete(at time: TimeInterval) -> Bool {
        guard time.isFinite else { return true }
        return max(0, time - startTime) >= duration
    }

    func velocity(at time: TimeInterval) -> Double {
        guard time.isFinite else { return 0 }
        let elapsed = max(0, time - startTime)
        if elapsed >= duration {
            return 0
        }

        let velocity = Self.velocity(
            after: elapsed, displacement: from - target, initialVelocity: initialVelocity,
            config: config, brakesReversal: brakesReversal
        ) - endCorrection.velocity(at: elapsed)
        return velocity.isFinite ? velocity : 0
    }

    func offsetBy(_ delta: Double) {
        guard delta.isFinite,
              (from + delta).isFinite,
              (target + delta).isFinite
        else {
            duration = 0
            return
        }
        from += delta
        target += delta
        duration = from.isFinite && target.isFinite && config.isFiniteAndConvergent
            ? Self.duration(
                from: from,
                target: target,
                initialVelocity: initialVelocity,
                config: config
            )
            : 0
    }

    private static func params(_ config: SpringConfig) -> (beta: Double, omega0: Double) {
        let mass = 1.0
        let criticalDamping = 2.0 * sqrt(mass * config.stiffness)
        let damping = config.dampingRatio * criticalDamping
        return (
            beta: damping / (2.0 * mass),
            omega0: sqrt(config.stiffness / mass)
        )
    }

    private static func oscillate(
        _ elapsed: TimeInterval,
        from: Double,
        target: Double,
        initialVelocity: Double,
        config: SpringConfig,
        brakesReversal: Bool = false
    ) -> Double {
        let (beta, omega0) = params(config)
        let x0 = from - target
        let envelope = exp(-beta * elapsed)
        let betaX0PlusV0 = beta * x0 + initialVelocity

        let position: Double
        if abs(beta - omega0) <= Double(Float.ulpOfOne) {
            position = target + envelope * (x0 + betaX0PlusV0 * elapsed)
        } else if beta < omega0 {
            let omega1 = sqrt(omega0 * omega0 - beta * beta)
            position = target + envelope * (
                x0 * cos(omega1 * elapsed) + (betaX0PlusV0 / omega1) * sin(omega1 * elapsed)
            )
        } else {
            let omega2 = sqrt(beta * beta - omega0 * omega0)
            position = target + envelope * (
                x0 * cosh(omega2 * elapsed) + (betaX0PlusV0 / omega2) * sinh(omega2 * elapsed)
            )
        }
        guard brakesReversal else { return position }
        let phase = beta * elapsed * envelope
        return position - 0.5 * initialVelocity * elapsed * envelope * phase * phase
    }

    private static func velocity(
        after elapsed: TimeInterval,
        displacement x0: Double,
        initialVelocity: Double,
        config: SpringConfig,
        brakesReversal: Bool = false
    ) -> Double {
        let (beta, omega0) = params(config)
        let envelope = exp(-beta * elapsed)
        let betaX0PlusV0 = beta * x0 + initialVelocity

        let speed: Double
        if abs(beta - omega0) <= Double(Float.ulpOfOne) {
            let oscillation = x0 + betaX0PlusV0 * elapsed
            speed = envelope * (betaX0PlusV0 - beta * oscillation)
        } else if beta < omega0 {
            let omega1 = sqrt(omega0 * omega0 - beta * beta)
            let velocityCoefficient = betaX0PlusV0 / omega1
            let oscillation = x0 * cos(omega1 * elapsed) + velocityCoefficient * sin(omega1 * elapsed)
            let oscillationDerivative = -x0 * omega1 * sin(omega1 * elapsed) + velocityCoefficient * omega1 *
                cos(omega1 * elapsed)
            speed = envelope * (oscillationDerivative - beta * oscillation)
        } else {
            let omega2 = sqrt(beta * beta - omega0 * omega0)
            let velocityCoefficient = betaX0PlusV0 / omega2
            let oscillation = x0 * cosh(omega2 * elapsed) + velocityCoefficient * sinh(omega2 * elapsed)
            let oscillationDerivative = x0 * omega2 * sinh(omega2 * elapsed) + velocityCoefficient * omega2 *
                cosh(omega2 * elapsed)
            speed = envelope * (oscillationDerivative - beta * oscillation)
        }
        guard brakesReversal else { return speed }
        let phase = beta * elapsed * envelope
        return speed - 1.5 * initialVelocity * envelope * (1 - beta * elapsed) * phase * phase
    }

    private static func duration(
        from: Double,
        target: Double,
        initialVelocity: Double,
        config: SpringConfig
    ) -> TimeInterval {
        let (beta, omega0) = params(config)

        if !beta.isFinite || !omega0.isFinite || beta.magnitude <= Double.ulpOfOne || beta < 0 {
            return 0
        }

        if abs(target - from) <= Double.ulpOfOne {
            return 0
        }

        let epsilon = max(config.epsilon, Double.leastNonzeroMagnitude)
        let estimate = -log(epsilon) / beta
        guard estimate.isFinite, estimate >= 0 else { return 0 }

        if abs(beta - omega0) <= Double(Float.ulpOfOne) || beta < omega0 {
            return estimate
        }

        return overdampedDuration(
            from: from,
            target: target,
            initialVelocity: initialVelocity,
            config: config,
            estimate: estimate
        )
    }

    private static func overdampedDuration(
        from: Double,
        target: Double,
        initialVelocity: Double,
        config: SpringConfig,
        estimate: TimeInterval
    ) -> TimeInterval {
        let delta: Double = 0.001
        var x0 = estimate
        var y0 = oscillate(x0, from: from, target: target, initialVelocity: initialVelocity, config: config)
        var slope = (
            oscillate(x0 + delta, from: from, target: target, initialVelocity: initialVelocity, config: config) - y0
        ) / delta

        guard slope.isFinite, abs(slope) > Double.ulpOfOne else {
            return x0
        }

        var x1 = (target - y0 + slope * x0) / slope
        guard x1.isFinite else { return 0 }
        var y1 = oscillate(x1, from: from, target: target, initialVelocity: initialVelocity, config: config)

        var iterations = 0
        while abs(target - y1) > config.epsilon {
            if iterations > 1000 {
                return 0
            }

            x0 = x1
            y0 = y1
            slope = (
                oscillate(x0 + delta, from: from, target: target, initialVelocity: initialVelocity, config: config) - y0
            ) / delta

            guard slope.isFinite, abs(slope) > Double.ulpOfOne else {
                return x0
            }

            x1 = (target - y0 + slope * x0) / slope
            guard x1.isFinite else { return 0 }
            y1 = oscillate(x1, from: from, target: target, initialVelocity: initialVelocity, config: config)

            if !y1.isFinite {
                return 0
            }

            iterations += 1
        }

        return max(0, x1)
    }
}

extension SpringAnimation {
    struct EndCorrection {
        private let curvature: Double

        fileprivate init(
            duration: TimeInterval, displacement: Double, initialVelocity: Double, config: SpringConfig,
            brakesReversal: Bool = false
        ) {
            guard duration > 0 else {
                curvature = 0
                return
            }
            let leftover = SpringAnimation.oscillate(
                duration, from: displacement, target: 0, initialVelocity: initialVelocity, config: config,
                brakesReversal: brakesReversal
            )
            let curvature = leftover / (duration * duration)
            self.curvature = curvature.isFinite ? curvature : 0
        }

        fileprivate func position(at elapsed: TimeInterval) -> Double {
            curvature * elapsed * elapsed
        }

        fileprivate func velocity(at elapsed: TimeInterval) -> Double {
            2 * curvature * elapsed
        }
    }

    struct UnitDecay {
        let startTime: TimeInterval
        let duration: TimeInterval
        private let initialVelocity: Double
        private let config: SpringConfig
        private let endCorrection: EndCorrection

        init(startTime: TimeInterval, config: SpringConfig, initialVelocity: Double = 0) {
            self.startTime = startTime
            self.config = config
            self.initialVelocity = initialVelocity
            duration = SpringAnimation.duration(
                from: 1, target: 0, initialVelocity: initialVelocity, config: config
            )
            endCorrection = EndCorrection(
                duration: duration, displacement: 1, initialVelocity: initialVelocity, config: config
            )
        }

        init(_ spring: SpringAnimation) {
            startTime = spring.startTime
            duration = spring.duration
            initialVelocity = spring.initialVelocity
            config = spring.config
            endCorrection = EndCorrection(
                duration: duration, displacement: 1, initialVelocity: initialVelocity, config: config
            )
        }

        func isComplete(at time: TimeInterval) -> Bool {
            !time.isFinite || time >= startTime + duration
        }

        func velocity(at time: TimeInterval) -> Double {
            guard !isComplete(at: time) else { return 0 }
            let elapsed = max(0, time - startTime)
            let velocity = SpringAnimation.velocity(
                after: elapsed, displacement: 1, initialVelocity: initialVelocity, config: config
            ) - endCorrection.velocity(at: elapsed)
            return velocity.isFinite ? velocity : 0
        }

        func value(at time: TimeInterval) -> CGFloat {
            guard !isComplete(at: time) else { return 0 }
            guard time > startTime else { return 1 }
            let elapsed = time - startTime
            let value = SpringAnimation.oscillate(
                elapsed, from: 1, target: 0, initialVelocity: initialVelocity, config: config
            ) - endCorrection.position(at: elapsed)
            return SpringAnimation.bounded(value, from: 1, target: 0)
        }

        func remaining(at time: TimeInterval) -> CGFloat {
            value(at: time).clamped(to: 0 ... 1)
        }
    }
}
