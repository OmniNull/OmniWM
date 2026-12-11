// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct ScratchpadSlideMotion: Equatable {
    static let config = CubicConfig(duration: 0.3)
    static let minimumRetargetFraction: CGFloat = 0.3

    let from: CGPoint
    let to: CGPoint
    let startTime: TimeInterval
    let duration: TimeInterval
    let travel: CGFloat

    init(
        from: CGPoint,
        to: CGPoint,
        startTime: TimeInterval,
        config: CubicConfig = Self.config,
        travel: CGFloat? = nil
    ) {
        let distance = from.slideDistance(to: to)
        let fullTravel = max(travel ?? distance, distance)
        let fraction = fullTravel > 0
            ? min(max(distance / fullTravel, Self.minimumRetargetFraction), 1)
            : 0
        self.from = from
        self.to = to
        self.startTime = startTime.isFinite ? startTime : 0
        self.duration = config.duration * Double(fraction)
        self.travel = fullTravel
        easing = config
    }

    private let easing: CubicConfig

    static func == (lhs: ScratchpadSlideMotion, rhs: ScratchpadSlideMotion) -> Bool {
        lhs.from == rhs.from && lhs.to == rhs.to && lhs.startTime == rhs.startTime
            && lhs.duration == rhs.duration && lhs.travel == rhs.travel
    }

    func progress(at time: TimeInterval) -> Double {
        guard time.isFinite, duration > 0 else { return 1 }
        return min(max((time - startTime) / duration, 0), 1)
    }

    func isComplete(at time: TimeInterval) -> Bool {
        progress(at: time) >= 1
    }

    func origin(at time: TimeInterval) -> CGPoint {
        let progress = progress(at: time)
        guard progress < 1 else { return to }
        let eased = CGFloat(easing.value(at: progress))
        return CGPoint(
            x: from.x + (to.x - from.x) * eased,
            y: from.y + (to.y - from.y) * eased
        )
    }

    func retargeted(to target: CGPoint, at time: TimeInterval, config: CubicConfig = Self.config) -> Self {
        ScratchpadSlideMotion(
            from: origin(at: time),
            to: target,
            startTime: time,
            config: config,
            travel: travel
        )
    }
}

enum ScratchpadSlidePath {
    static func crossesOtherDisplay(
        from: CGRect,
        to: CGRect,
        otherDisplays: [CGRect]
    ) -> Bool {
        let swept = from.union(to)
        return otherDisplays.contains { display in
            let overlap = swept.intersection(display)
            return !overlap.isNull && overlap.width > 1 && overlap.height > 1
        }
    }
}

struct ScratchpadSlideBook<Payload> {
    struct Flight {
        let windowId: Int
        var displayId: CGDirectDisplayID
        var size: CGSize
        var motion: ScratchpadSlideMotion
        var payload: Payload

        func frame(at time: TimeInterval) -> CGRect {
            CGRect(origin: motion.origin(at: time), size: size)
        }
    }

    struct Route {
        let from: CGPoint
        let to: CGPoint
        let size: CGSize
        let displayId: CGDirectDisplayID
    }

    struct Move: Equatable {
        let windowId: Int
        let origin: CGPoint
    }

    struct Advance {
        var moves: [Move] = []
        var landed: [Flight] = []
    }

    private(set) var flights: [Int: Flight] = [:]

    var isEmpty: Bool {
        flights.isEmpty
    }

    func flight(for windowId: Int) -> Flight? {
        flights[windowId]
    }

    func presentedOrigin(for windowId: Int, at time: TimeInterval) -> CGPoint? {
        flights[windowId]?.motion.origin(at: time)
    }

    func hasFlights(onDisplay displayId: CGDirectDisplayID) -> Bool {
        flights.values.contains { $0.displayId == displayId }
    }

    @discardableResult
    mutating func start(
        windowId: Int,
        route: Route,
        payload: Payload,
        at time: TimeInterval,
        config: CubicConfig = ScratchpadSlideMotion.config
    ) -> Payload? {
        let current = flights[windowId]
        flights[windowId] = Flight(
            windowId: windowId,
            displayId: route.displayId,
            size: route.size,
            motion: current?.motion.retargeted(to: route.to, at: time, config: config)
                ?? ScratchpadSlideMotion(from: route.from, to: route.to, startTime: time, config: config),
            payload: payload
        )
        return current?.payload
    }

    mutating func updatePayload(for windowId: Int, _ update: (inout Payload) -> Void) {
        guard var flight = flights[windowId] else { return }
        update(&flight.payload)
        flights[windowId] = flight
    }

    @discardableResult
    mutating func remove(_ windowId: Int) -> Flight? {
        flights.removeValue(forKey: windowId)
    }

    mutating func removeAll(onDisplay displayId: CGDirectDisplayID) -> [Flight] {
        let removed = flights.values.filter { $0.displayId == displayId }.sorted { $0.windowId < $1.windowId }
        for flight in removed {
            flights.removeValue(forKey: flight.windowId)
        }
        return removed
    }

    mutating func removeAll() -> [Flight] {
        let removed = flights.values.sorted { $0.windowId < $1.windowId }
        flights.removeAll()
        return removed
    }

    mutating func advance(onDisplay displayId: CGDirectDisplayID, at time: TimeInterval) -> Advance {
        var result = Advance()
        for windowId in flights.keys.sorted() {
            guard let flight = flights[windowId], flight.displayId == displayId else { continue }
            result.moves.append(Move(windowId: windowId, origin: flight.motion.origin(at: time)))
            if flight.motion.isComplete(at: time) {
                flights.removeValue(forKey: windowId)
                result.landed.append(flight)
            }
        }
        return result
    }
}

extension CGPoint {
    fileprivate func slideDistance(to other: CGPoint) -> CGFloat {
        hypot(other.x - x, other.y - y)
    }
}
