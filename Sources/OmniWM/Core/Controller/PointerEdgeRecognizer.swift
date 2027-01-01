// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct PointerEdgeTopology: Sendable {
    struct EdgeKey: Hashable, Sendable {
        let monitorId: Monitor.ID
        let direction: Direction
    }

    struct Edge: Sendable {
        let target: Monitor?
        let finSpan: CGRect?
    }

    static let pushDistance: CGFloat = 96
    static let warpCooldownNs: UInt64 = 50_000_000
    static let containmentFreshnessNs: UInt64 = 1_000_000_000

    var isEnabled = false
    var warpsPointer = true
    var margin: CGFloat = 1
    var alignment = MouseWarpAlignment.proportional
    var flipY: CGFloat = 0
    var monitors: [Monitor] = []
    var edges: [EdgeKey: Edge] = [:]
    var containment: MouseContainment?

    func monitor(_ id: Monitor.ID) -> Monitor? {
        monitors.first { $0.id == id }
    }

    func monitor(containing point: CGPoint) -> Monitor? {
        monitors.first { $0.frame.contains(point) }
    }
}

struct PointerEdgeRecognizer: Sendable {
    struct Hold: Equatable, Sendable {
        let key: PointerEdgeTopology.EdgeKey
        let fromFin: Bool
        var pressure: CGFloat
        var outward: CGFloat
    }

    struct Crossing: Equatable, Sendable {
        let source: Monitor.ID
        let target: Monitor
        let direction: Direction
        let destination: CGPoint
        let pushed: Bool
    }

    enum Decision: Equatable {
        case pass
        case clamp(CGPoint)
        case wall(CGPoint, source: Monitor.ID, blocked: Monitor.ID)
        case cross(Crossing)
    }

    private struct Sample {
        let location: CGPoint
        let motion: CGVector
        let timestamp: UInt64
    }

    private struct HoldBoundary {
        let sourceFrame: CGRect
        let sourceSize: CGSize?
        let key: PointerEdgeTopology.EdgeKey
        let margin: CGFloat
        let alignment: MouseWarpAlignment

        init(source: borrowing Monitor, key: PointerEdgeTopology.EdgeKey, topology: borrowing PointerEdgeTopology) {
            sourceFrame = source.frame
            sourceSize = source.physicalSize
            self.key = key
            margin = topology.margin
            alignment = topology.alignment
        }

        func mapping(to target: borrowing Monitor) -> MouseWarpGeometry.Mapping {
            MouseWarpGeometry.Mapping(
                alignment: alignment,
                sourceFrame: sourceFrame,
                sourceSize: sourceSize,
                targetFrame: target.frame,
                targetSize: target.physicalSize,
                direction: key.direction
            )
        }
    }

    var barRevealTargets: [WorkspaceBarAutoHideTarget] = []
    var externalDisplays: [ExternalDisplayBounds] = []
    private(set) var hold: Hold?
    private var lastLocation: CGPoint?
    private var lastMonitorId: Monitor.ID?
    private var lastSampleAt: UInt64?
    private var cooldownUntil: UInt64 = 0

    mutating func reset() {
        hold = nil
        lastLocation = nil
        lastMonitorId = nil
        lastSampleAt = nil
        cooldownUntil = 0
    }

    mutating func noteCursorMoved(to location: CGPoint, monitor: Monitor.ID?, at timestamp: UInt64) {
        hold = nil
        lastLocation = location
        lastMonitorId = monitor
        lastSampleAt = timestamp
        cooldownUntil = timestamp + PointerEdgeTopology.warpCooldownNs
    }

    mutating func crossFailed() {
        hold?.pressure = 0
    }

