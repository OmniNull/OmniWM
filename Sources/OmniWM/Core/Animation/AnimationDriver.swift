// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import QuartzCore

@MainActor
final class AnimationDriver {
    nonisolated static let gestureWorkingAreaMovement: Double = 1200.0

    private var motions: [WorkspaceDescriptor.ID: ViewportMotion] = [:]
    private var nextGestureSessionID: UInt64 = 1
    static let gestureLivenessInterval: TimeInterval = 1
    var gestureLivenessNow: @MainActor () -> TimeInterval = { CACurrentMediaTime() }

    func hasMotion(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        motions[workspaceId] != nil
    }

    func navigationSpring(in workspaceId: WorkspaceDescriptor.ID) -> SpringAnimation.Navigation {
        if case let .spring(spring) = motions[workspaceId] { return spring.navigation }
        return .none
    }

    func hasGesture(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        if case .gesture = motions[workspaceId] { return true }
        return false
    }

    @inline(__always)
    func hasInteractiveViewportMotion(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        switch motions[workspaceId] {
        case .gesture,
             .edgeScroll: true
        default: false
        }
    }

    func hasEdgeScroll(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        edgeScroll(in: workspaceId) != nil
    }

    func edgeScroll(in workspaceId: WorkspaceDescriptor.ID) -> EdgeScrollAnimation? {
        guard case let .edgeScroll(animation) = motions[workspaceId] else { return nil }
        return animation
    }

    func trackpadGestureActive(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        if case let .gesture(gesture) = motions[workspaceId] { return gesture.isTrackpad }
        return false
    }

    func deferTrackpadLayout(in workspaceId: WorkspaceDescriptor.ID, sessionID: GestureSessionID) {
        guard case let .gesture(gesture) = motions[workspaceId], gesture.sessionID == sessionID else { return }
        gesture.needsLayout = true
    }

    func liveViewOffset(
        in workspaceId: WorkspaceDescriptor.ID,
        semanticOffset: CGFloat,
        at time: TimeInterval = CACurrentMediaTime()
    ) -> CGFloat? {
        renderOffsets(in: workspaceId, semanticOffset: semanticOffset, at: time).liveOffset
    }

    func renderOffsets(
        in workspaceId: WorkspaceDescriptor.ID,
        semanticOffset: CGFloat,
        at time: TimeInterval
    ) -> (liveOffset: CGFloat?, settledVisibilityOffset: CGFloat?) {
        switch motions[workspaceId] {
        case let .gesture(gesture):
            (semanticOffset + CGFloat(gesture.relativeOffset), nil)
        case let .spring(animation):
            (CGFloat(animation.value(at: time)), semanticOffset)
        case let .deceleration(animation):
            (CGFloat(animation.value(at: time)), semanticOffset)
        case let .edgeScroll(animation):
            (CGFloat(animation.value(at: time)), semanticOffset)
        case nil:
            (nil, nil)
        }
    }

    func settledVisibilityOffset(
        in workspaceId: WorkspaceDescriptor.ID,
        semanticOffset: CGFloat
    ) -> CGFloat? {
        switch motions[workspaceId] {
        case .spring,
             .deceleration,
             .edgeScroll:
            semanticOffset
        case .gesture,
             nil:
            nil
        }
    }

    func plannedRenderOffset(
        in workspaceId: WorkspaceDescriptor.ID,
        localState: ViewportState,
        storeOffset: CGFloat,
        at time: TimeInterval = CACurrentMediaTime()
    ) -> CGFloat {
        plannedRenderSample(in: workspaceId, localState: localState, storeOffset: storeOffset, at: time).offset
    }

