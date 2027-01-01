// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum HideSide {
    case left
    case right
}

enum AxisHideEdge {
    case minimum
    case maximum

    init(encodedHideSide: HideSide) {
        switch encodedHideSide {
        case .left:
            self = .minimum
        case .right:
            self = .maximum
        }
    }

    var encodedHideSide: HideSide {
        switch self {
        case .minimum:
            .left
        case .maximum:
            .right
        }
    }

    var opposite: AxisHideEdge {
        switch self {
        case .minimum:
            .maximum
        case .maximum:
            .minimum
        }
    }
}

struct HiddenPlacementMonitorContext {
    let id: Monitor.ID
    let frame: CGRect
    let visibleFrame: CGRect

    var canHostParkedWindows: Bool {
        id.displayId != kCGNullDirectDisplay
    }

    init(id: Monitor.ID, frame: CGRect, visibleFrame: CGRect) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    init(withheld display: ExternalDisplayBounds) {
        self.init(
            id: Monitor.ID(displayId: kCGNullDirectDisplay), frame: display.appKit, visibleFrame: display.appKit
        )
    }

    init(_ monitor: Monitor) {
        self.init(id: monitor.id, frame: monitor.frame, visibleFrame: monitor.visibleFrame)
    }

    init(_ monitor: NiriMonitor) {
        self.init(id: monitor.id, frame: monitor.frame, visibleFrame: monitor.visibleFrame)
    }
}

struct HiddenWindowPlacement {
    let requestedEdge: AxisHideEdge
    let resolvedEdge: AxisHideEdge
    let origin: CGPoint

    func frame(for size: CGSize) -> CGRect {
        CGRect(origin: origin, size: size)
    }
}

struct HiddenWindowPlacementResolver {
    private struct ParkingRequest {
        let size: CGSize
        let requestedEdge: AxisHideEdge
        let reveal: CGFloat
        let orientation: Monitor.Orientation
    }

    private let monitor: HiddenPlacementMonitorContext
    private let monitors: [HiddenPlacementMonitorContext]

    private let obstacles: [ExternalDisplayBounds]

    init(
        monitor: HiddenPlacementMonitorContext, monitors: [HiddenPlacementMonitorContext],
        obstacles: [ExternalDisplayBounds] = []
    ) {
        self.monitor = monitor
        self.monitors = monitors
        self.obstacles = obstacles
    }

    static func effectiveReveal(baseReveal: CGFloat) -> CGFloat {
        baseReveal > 0 ? 1 : 0
    }

    func placement(
        for size: CGSize,
        requestedEdge: AxisHideEdge,
        orthogonalOrigin: CGFloat,
        baseReveal: CGFloat,
        orientation: Monitor.Orientation
    ) -> HiddenWindowPlacement {
        let request = ParkingRequest(
            size: size,
            requestedEdge: requestedEdge,
            reveal: Self.effectiveReveal(baseReveal: baseReveal),
            orientation: orientation
        )
        var best = edgePlacement(for: request, orthogonalOrigin: orthogonalOrigin)
        guard best.cost > 0 else { return best.placement }

        let span = orientation == .horizontal
            ? (lower: monitor.frame.minY, upper: monitor.frame.maxY, length: size.height)
            : (lower: monitor.frame.minX, upper: monitor.frame.maxX, length: size.width)
        func isClear(at origin: CGFloat) -> Bool {
            let candidate = edgePlacement(for: request, orthogonalOrigin: origin)
            if candidate.cost < best.cost { best = candidate }
            return best.cost == 0
        }

        let fits = span.length <= span.upper - span.lower
        if fits, isClear(at: min(max(orthogonalOrigin, span.lower), span.upper - span.length)) {
            return best.placement
        }
        if isClear(at: span.lower) { return best.placement }
        if isClear(at: span.upper - span.length) { return best.placement }

        return outerDisplayPlacement(for: request, fallbackOrigin: best.placement.origin) ?? best.placement
    }

