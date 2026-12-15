// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct AXAppliedFrameHistory: ~Copyable {
    private struct Reversion {
        let target: CGRect
        let observed: CGRect
        let count: Int
    }

    static let requiredReversionCount = 3

    private var frames: [Int: AXAppliedFrameState] = [:]
    private var reversions: [Int: Reversion] = [:]

    var keys: Dictionary<Int, AXAppliedFrameState>.Keys {
        frames.keys
    }

    subscript(windowId: Int) -> AXAppliedFrameState? {
        get {
            guard let state = frames[windowId], !state.isParked else { return nil }
            return state
        }
        set { frames[windowId] = newValue }
    }

    func verifiedSize(for windowId: Int) -> CGSize? {
        frames[windowId]?.verifiedSize
    }

    mutating func suppressFrameWrite(for windowId: Int, preservingVerifiedSize: Bool) {
        guard preservingVerifiedSize, let state = frames[windowId], state.verifiedSize != nil else {
            removeValue(forKey: windowId)
            return
        }
        reversions.removeValue(forKey: windowId)
        frames[windowId] = AXAppliedFrameState(
            frame: state.frame, verifiedComponents: .size, target: nil, isParked: true
        )
    }

    mutating func removeValue(forKey windowId: Int) {
        frames.removeValue(forKey: windowId)
        reversions.removeValue(forKey: windowId)
    }

    mutating func removeAll(keepingCapacity: Bool) {
        frames.removeAll(keepingCapacity: keepingCapacity)
        reversions.removeAll(keepingCapacity: keepingCapacity)
    }

    mutating func rekey(from oldWindowId: Int, to newWindowId: Int) {
        reversions.removeValue(forKey: oldWindowId)
        clearReversion(for: newWindowId)
        if let state = frames.removeValue(forKey: oldWindowId), !state.isParked {
            frames[newWindowId] = state.clearingPostConfirmationReversion()
        }
    }

    mutating func adopt(_ frame: CGRect, for windowId: Int) {
        reversions.removeValue(forKey: windowId)
        frames[windowId] = AXAppliedFrameState(frame: frame, verifiedComponents: .all, target: nil)
    }

    mutating func prepareTarget(_ target: borrowing AXFrameApplicationTarget) -> AXAppliedFrameState? {
        let windowId = target.windowId
        let allowsReversion = target.allowsPostConfirmationReversion
        let targetFrame = target.frame
        if let reversion = reversions[windowId],
           !allowsReversion || !Self.matchesReversionTarget(targetFrame, first: reversion.target)
        {
            reversions.removeValue(forKey: windowId)
        }
        guard let state = self[windowId] else { return nil }
        if case let .repeatedReversion(settledTarget) = state.target,
           !allowsReversion || settledTarget != targetFrame
        {
            let cleared = state.clearingPostConfirmationReversion()
            frames[windowId] = cleared
            return cleared
        }
        return state
    }

    mutating func confirm(_ result: borrowing AXFrameApplyResult, frame: CGRect, allowsReversion: Bool) {
        let id = result.windowId
        let target: AXAppliedFrameState.Target? = if allowsReversion,
                                                     result.didAttemptWrite,
                                                     result.writeResult.components == .all,
                                                     result.writeResult.observedFrame != nil,
                                                     result.writeResult.isVerifiedSuccess,
                                                     axFrameMatches(frame, target: result.targetFrame, components: .all)
        {
            .confirmedWrite(result.targetFrame)
        } else {
            nil
        }
        if target == nil { reversions.removeValue(forKey: id) }
        frames[id] = AXAppliedFrameState.accepting(
            frame, writeResult: result.writeResult, priorState: frames[id], target: target
        )
    }

    @inline(__always)
    borrowing func disposition(for windowId: Int, observedFrame: CGRect) -> AXFrameObservationDisposition {
        guard let applied = frames[windowId] else { return .external }
        if applied.isParked {
            return observedFrame.size
                .isWithinFrameTolerance(of: applied.frame.size) ? .external : .invalidatesAppliedFrame
        }
        return AXFrameObservationDisposition
            .matches(observedFrame, applied.frame) ? .matchesOwnFrame : .invalidatesAppliedFrame
    }

    mutating func shouldSuppressRelayout(
        for windowId: Int, observedFrame: CGRect?
    ) -> Bool {
        guard let applied = frames[windowId] else {
            discardReversionOnExternalChange(for: windowId, observedFrame: observedFrame)
            return false
        }
        if applied.isParked {
            if observedFrame?.size.isWithinFrameTolerance(of: applied.frame.size) != true {
                removeValue(forKey: windowId)
            }
            return false
        }
        guard let observedFrame else {
            if applied.didConvergeAfterWriteFailure { frames.removeValue(forKey: windowId) }
            return false
        }
        if AXFrameObservationDisposition.matches(observedFrame, applied.frame) { return true }
        if case let .confirmedWrite(target) = applied.target,
           Self.matchesReversionShape(confirmed: applied.frame, observed: observedFrame)
        {
            return recordReversion(for: windowId, target: target, observed: observedFrame)
        }
        removeValue(forKey: windowId)
        return false
    }

    mutating func clearReversion(for windowId: Int) {
        reversions.removeValue(forKey: windowId)
        guard let applied = frames[windowId] else { return }
        switch applied.target {
        case .confirmedWrite,
             .repeatedReversion:
            frames[windowId] = applied.clearingPostConfirmationReversion()
        case .converged,
             nil:
            break
        }
    }

    mutating func clearAllReversions() {
        reversions.removeAll(keepingCapacity: true)
        var index = frames.startIndex
        while index != frames.endIndex {
            frames.values[index] = frames.values[index].clearingPostConfirmationReversion()
            frames.formIndex(after: &index)
        }
    }

    private mutating func recordReversion(for windowId: Int, target: CGRect, observed: CGRect) -> Bool {
        let reversion: Reversion = if let prior = reversions[windowId],
                                      Self.matchesReversionTarget(target, first: prior.target),
                                      Self.matchesRevertedFrame(observed, first: prior.observed)
        {
            .init(target: prior.target, observed: prior.observed, count: prior.count + 1)
        } else {
            .init(target: target, observed: observed, count: 1)
        }
        if reversion.count == Self.requiredReversionCount {
            reversions.removeValue(forKey: windowId)
            frames[windowId] = AXAppliedFrameState(
                frame: observed, verifiedComponents: .all, target: .repeatedReversion(target)
            )
            return true
        }
        reversions[windowId] = reversion
        frames.removeValue(forKey: windowId)
        return false
    }

    private mutating func discardReversionOnExternalChange(for windowId: Int, observedFrame: CGRect?) {
        guard let observedFrame, let prior = reversions[windowId],
              !Self.matchesRevertedFrame(observedFrame, first: prior.observed)
        else { return }
        reversions.removeValue(forKey: windowId)
    }

    private static func matchesReversionTarget(_ target: CGRect, first: CGRect) -> Bool {
        target.origin.x == first.origin.x && target.size == first.size
            && abs(target.origin.y - first.origin.y) <= FrameTolerance.frameWrite
    }

    private static func matchesRevertedFrame(_ observed: CGRect, first: CGRect) -> Bool {
        let tolerance = FrameTolerance.frameWrite
        return abs(observed.minX - first.minX) < tolerance
            && abs(observed.minY - first.minY) <= tolerance
            && abs(observed.width - first.width) < tolerance
            && abs(observed.height - first.height) < tolerance
    }

    private static func matchesReversionShape(confirmed: CGRect, observed: CGRect) -> Bool {
        let tolerance = FrameTolerance.frameWrite
        return observed.size.hasFinitePositiveDimensions()
            && confirmed.height - observed.height >= tolerance
            && abs(observed.minX - confirmed.minX) < tolerance
            && abs(observed.minY - confirmed.minY) < tolerance
    }
}