    func plannedRenderSample(
        in workspaceId: WorkspaceDescriptor.ID,
        localState: ViewportState,
        storeOffset: CGFloat,
        at time: TimeInterval
    ) -> (offset: CGFloat, time: TimeInterval) {
        let transition = localState.offsetTransition
        switch transition.kind {
        case .spring,
             .navigationSpring,
             .deceleration,
             .edgeScroll:
            let base = liveViewOffset(in: workspaceId, semanticOffset: storeOffset, at: time) ?? storeOffset
            return (base + transition.rebaseDelta, time)
        case .jump:
            return (localState.viewOffset, time)
        case nil:
            switch motions[workspaceId] {
            case let .gesture(gesture):
                return (localState.viewOffset + CGFloat(gesture.relativeOffset), time)
            case let .spring(animation):
                let sampleTime = max(time, animation.latestTickTime)
                return (CGFloat(animation.value(at: sampleTime)) + transition.rebaseDelta, sampleTime)
            case let .deceleration(animation):
                let sampleTime = max(time, animation.latestTickTime)
                return (CGFloat(animation.value(at: sampleTime)) + transition.rebaseDelta, sampleTime)
            case let .edgeScroll(animation):
                return (CGFloat(animation.value(at: time)) + transition.rebaseDelta, time)
            case nil:
                return (localState.viewOffset, time)
            }
        }
    }

    @discardableResult
    func beginGesture(
        in workspaceId: WorkspaceDescriptor.ID,
        isTrackpad: Bool,
        timestamp: TimeInterval = CACurrentMediaTime()
    ) -> GestureSessionID? {
        let livenessTimestamp = gestureLivenessNow()
        guard timestamp.isFinite, livenessTimestamp.isFinite else {
            motions.removeValue(forKey: workspaceId)
            return nil
        }
        let sessionID = GestureSessionID(rawValue: nextGestureSessionID)
        nextGestureSessionID &+= 1
        let gesture = ViewportGesture(
            isTrackpad: isTrackpad,
            sessionID: sessionID,
            livenessTimestamp: livenessTimestamp
        )
        motions[workspaceId] = .gesture(gesture)
        return sessionID
    }

    func gestureSessionID(in workspaceId: WorkspaceDescriptor.ID) -> GestureSessionID? {
        guard case let .gesture(gesture) = motions[workspaceId] else { return nil }
        return gesture.sessionID
    }

    @discardableResult
    func updateGesture(
        in workspaceId: WorkspaceDescriptor.ID, delta: Double, timestamp: TimeInterval,
        isTrackpad: Bool, viewportWidth: Double
    ) -> Bool {
        guard case let .gesture(gesture) = motions[workspaceId], gesture.isTrackpad == isTrackpad else { return false }
        let previousOffset = gesture.relativeOffset
        gesture.update(
            delta: delta, timestamp: timestamp, viewportWidth: viewportWidth, livenessTimestamp: gestureLivenessNow()
        )
        guard isTrackpad, gesture.relativeOffset != previousOffset else { return false }
        gesture.needsLayout = false
        return true
    }

    func sampleGestureEnd(
        in workspaceId: WorkspaceDescriptor.ID,
        isTrackpad: Bool? = nil,
        viewportWidth: Double,
        timestamp: TimeInterval?
    ) -> GestureEndSample? {
        guard case let .gesture(gesture) = motions[workspaceId] else { return nil }
        if let isTrackpad, gesture.isTrackpad != isTrackpad { return nil }
        gesture.update(
            delta: 0,
            timestamp: timestamp ?? CACurrentMediaTime(),
            viewportWidth: viewportWidth,
            livenessTimestamp: gestureLivenessNow()
        )
        return GestureEndSample(
            relativeOffset: gesture.relativeOffset,
            relativeProjectedOffset: gesture.relativeProjectedOffset
        )
    }

    typealias TrackpadLayout = (sessionID: GestureSessionID, needsLayout: Bool)

    func tickResult(in workspaceId: WorkspaceDescriptor.ID, at time: TimeInterval) -> TickResult {
        var layout: TrackpadLayout?
        return tickResult(in: workspaceId, at: time, trackpad: &layout)
    }