    private func edgePlacement(
        for request: ParkingRequest,
        orthogonalOrigin: CGFloat
    ) -> (placement: HiddenWindowPlacement, cost: CGFloat) {
        let primaryOrigin = origin(
            for: request.requestedEdge,
            on: monitor,
            orthogonalOrigin: orthogonalOrigin,
            request: request
        )
        let primary = HiddenWindowPlacement(
            requestedEdge: request.requestedEdge,
            resolvedEdge: request.requestedEdge,
            origin: primaryOrigin
        )
        let primaryCost = placementCost(for: CGRect(origin: primaryOrigin, size: request.size), on: monitor)
        if primaryCost == 0 { return (primary, 0) }

        let alternateEdge = request.requestedEdge.opposite
        let alternateOrigin = origin(
            for: alternateEdge,
            on: monitor,
            orthogonalOrigin: orthogonalOrigin,
            request: request
        )
        let alternateCost = placementCost(for: CGRect(origin: alternateOrigin, size: request.size), on: monitor)
        if alternateCost < primaryCost {
            let alternate = HiddenWindowPlacement(
                requestedEdge: request.requestedEdge,
                resolvedEdge: alternateEdge,
                origin: alternateOrigin
            )
            return (alternate, alternateCost)
        }
        return (primary, primaryCost)
    }

    private func outerDisplayPlacement(
        for request: ParkingRequest,
        fallbackOrigin: CGPoint
    ) -> HiddenWindowPlacement? {
        let orthogonalOrigin = request.orientation == .horizontal ? fallbackOrigin.y : fallbackOrigin.x
        var best: (placement: HiddenWindowPlacement, rank: (CGFloat, Int))?

        for host in monitors where host.id != monitor.id && host.canHostParkedWindows {
            for edge in [request.requestedEdge, request.requestedEdge.opposite] {
                let candidateOrigin = origin(
                    for: edge,
                    on: host,
                    orthogonalOrigin: orthogonalOrigin,
                    request: request
                )
                let rect = CGRect(origin: candidateOrigin, size: request.size)
                guard placementCost(for: rect, on: host) == 0 else { continue }

                let distance: CGFloat = switch (request.orientation, edge) {
                case (.horizontal, .minimum): abs(host.frame.minX - monitor.frame.midX)
                case (.horizontal, .maximum): abs(host.frame.maxX - monitor.frame.midX)
                case (.vertical, .minimum): abs(host.frame.minY - monitor.frame.midY)
                case (.vertical, .maximum): abs(host.frame.maxY - monitor.frame.midY)
                }
                let rank = (distance, edge == request.requestedEdge ? 0 : 1)
                if best.map({ rank < $0.rank }) ?? true {
                    best = (
                        HiddenWindowPlacement(
                            requestedEdge: request.requestedEdge,
                            resolvedEdge: edge,
                            origin: candidateOrigin
                        ),
                        rank
                    )
                }
            }
        }

        return best?.placement
    }

    private func origin(
        for edge: AxisHideEdge,
        on host: HiddenPlacementMonitorContext,
        orthogonalOrigin: CGFloat,
        request: ParkingRequest
    ) -> CGPoint {
        switch request.orientation {
        case .horizontal:
            switch edge {
            case .minimum:
                CGPoint(
                    x: host.visibleFrame.minX - request.size.width + request.reveal,
                    y: orthogonalOrigin
                )
            case .maximum:
                CGPoint(
                    x: host.visibleFrame.maxX - request.reveal,
                    y: orthogonalOrigin
                )
            }
        case .vertical:
            switch edge {
            case .minimum:
                CGPoint(
                    x: orthogonalOrigin,
                    y: host.visibleFrame.minY - request.size.height + request.reveal
                )
            case .maximum:
                CGPoint(
                    x: orthogonalOrigin,
                    y: host.visibleFrame.maxY - request.reveal
                )
            }
        }
    }

    private func placementCost(for rect: CGRect, on host: HiddenPlacementMonitorContext) -> CGFloat {
        rect.intersects(host.frame) ? overlapArea(for: rect, excluding: host.id) : .infinity
    }

    private func overlapArea(for rect: CGRect, excluding excludedId: Monitor.ID) -> CGFloat {
        var area: CGFloat = 0
        for other in monitors where other.id != excludedId {
            let intersection = rect.intersection(other.frame)
            if intersection.isNull { continue }
            area += intersection.width * intersection.height
        }
        for obstacle in obstacles {
            let intersection = rect.intersection(obstacle.appKit)
            if intersection.isNull { continue }
            area += intersection.width * intersection.height
        }
        return area
    }
}
