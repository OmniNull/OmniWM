// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

final class DecelerationAnimation {
    static let decelerationRate = 0.997
    static let decayRate = 1000.0 * log(decelerationRate)

    private(set) var from: Double
    private let initialVelocity: Double
    private let startTime: TimeInterval
    private(set) var latestTickTime: TimeInterval
    private var duration: TimeInterval

    init(
        from: Double,
        velocity: Double,
        startTime: TimeInterval,
        velocityEpsilon: Double = 1.0
    ) {
        let inputsAreValid = from.isFinite
            && velocity.isFinite
            && startTime.isFinite
            && velocityEpsilon.isFinite
            && velocityEpsilon > 0
        self.from = from.isFinite ? from : 0
        self.startTime = startTime.isFinite ? startTime : 0
        latestTickTime = self.startTime
        let duration = inputsAreValid && abs(velocity) > velocityEpsilon
            ? log(velocityEpsilon / abs(velocity)) / Self.decayRate
            : 0
        let valid = inputsAreValid && duration.isFinite && (from - velocity / Self.decayRate).isFinite
        initialVelocity = valid ? velocity : 0
        self.duration = valid ? duration : 0
    }

    var restingOffset: Double {
        from - initialVelocity / Self.decayRate
    }

    func value(at time: TimeInterval) -> Double {
        guard time.isFinite else { return restingOffset }
        let elapsed = max(0, time - startTime)
        if elapsed >= duration { return restingOffset }
        return from + initialVelocity * (exp(Self.decayRate * elapsed) - 1) / Self.decayRate
    }

    func velocity(at time: TimeInterval) -> Double {
        guard time.isFinite else { return 0 }
        let elapsed = max(0, time - startTime)
        if elapsed >= duration { return 0 }
        return initialVelocity * exp(Self.decayRate * elapsed)
    }

    func isComplete(at time: TimeInterval) -> Bool {
        guard time.isFinite else { return true }
        return time - startTime >= duration
    }

    func advanceTick(to time: TimeInterval) {
        latestTickTime = max(latestTickTime, time)
    }

    func offsetBy(_ delta: Double) {
        let origin = from + delta
        guard origin.isFinite, (origin - initialVelocity / Self.decayRate).isFinite else {
            duration = 0
            return
        }
        from = origin
    }
}