    func tickResult(
        in workspaceId: WorkspaceDescriptor.ID, at time: TimeInterval, trackpad: inout TrackpadLayout?
    ) -> TickResult {
        trackpad = nil
        switch motions[workspaceId] {
        case let .gesture(gesture):
            if gesture.isTrackpad {
                trackpad = (gesture.sessionID, gesture.needsLayout)
                if gesture.needsLayout { gesture.needsLayout = false }
            }
            let lastUpdate = gesture.lastUpdateTime
            let liveAge = 0 ..< Self.gestureLivenessInterval
            if liveAge.contains(time - lastUpdate) { return .running }
            if time.isFinite, time < lastUpdate, liveAge.contains(gestureLivenessNow() - lastUpdate) {
                return .running
            }
            let relativeOffset = gesture.relativeOffset
            motions.removeValue(forKey: workspaceId)
            return .expiredGesture(relativeOffset: relativeOffset, sessionID: gesture.sessionID)
        case let .spring(animation):
            if animation.isComplete(at: time) {
                motions.removeValue(forKey: workspaceId)
                return .inactive
            }
            animation.advanceTick(to: time)
            return .running
        case let .deceleration(animation):
            if animation.isComplete(at: time) {
                motions.removeValue(forKey: workspaceId)
                return .inactive
            }
            animation.advanceTick(to: time)
            return .running
        case let .edgeScroll(animation):
            if animation.isComplete(at: time) {
                motions.removeValue(forKey: workspaceId)
                return .inactive
            }
            return .running
        case nil:
            return .inactive
        }
    }

    func tick(in workspaceId: WorkspaceDescriptor.ID, at time: TimeInterval) -> Bool {
        tickResult(in: workspaceId, at: time).isRunning
    }

    func removeMotions<S: Sequence>(for workspaceIds: S) where S.Element == WorkspaceDescriptor.ID {
        for workspaceId in workspaceIds {
            motions.removeValue(forKey: workspaceId)
        }
    }
}

extension AnimationDriver {
    struct GestureSessionID: Equatable {
        fileprivate let rawValue: UInt64
    }

    final class ViewportGesture {
        private static let minimumFlingVelocity: Double = 100.0

        let tracker = SwipeTracker()
        let isTrackpad: Bool
        let sessionID: GestureSessionID
        private(set) var normFactor: Double = 1.0
        private(set) var lastUpdateTime: TimeInterval
        var needsLayout = false

        init(
            isTrackpad: Bool,
            sessionID: GestureSessionID,
            livenessTimestamp: TimeInterval
        ) {
            self.isTrackpad = isTrackpad
            self.sessionID = sessionID
            lastUpdateTime = livenessTimestamp
        }

        var relativeOffset: Double {
            let offset = tracker.position * normFactor
            return offset.isFinite ? offset : 0
        }

        var velocity: Double {
            let scaledVelocity = tracker.velocity() * normFactor
            guard scaledVelocity.isFinite else { return 0 }
            return abs(scaledVelocity) < Self.minimumFlingVelocity ? 0 : scaledVelocity
        }

        var relativeProjectedOffset: Double {
            let projectedOffset = relativeOffset - velocity / DecelerationAnimation.decayRate
            return projectedOffset.isFinite ? projectedOffset : relativeOffset
        }

        func update(
            delta: Double,
            timestamp: TimeInterval,
            viewportWidth: Double,
            livenessTimestamp: TimeInterval
        ) {
            guard delta.isFinite,
                  timestamp.isFinite,
                  viewportWidth.isFinite,
                  livenessTimestamp.isFinite
            else { return }
            guard tracker.push(delta: delta, timestamp: timestamp) else { return }
            lastUpdateTime = livenessTimestamp
            if isTrackpad {
                let nextNormFactor = viewportWidth / AnimationDriver.gestureWorkingAreaMovement
                normFactor = nextNormFactor.isFinite ? nextNormFactor : 1
            }
        }
    }

    enum ViewportMotion {
        case gesture(ViewportGesture)
        case spring(SpringAnimation)
        case deceleration(DecelerationAnimation)
        case edgeScroll(EdgeScrollAnimation)
    }

    enum TickResult: Equatable {
        case inactive
        case running
        case expiredGesture(relativeOffset: Double, sessionID: GestureSessionID)

        var isRunning: Bool {
            self == .running
        }
    }

    struct GestureEndSample {
        let relativeOffset: Double
        let relativeProjectedOffset: Double
    }

    func hasUserMotion(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        switch motions[workspaceId] {
        case .gesture,
             .deceleration,
             .edgeScroll: true
        case .spring,
             nil: false
        }
    }

