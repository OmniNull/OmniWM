// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

enum MotionFeel: String, CaseIterable, Codable, Sendable {
    case gentle, balanced, lively, snappy, crisp

    var stiffnessScale: Double {
        switch self {
        case .gentle: Self.scale(response: 0.28)
        case .balanced,
             .lively: 1
        case .snappy: Self.scale(response: 0.15)
        case .crisp: 2500 / SpringConfig.balanced.stiffness
        }
    }

    var dampingScale: Double {
        switch self {
        case .gentle: 0.85
        case .lively,
             .snappy: 0.9
        case .balanced,
             .crisp: 1
        }
    }

    private static func scale(response: Double) -> Double {
        let frequency = 2 * Double.pi / response
        return frequency * frequency / SpringConfig.balanced.stiffness
    }
}

enum AnimationSpeed {
    static let range = 0.25 ... 4.0

    static func normalized(_ value: Double) -> Double {
        value.isFinite ? value.clamped(to: range) : 1
    }
}

enum FocusBorderFadeDuration {
    static let range = 0.1 ... 1.0
    static let defaultValue = 0.12

    static func normalized(_ value: Double) -> Double {
        value.isFinite ? value.clamped(to: range) : defaultValue
    }
}

struct MotionSnapshot: Equatable, Sendable {
    let animationSpeed: Double
    let animationsEnabled: Bool
    let animationFeel: MotionFeel

    init(animationsEnabled: Bool, animationSpeed: Double = 1, animationFeel: MotionFeel = .balanced) {
        self.animationsEnabled = animationsEnabled
        self.animationSpeed = AnimationSpeed.normalized(animationSpeed)
        self.animationFeel = animationFeel
    }

    static let enabled = MotionSnapshot(animationsEnabled: true)
    static let disabled = MotionSnapshot(animationsEnabled: false)

    func scaled(_ config: SpringConfig) -> SpringConfig {
        guard animationFeel != .balanced || animationSpeed != 1 else { return config }
        return SpringConfig(
            dampingRatio: config.dampingRatio * animationFeel.dampingScale,
            stiffness: config.stiffness * animationFeel.stiffnessScale * animationSpeed * animationSpeed,
            epsilon: config.epsilon,
            velocityEpsilon: config.velocityEpsilon
        )
    }

    func scaled(_ config: CubicConfig) -> CubicConfig {
        let speed = animationSpeed * animationFeel.stiffnessScale.squareRoot()
        guard speed != 1 else { return config }
        return CubicConfig(
            duration: config.duration / speed,
            controlPoint1: config.controlPoint1,
            controlPoint2: config.controlPoint2
        )
    }
}

@MainActor @Observable
final class MotionPolicy {
    var userAnimationsEnabled: Bool {
        didSet { if oldValue != userAnimationsEnabled { onAnimationsEnabledChange() } }
    }

    var systemReducesMotion = false {
        didSet { if oldValue != systemReducesMotion { onAnimationsEnabledChange() } }
    }

    @ObservationIgnored var onAnimationsEnabledChange: @MainActor () -> Void = {}
    var animationFeel: MotionFeel
    var animationSpeed: Double {
        didSet {
            let normalized = AnimationSpeed.normalized(animationSpeed)
            if animationSpeed != normalized {
                animationSpeed = normalized
            }
        }
    }

    var animationsEnabled: Bool {
        get { userAnimationsEnabled && !systemReducesMotion }
        set { userAnimationsEnabled = newValue }
    }

    init(animationsEnabled: Bool = true, animationSpeed: Double = 1, animationFeel: MotionFeel = .balanced) {
        userAnimationsEnabled = animationsEnabled
        self.animationSpeed = AnimationSpeed.normalized(animationSpeed)
        self.animationFeel = animationFeel
    }

    convenience init(settings: SettingsStore) {
        self.init(
            animationsEnabled: settings.animationsEnabled,
            animationSpeed: settings.animationSpeed,
            animationFeel: settings.animationFeel
        )
    }

    func snapshot() -> MotionSnapshot {
        MotionSnapshot(
            animationsEnabled: animationsEnabled,
            animationSpeed: animationSpeed,
            animationFeel: _animationFeel
        )
    }

    func interfaceSnapshot() -> MotionSnapshot {
        MotionSnapshot(animationsEnabled: animationsEnabled, animationSpeed: animationSpeed)
    }
}
