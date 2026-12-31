// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct TapFilterSnapshot: Sendable {
    struct Capture: Equatable, Sendable {
        let button: MouseEventHandler.MouseButton
        let isMove: Bool

        static let left = Self(button: .left, isMove: false)
        static let leftMove = Self(button: .left, isMove: true)
        static let right = Self(button: .right, isMove: false)
    }

    struct LeftPress: Sendable {
        let move: CGEventFlags
        let armedAt: CGPoint?

        init?(move: CGEventFlags, armedAt: CGPoint?) {
            guard !move.isEmpty || armedAt != nil else { return nil }
            self.move = move
            self.armedAt = armedAt
        }
    }

    var activeCapture: Capture?
    var ownsRightResizePress = false
    var capturesNativeResizeBaseline = false
    var claimedOtherButtonMask: UInt32 = 0
    var scrollModifier: CGEventFlags = []
    var rightResizeModifier: CGEventFlags = []
    var minGestureFingers: Int = 3
    var scriptGeometryGeneration: UInt64 = 0
    private(set) var leftPress: LeftPress?
    var isInputSuppressed = false
    var gestureActiveOrLatched = false
    var claimsCoasting = false

    mutating func publishCapture(_ button: MouseEventHandler.MouseButton?) {
        guard activeCapture != .leftMove else { return }
        activeCapture = switch button {
        case .left: .left
        case .right: .right
        case nil: nil
        }
    }

    var fusionDoubleClickArmedAt: CGPoint? {
        get { leftPress?.armedAt }
        set { leftPress = LeftPress(move: leftMoveModifier, armedAt: newValue) }
    }

    var leftMoveModifier: CGEventFlags {
        get { leftPress?.move ?? [] }
        set { leftPress = LeftPress(move: newValue, armedAt: fusionDoubleClickArmedAt) }
    }
}