    func reconcileViewportCommit(
        workspaceId: WorkspaceDescriptor.ID,
        previous: ViewportState?,
        next: ViewportState,
        transition: OffsetTransition,
        at time: TimeInterval = CACurrentMediaTime()
    ) {
        recordViewportCommitTrace(workspaceId: workspaceId, previous: previous, next: next, transition: transition)
        let rebaseDelta = Double(transition.rebaseDelta)
        if rebaseDelta != 0 {
            rebaseMotion(in: workspaceId, by: rebaseDelta)
        }

        let origin = gestureCommitOrigin(
            workspaceId: workspaceId,
            previous: previous,
            next: next,
            rebaseDelta: rebaseDelta,
            at: time
        )

        startMotion(transition.kind, from: origin, to: next, at: time, in: workspaceId)
    }

    @inline(__always)
    private func rebaseMotion(in workspaceId: WorkspaceDescriptor.ID, by rebaseDelta: Double) {
        switch motions[workspaceId] {
        case let .spring(animation):
            animation.offsetBy(rebaseDelta)
        case let .deceleration(animation):
            animation.offsetBy(rebaseDelta)
        case let .edgeScroll(animation):
            animation.offsetBy(rebaseDelta)
        default:
            break
        }
    }

    private func startMotion(
        _ kind: OffsetTransition.Kind?,
        from origin: (from: Double, velocity: Double),
        to next: ViewportState,
        at time: TimeInterval,
        in workspaceId: WorkspaceDescriptor.ID
    ) {
        switch kind {
        case nil:
            break

        case .jump:
            motions.removeValue(forKey: workspaceId)

        case let .spring(config),
             let .navigationSpring(config):
            let navigation: SpringAnimation.Navigation
            if case .navigationSpring = kind {
                if case .spring = motions[workspaceId], (origin.from - next.viewOffset) * origin.velocity > 0 {
                    navigation = .reversal
                } else {
                    navigation = .forward
                }
            } else {
                navigation = .none
            }
            motions[workspaceId] = .spring(
                SpringAnimation(
                    from: origin.from,
                    to: Double(next.viewOffset),
                    initialVelocity: origin.velocity,
                    startTime: time,
                    config: config,
                    displayRefreshRate: next.displayRefreshRate,
                    navigation: navigation
                )
            )

        case .deceleration:
            motions[workspaceId] = .deceleration(
                DecelerationAnimation(
                    from: origin.from,
                    velocity: origin.velocity,
                    startTime: time
                )
            )

        case let .edgeScroll(speed):
            motions[workspaceId] = .edgeScroll(
                EdgeScrollAnimation(
                    from: origin.from,
                    to: Double(next.viewOffset),
                    speed: Double(speed),
                    startTime: time
                )
            )
        }
    }

    private func recordViewportCommitTrace(
        workspaceId: WorkspaceDescriptor.ID,
        previous: ViewportState?,
        next: ViewportState,
        transition: OffsetTransition
    ) {
        guard transition.kind != nil || transition.rebaseDelta != 0 else { return }
        let kind = switch transition.kind {
        case .jump: "jump"
        case .spring,
             .navigationSpring: "spring"
        case .deceleration: "decelerate"
        case .edgeScroll: "edge-scroll"
        case nil: "rebase"
        }
        NiriLayoutTrace.record(
            .viewport,
            workspaceId: workspaceId,
            "\(kind) \(Int(previous?.viewOffset ?? next.viewOffset))→\(Int(next.viewOffset)) col=\(next.activeColumnIndex) rebase=\(Int(transition.rebaseDelta))"
        )
    }

    private func gestureCommitOrigin(
        workspaceId: WorkspaceDescriptor.ID,
        previous: ViewportState?,
        next: ViewportState,
        rebaseDelta: Double,
        at time: TimeInterval
    ) -> (from: Double, velocity: Double) {
        switch motions[workspaceId] {
        case let .gesture(gesture):
            (Double(previous?.viewOffset ?? next.viewOffset) + rebaseDelta + gesture.relativeOffset, gesture.velocity)
        case let .spring(animation):
            (animation.value(at: time), animation.velocity(at: time))
        case let .deceleration(animation):
            (animation.value(at: time), animation.velocity(at: time))
        case let .edgeScroll(animation):
            (animation.value(at: time), animation.velocity(at: time))
        case nil:
            (Double(previous?.viewOffset ?? next.viewOffset) + rebaseDelta, 0)
        }
    }
}
