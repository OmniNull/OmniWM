// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Synchronization

let multitouchUnclassifiedFingerId: Int32 = 0
let multitouchFingerIds: ClosedRange<Int32> = 1 ... 5
let multitouchPalmMajorAxisMillimeters: Float = 20
let multitouchTrackedPathCount: Int32 = 64

struct MultitouchPalmFilter: Equatable, Sendable {
    enum Classification {
        case finger
        case labelledPalm
        case oversizedPalm
    }

    enum Recovery {
        case pending
        case finger
        case restingPalm
    }

    private struct Paths: Equatable, Sendable {
        private var tracked: UInt64 = 0
        private var untracked: Set<Int32> = []

        mutating func insert(_ pathId: Int32) {
            if pathId >= 0, pathId < multitouchTrackedPathCount {
                tracked |= 1 << UInt64(pathId)
            } else {
                untracked.insert(pathId)
            }
        }

        func contains(_ pathId: Int32) -> Bool {
            if pathId >= 0, pathId < multitouchTrackedPathCount {
                return tracked & (1 << UInt64(pathId)) != 0
            }
            return untracked.contains(pathId)
        }

        mutating func formIntersection(_ other: Self) {
            tracked &= other.tracked
            if !untracked.isEmpty { untracked.formIntersection(other.untracked) }
        }

        mutating func removeAll() {
            tracked = 0
            untracked.removeAll(keepingCapacity: true)
        }
    }

    private struct MotionSample: Equatable, Sendable {
        let position: SIMD2<Float>
        let fingerCentre: SIMD2<Float>
    }

    private struct RecoveryAnchor: Equatable, Sendable {
        let pathId: Int32
        let fingerPaths: SIMD3<Int32>
        var recovery: MotionSample
        var resting: MotionSample
    }

    static let recoveryTravel: Float = 0.012
    private static let recoveryJitterTolerance: Float = 0.003
    private static let recoveryMotionTolerance: Float = 0.5
    private var generation: UInt = 0
    private var labelledPalms = Paths()
    private var oversizedPalms = Paths()
    private var recoveredFingers = Paths()
    private var framePaths = Paths()
    private var recoveryAnchor: RecoveryAnchor?

    mutating func beginFrame(generation: UInt) -> Bool {
        guard generation >= self.generation else { return false }
        if generation != self.generation {
            self = MultitouchPalmFilter()
            self.generation = generation
        }
        return true
    }

    mutating func classify(pathId: Int32, fingerId: Int32, majorAxis: Float) -> Classification {
        framePaths.insert(pathId)
        if majorAxis > multitouchPalmMajorAxisMillimeters {
            oversizedPalms.insert(pathId)
        }
        if oversizedPalms.contains(pathId) { return .oversizedPalm }
        if recoveredFingers.contains(pathId) { return .finger }
        if fingerId != multitouchUnclassifiedFingerId, !multitouchFingerIds.contains(fingerId) {
            labelledPalms.insert(pathId)
        }
        return labelledPalms.contains(pathId) ? .labelledPalm : .finger
    }

    mutating func recoverFinger(
        pathId: Int32, position: SIMD2<Float>, fingerPaths: SIMD3<Int32>, fingerCentre: SIMD2<Float>
    ) -> Recovery {
        guard position.x.isFinite, position.y.isFinite, fingerCentre.x.isFinite, fingerCentre.y.isFinite else {
            recoveryAnchor = nil
            return .pending
        }
        let lower = min(fingerPaths.x, fingerPaths.y)
        let upper = max(fingerPaths.x, fingerPaths.y)
        let paths = SIMD3(min(lower, fingerPaths.z), min(upper, max(lower, fingerPaths.z)), max(upper, fingerPaths.z))
        let sample = MotionSample(position: position, fingerCentre: fingerCentre)
        guard let anchor = recoveryAnchor, anchor.pathId == pathId, anchor.fingerPaths == paths else {
            recoveryAnchor = RecoveryAnchor(pathId: pathId, fingerPaths: paths, recovery: sample, resting: sample)
            return .pending
        }
        let fingerMotion = fingerCentre - anchor.recovery.fingerCentre
        let fingerTravelSquared = Self.squaredLength(fingerMotion)
        let error = position - anchor.recovery.position - fingerMotion
        let jitterSquared = Self.recoveryJitterTolerance * Self.recoveryJitterTolerance
        let travelSquared = Self.recoveryTravel * Self.recoveryTravel
        let toleratedErrorSquared = max(
            jitterSquared, fingerTravelSquared * Self.recoveryMotionTolerance * Self.recoveryMotionTolerance
        )
        if fingerTravelSquared.isFinite, Self.squaredLength(error) <= toleratedErrorSquared {
            if fingerTravelSquared >= travelSquared {
                recoveredFingers.insert(pathId)
                recoveryAnchor = nil
                return .finger
            }
        } else {
            recoveryAnchor?.recovery = sample
        }
        if Self.squaredLength(position - anchor.resting.position) > jitterSquared {
            recoveryAnchor?.resting = sample
            return .pending
        }
        let restingTravelSquared = Self.squaredLength(fingerCentre - anchor.resting.fingerCentre)
        return restingTravelSquared.isFinite && restingTravelSquared >= travelSquared ? .restingPalm : .pending
    }

    private static func squaredLength(_ vector: SIMD2<Float>) -> Float {
        vector.x * vector.x + vector.y * vector.y
    }

    mutating func clearRecoveryAnchor() {
        recoveryAnchor = nil
    }

    mutating func finishFrame() {
        labelledPalms.formIntersection(framePaths)
        oversizedPalms.formIntersection(framePaths)
        recoveredFingers.formIntersection(framePaths)
        framePaths.removeAll()
    }
}

struct MultitouchPalmFilters: Sendable {
    private static let shared = Mutex(MultitouchPalmFilters())
    private var filters = InlineArray<64, MultitouchPalmFilter>(repeating: MultitouchPalmFilter())

    static func capture(
        fingers: UnsafeMutableRawPointer?,
        count: Int32,
        timestamp: Double,
        token: MultitouchGestureSource.RegistrationToken
    ) -> MultitouchGestureSource.RawFrame {
        shared.withLock { filters in
            filters.buildRawFrame(fingers: fingers, count: count, timestamp: timestamp, token: token)
        }
    }

    mutating func buildRawFrame(
        fingers: UnsafeMutableRawPointer?,
        count: Int32,
        timestamp: Double,
        token: MultitouchGestureSource.RegistrationToken
    ) -> MultitouchGestureSource.RawFrame {
        guard token.slot >= 0, token.slot < filters.count else {
            var unattributed = MultitouchPalmFilter()
            return MultitouchGestureSource.buildRawFrame(
                fingers: fingers,
                count: count,
                timestamp: timestamp,
                palmFilter: &unattributed
            )
        }
        guard filters[token.slot].beginFrame(generation: token.generation) else {
            return MultitouchGestureSource.RawFrame(touches: [], timestamp: timestamp)
        }
        return MultitouchGestureSource.buildRawFrame(
            fingers: fingers,
            count: count,
            timestamp: timestamp,
            palmFilter: &filters[token.slot]
        )
    }
}
