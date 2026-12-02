// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

enum MouseWarpGeometry {
    static let cornerSafetyInset: CGFloat = 16

    enum Edge: Equatable {
        case left
        case right
        case top
        case bottom
    }

    struct Crossing: Equatable {
        let direction: Direction
        let entryEdge: Edge
        let ratio: CGFloat
    }

    struct Mapping: Equatable {
        let alignment: MouseWarpAlignment
        let sourceLength: CGFloat
        let scale: CGFloat

        init(alignment: MouseWarpAlignment, sourceLength: CGFloat, scale: CGFloat) {
            self.alignment = alignment
            self.sourceLength = sourceLength
            self.scale = scale
        }

        init(
            alignment: MouseWarpAlignment,
            sourceFrame: CGRect,
            sourceSize: CGSize?,
            targetFrame: CGRect,
            targetSize: CGSize?,
            direction: Direction
        ) {
            let horizontal = direction == .left || direction == .right
            let sourceLength = horizontal ? sourceFrame.height : sourceFrame.width
            let targetLength = horizontal ? targetFrame.height : targetFrame.width
            var scale: CGFloat = 1
            if alignment != .proportional, let sourceSize, let targetSize {
                let sourceMillimeters = horizontal ? sourceSize.height : sourceSize.width
                let targetMillimeters = horizontal ? targetSize.height : targetSize.width
                if sourceLength > 0, targetLength > 0, targetMillimeters > 0 {
                    scale = (sourceMillimeters / sourceLength) / (targetMillimeters / targetLength)
                }
            }
            self.init(alignment: alignment, sourceLength: sourceLength, scale: scale)
        }

        func targetRatio(_ ratio: CGFloat, targetLength: CGFloat) -> CGFloat {
            guard targetLength > 0 else { return ratio }
            let fromStart = ratio * sourceLength
            switch alignment {
            case .proportional: return ratio
            case .start: return fromStart * scale / targetLength
            case .center: return (targetLength / 2 + (fromStart - sourceLength / 2) * scale) / targetLength
            case .end: return (targetLength - (sourceLength - fromStart) * scale) / targetLength
            }
        }
    }

    static func crossing(location: CGPoint, frame: CGRect, margin: CGFloat) -> Crossing? {
        if location.x <= frame.minX + margin {
            return crossing(toward: .left, location: location, frame: frame)
        }
        if location.x >= frame.maxX - margin {
            return crossing(toward: .right, location: location, frame: frame)
        }
        if location.y >= frame.maxY - margin {
            return crossing(toward: .up, location: location, frame: frame)
        }
        if location.y <= frame.minY + margin {
            return crossing(toward: .down, location: location, frame: frame)
        }
        return nil
    }

    static func crossing(toward direction: Direction, location: CGPoint, frame: CGRect) -> Crossing {
        switch direction {
        case .left: Crossing(direction: .left, entryEdge: .right, ratio: yRatio(location, frame))
        case .right: Crossing(direction: .right, entryEdge: .left, ratio: yRatio(location, frame))
        case .up: Crossing(direction: .up, entryEdge: .bottom, ratio: xRatio(location, frame))
        case .down: Crossing(direction: .down, entryEdge: .top, ratio: xRatio(location, frame))
        }
    }

    static func destinationPoint(
        from source: Monitor,
        to target: Monitor,
        crossing: Crossing,
        alignment: MouseWarpAlignment,
        margin: CGFloat
    ) -> CGPoint {
        destinationPoint(
            on: target.frame,
            entryEdge: crossing.entryEdge,
            ratio: crossing.ratio,
            mapping: Mapping(
                alignment: alignment,
                sourceFrame: source.frame,
                sourceSize: source.physicalSize,
                targetFrame: target.frame,
                targetSize: target.physicalSize,
                direction: crossing.direction
            ),
            margin: margin
        )
    }

    static func destinationPoint(
        on frame: CGRect,
        entryEdge: Edge,
        ratio: CGFloat,
        mapping: Mapping,
        margin: CGFloat
    ) -> CGPoint {
        let targetLength = entryEdge == .left || entryEdge == .right ? frame.height : frame.width
        return destinationPoint(
            on: frame,
            entryEdge: entryEdge,
            ratio: mapping.targetRatio(ratio, targetLength: targetLength),
            margin: margin
        )
    }

    static func destinationPoint(on frame: CGRect, entryEdge: Edge, ratio: CGFloat, margin: CGFloat) -> CGPoint {
        let clampedRatio = min(max(ratio, 0), 1)
        let edgeInset = max(1, margin + 1)
        let tangentInset = max(edgeInset, cornerSafetyInset)

        switch entryEdge {
        case .left,
             .right:
            let x = clampedCoordinate(
                entryEdge == .left ? frame.minX + edgeInset : frame.maxX - edgeInset,
                min: frame.minX,
                max: frame.maxX,
                inset: edgeInset
            )
            let y = clampedCoordinate(
                frame.maxY - (clampedRatio * frame.height),
                min: frame.minY,
                max: frame.maxY,
                inset: tangentInset
            )
            return CGPoint(x: x, y: y)
        case .top,
             .bottom:
            let x = clampedCoordinate(
                frame.minX + (clampedRatio * frame.width),
                min: frame.minX,
                max: frame.maxX,
                inset: tangentInset
            )
            let y = clampedCoordinate(
                entryEdge == .top ? frame.maxY - edgeInset : frame.minY + edgeInset,
                min: frame.minY,
                max: frame.maxY,
                inset: edgeInset
            )
            return CGPoint(x: x, y: y)
        }
    }

    static func clampedCoordinate(
        _ value: CGFloat,
        min minValue: CGFloat,
        max maxValue: CGFloat,
        inset: CGFloat
    ) -> CGFloat {
        let lower = minValue + inset
        let upper = maxValue - inset
        guard minValue < maxValue, lower <= upper else {
            return (minValue + maxValue) / 2
        }
        return min(max(value, lower), upper)
    }

    private static func yRatio(_ point: CGPoint, _ frame: CGRect) -> CGFloat {
        guard frame.height > 0 else { return 0.5 }
        return (frame.maxY - point.y) / frame.height
    }

    private static func xRatio(_ point: CGPoint, _ frame: CGRect) -> CGFloat {
        guard frame.width > 0 else { return 0.5 }
        return (point.x - frame.minX) / frame.width
    }
}