    mutating func handle(
        location: CGPoint,
        motion: CGVector,
        timestamp: UInt64,
        topology: PointerEdgeTopology
    ) -> Decision {
        guard topology.isEnabled, topology.warpsPointer else {
            reset()
            return .pass
        }
        let coolingDown = timestamp < cooldownUntil
        if let last = lastLocation {
            let moved = hypot(motion.dx, motion.dy)
            if hypot(location.x - last.x, location.y - last.y) > moved + max(3, moved * 0.3) {
                hold = nil
                lastLocation = nil
                lastMonitorId = nil
            }
        }
        guard let source = lastMonitorId.flatMap(topology.monitor) ?? topology.monitor(containing: location) else {
            lastLocation = location
            return .pass
        }
        let inside = source.frame.contains(location)
        if !inside, isExternal(location, flipY: topology.flipY) {
            reset()
            return .pass
        }
        let direction = heldDirection(at: location, in: source, inside: inside, margin: topology.margin)
            ?? (inside
                ? MouseWarpGeometry.crossing(location: location, frame: source.frame, margin: topology.margin)?
                .direction
                : Self.exitDirection(of: location, from: source.frame))
        let key = direction.map { PointerEdgeTopology.EdgeKey(monitorId: source.id, direction: $0) }
        let edge = key.flatMap { topology.edges[$0] }
        let sample = Sample(location: location, motion: motion, timestamp: timestamp)
        if !coolingDown, let key, let target = edge?.target {
            let fin = (hold?.key == key && hold?.fromFin == true)
                || edge?.finSpan.map { Self.spans($0, location, direction) } == true
            let point = Self.edgePoint(location, in: source.frame, direction: key.direction)
            if fin || barRevealTargets.firstIndex(where: { $0.id == source.id && $0.activates(point) }) != nil {
                return holdDecision(
                    sample: sample,
                    boundary: HoldBoundary(source: source, key: key, topology: topology),
                    target: target, inside: inside, fromFin: fin
                )
            }
        }

        return unheldDecision(
            sample: sample,
            source: source,
            topology: topology,
            inside: inside,
            coolingDown: coolingDown
        )
    }

    private mutating func unheldDecision(
        sample: Sample,
        source: Monitor,
        topology: PointerEdgeTopology,
        inside: Bool,
        coolingDown: Bool
    ) -> Decision {
        hold = nil
        if !inside,
           let wall = containmentDecision(
               location: sample.location,
               source: source,
               timestamp: sample.timestamp,
               topology: topology
           )
        {
            return wall
        }
        if !inside, !coolingDown, let aligned = alignedNativeCrossing(
            at: sample.location,
            timestamp: sample.timestamp,
            from: source,
            topology: topology
        ) {
            return aligned
        }
        lastLocation = sample.location
        let current = inside ? source : topology.monitor(containing: sample.location)
        if let current {
            lastMonitorId = current.id
            lastSampleAt = sample.timestamp
        }
        let warpSource = current ?? source
        guard !coolingDown, let zone = MouseWarpGeometry.crossing(
                  location: sample.location,
                  frame: warpSource.frame,
                  margin: topology.margin
              ),
              let target = topology.edges[.init(monitorId: warpSource.id, direction: zone.direction)]?.target
        else { return .pass }
        return .cross(Crossing(
            source: warpSource.id,
            target: target,
            direction: zone.direction,
            destination: MouseWarpGeometry.destinationPoint(
                from: warpSource, to: target, crossing: zone, alignment: topology.alignment, margin: topology.margin
            ),
            pushed: false
        ))
    }

    private mutating func holdDecision(
        sample: Sample,
        boundary: HoldBoundary,
        target: Monitor,
        inside: Bool,
        fromFin: Bool
    ) -> Decision {
        let direction = boundary.key.direction
        let accepted = inside ? sample.location : Self.edgePoint(
            sample.location, in: boundary.sourceFrame, direction: direction
        )
        let outward = Self.outward(accepted, direction)
        lastMonitorId = boundary.key.monitorId
        lastLocation = accepted
        lastSampleAt = sample.timestamp
        if var current = hold, current.key == boundary.key, current.fromFin == fromFin {
            let push = Self.outward(sample.motion, direction) - max(0, outward - current.outward)
            current.pressure = max(0, current.pressure + push)
            current.outward = outward
            hold = current
            if current.pressure >= PointerEdgeTopology.pushDistance {
                let zone = MouseWarpGeometry.crossing(
                    toward: direction, location: accepted, frame: boundary.sourceFrame
                )
                return .cross(Crossing(
                    source: boundary.key.monitorId,
                    target: target,
                    direction: direction,
                    destination: MouseWarpGeometry.destinationPoint(
                        on: target.frame,
                        entryEdge: zone.entryEdge,
                        ratio: zone.ratio,
                        mapping: boundary.mapping(to: target),
                        margin: boundary.margin
                    ),
                    pushed: true
                ))
            }
        } else {
            hold = Hold(key: boundary.key, fromFin: fromFin, pressure: 0, outward: outward)
        }
        return accepted == sample.location ? .pass : .clamp(accepted)
    }

    private mutating func containmentDecision(
        location: CGPoint,
        source: Monitor,
        timestamp: UInt64,
        topology: PointerEdgeTopology
    ) -> Decision? {
        guard let containment = topology.containment,
              let destination = topology.monitors.first(where: { $0.id != source.id && $0.frame.contains(location) })
        else { return nil }
        let fresh = lastSampleAt.map {
            timestamp >= $0 && timestamp - $0 <= PointerEdgeTopology.containmentFreshnessNs
        } == true
        lastSampleAt = timestamp
        guard fresh,
              case let .wall(clamped) = containment.evaluate(
                  location: location, source: source, destination: destination, margin: topology.margin
              )
        else {
            if fresh, timestamp >= cooldownUntil,
               let aligned = alignedNativeCrossing(at: location, timestamp: timestamp, from: source, topology: topology)
            {
                return aligned
            }
            lastMonitorId = destination.id
            lastLocation = location
            return .pass
        }
        lastLocation = clamped
        return .wall(clamped, source: source.id, blocked: destination.id)
    }

