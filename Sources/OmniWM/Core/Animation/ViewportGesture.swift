// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension AnimationDriver {
    final class ViewportGesture {
        private static let minimumFlingVelocity: Double = 100.0

        let tracker = SwipeTracker()
        let isTrackpad: Bool
        let sessionID: GestureSessionID
        private(set) var normFactor: Double = 1.0
        private(set) var lastUpdateTime: TimeInterval
        var clockOffset: TimeInterval?
        private(set) var followedRefresh: TimeInterval?
        private var shownPosition: Double?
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

        var shownOffset: Double {
            guard let shownPosition else { return relativeOffset }
            let offset = shownPosition * normFactor
            return offset.isFinite ? offset : 0
        }

        func follow(_ refresh: TimeInterval, onReport: Bool = false) {
            guard let clockOffset else {
                followedRefresh = nil
                shownPosition = nil
                return
            }
            followedRefresh = refresh
            let position = tracker.position(seenAt: refresh + clockOffset)
            if onReport, let shownPosition, tracker.outruns(position - shownPosition) { return }
            shownPosition = position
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
}