    private func heldDirection(at point: CGPoint, in source: Monitor, inside: Bool, margin: CGFloat) -> Direction? {
        guard let held = hold?.key, held.monitorId == source.id else { return nil }
        let frame = source.frame
        let reach = inside ? margin : 0
        let reached = switch held.direction {
        case .right: point.x >= frame.maxX - reach
        case .left: point.x <= frame.minX + reach
        case .up: point.y >= frame.maxY - reach
        case .down: point.y <= frame.minY + reach
        }
        return reached ? held.direction : nil
    }
}

extension PointerEdgeRecognizer {
    private func isExternal(_ location: CGPoint, flipY: CGFloat) -> Bool {
        guard !externalDisplays.isEmpty else { return false }
        let point = CGPoint(x: location.x, y: flipY - location.y)
        return externalDisplays.contains { $0.windowServer.contains(point) }
    }

    static func exitDirection(of point: CGPoint, from frame: CGRect) -> Direction? {
        let right = point.x - frame.maxX
        let left = frame.minX - point.x
        let up = point.y - frame.maxY
        let down = frame.minY - point.y
        let farthest = max(max(right, left), max(up, down))
        guard farthest >= 0 else { return nil }
        if right == farthest { return .right }
        if left == farthest { return .left }
        return up == farthest ? .up : .down
    }

    static func edgePoint(_ point: CGPoint, in frame: CGRect, direction: Direction) -> CGPoint {
        let x = min(max(point.x, frame.minX), frame.maxX - 0.5)
        let y = min(max(point.y, frame.minY + 0.5), frame.maxY - 0.5)
        switch direction {
        case .right: return CGPoint(x: frame.maxX - 0.5, y: y)
        case .left: return CGPoint(x: frame.minX, y: y)
        case .up: return CGPoint(x: x, y: frame.maxY - 0.5)
        case .down: return CGPoint(x: x, y: frame.minY + 0.5)
        }
    }

    static func outward(_ point: CGPoint, _ direction: Direction) -> CGFloat {
        switch direction {
        case .right: point.x
        case .left: -point.x
        case .up: point.y
        case .down: -point.y
        }
    }

    static func outward(_ vector: CGVector, _ direction: Direction) -> CGFloat {
        outward(CGPoint(x: vector.dx, y: vector.dy), direction)
    }

    private static func spans(_ span: CGRect, _ point: CGPoint, _ direction: Direction?) -> Bool {
        switch direction {
        case .left,
             .right: point.y >= span.minY && point.y <= span.maxY
        case .up,
             .down: point.x >= span.minX && point.x <= span.maxX
        case nil: false
        }
    }
}

extension PointerEdgeRecognizer {
    static func routedDirection(
        into target: Monitor.ID,
        from source: Monitor.ID,
        preferring preferred: Direction?,
        via route: (Direction) -> Monitor.ID?
    ) -> Direction? {
        if let preferred, route(preferred) == target { return preferred }
        for direction in [Direction.left, .right, .up, .down]
            where direction != preferred && route(direction) == target
        {
            return direction
        }
        return nil
    }

    fileprivate mutating func alignedNativeCrossing(
        at location: CGPoint,
        timestamp: UInt64,
        from source: Monitor,
        topology: PointerEdgeTopology
    ) -> Decision? {
        guard topology.alignment != .proportional,
              let landing = topology.monitor(containing: location), landing.id != source.id,
              let direction = Self.routedDirection(
                  into: landing.id,
                  from: source.id,
                  preferring: Self.exitDirection(of: location, from: source.frame),
                  via: { topology.edges[.init(monitorId: source.id, direction: $0)]?.target?.id }
              ),
              let target = topology.edges[.init(monitorId: source.id, direction: direction)]?.target
        else { return nil }
        lastMonitorId = target.id
        lastLocation = location
        lastSampleAt = timestamp
        let zone = MouseWarpGeometry.crossing(toward: direction, location: location, frame: source.frame)
        return .cross(Crossing(
            source: source.id,
            target: target,
            direction: direction,
            destination: MouseWarpGeometry.destinationPoint(
                from: source, to: target, crossing: zone, alignment: topology.alignment, margin: topology.margin
            ),
            pushed: false
        ))
    }
}
