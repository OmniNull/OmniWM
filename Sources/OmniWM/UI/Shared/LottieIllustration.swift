// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

// Draws the part of the Lottie format that `Scripts/generate-control-examples.py` writes: shape layers with
// groups, rectangles, ellipses, fixed paths, trims, fills, strokes and a clip. Anything else fails to decode.
struct LottieIllustration: Decodable {
    let size: CGSize
    let frameRate: Double
    let endFrame: Double
    // The frame that explains the illustration best when it stands still.
    let restFrame: Double
    private let layers: [LottieLayer]

    private enum CodingKeys: String, CodingKey {
        case width = "w"
        case height = "h"
        case frameRate = "fr"
        case endFrame = "op"
        case markers
        case layers
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        size = try CGSize(
            width: container.decode(Double.self, forKey: .width),
            height: container.decode(Double.self, forKey: .height)
        )
        frameRate = try container.decode(Double.self, forKey: .frameRate)
        endFrame = try container.decode(Double.self, forKey: .endFrame)
        restFrame = try container.decode([LottieMarker].self, forKey: .markers).first { $0.name == "rest" }?.frame ?? 0
        layers = try container.decode([LottieLayer].self, forKey: .layers)
    }

    init(resource: String) throws {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func frame(after seconds: TimeInterval) -> Double {
        (max(seconds, 0) * frameRate).truncatingRemainder(dividingBy: endFrame)
    }

    // Colors replace the file's own colors by slot name.
    func draw(in context: GraphicsContext, at frame: Double, colors: [String: Color] = [:]) {
        for layer in layers.reversed() {
            var context = context
            layer.transform.apply(to: &context, at: frame)
            if let clip = layer.clip {
                context.clip(to: clip)
            }
            Self.draw(layer.shapes, in: context, at: frame, colors: colors)
        }
    }

    // LottiePaint covers every path listed before it, and earlier items end up in front of later ones.
    private static func draw(
        _ shapes: [LottieShape],
        in context: GraphicsContext,
        at frame: Double,
        colors: [String: Color]
    ) {
        var path = Path()
        var steps: [() -> Void] = []
        for shape in shapes {
            switch shape {
            case let .rectangle(center, size, radius):
                let rect = centered(center.point(at: frame), size.size(at: frame))
                path.addPath(rectangle(rect, radius: radius.number(at: frame)))
            case let .ellipse(center, size):
                path.addEllipse(in: centered(center.point(at: frame), size.size(at: frame)))
            case let .path(fixed):
                path.addPath(fixed)
            case let .trim(start, end):
                path = path.trimmedPath(from: start.number(at: frame) / 100, to: end.number(at: frame) / 100)
            case let .fill(paint, opacity):
                let shading = paint.shading(opacity: opacity.number(at: frame) / 100, colors: colors)
                steps.append { [path] in context.fill(path, with: shading) }
            case let .stroke(paint, width, opacity):
                let shading = paint.shading(opacity: opacity.number(at: frame) / 100, colors: colors)
                let style = StrokeStyle(lineWidth: width.number(at: frame), lineCap: .round, lineJoin: .round)
                steps.append { [path] in context.stroke(path, with: shading, style: style) }
            case let .group(shapes, transform):
                steps.append {
                    var context = context
                    transform.apply(to: &context, at: frame)
                    guard context.opacity > 0 else { return }
                    draw(shapes, in: context, at: frame, colors: colors)
                }
            }
        }
        for step in steps.reversed() {
            step()
        }
    }

    private static func centered(_ center: CGPoint, _ size: CGSize) -> CGRect {
        CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    // Starts at the top right corner and runs clockwise, which is where Lottie starts a trim.
    private static func rectangle(_ rect: CGRect, radius: CGFloat) -> Path {
        let radius = min(radius, rect.width / 2, rect.height / 2)
        let corners = [
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY)
        ]
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY + radius))
        for (index, corner) in corners.enumerated() {
            path.addArc(tangent1End: corner, tangent2End: corners[(index + 1) % 4], radius: radius)
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Contents

private struct LottieMarker: Decodable {
    let name: String
    let frame: Double

    private enum CodingKeys: String, CodingKey {
        case name = "cm"
        case frame = "tm"
    }
}

private struct LottieLayer: Decodable {
    let transform: LottieTransform
    let shapes: [LottieShape]
    let clip: Path?

    private enum CodingKeys: String, CodingKey {
        case type = "ty"
        case transform = "ks"
        case shapes
        case masks = "masksProperties"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let masks = try container.decodeIfPresent([LottieMask].self, forKey: .masks) ?? []
        guard try container.decode(Int.self, forKey: .type) == 4, masks.count <= 1,
              masks.allSatisfy({ $0.mode == "a" })
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Only shape layers with at most one additive mask are supported"
            )
        }
        transform = try container.decode(LottieTransform.self, forKey: .transform)
        shapes = try container.decode([LottieShape].self, forKey: .shapes)
        clip = masks.first?.outline.path
    }
}

private struct LottieMask: Decodable {
    let mode: String
    let outline: LottieFixedPath

    private enum CodingKeys: String, CodingKey {
        case mode
        case outline = "pt"
    }
}

private struct LottieTransform: Decodable {
    let anchor: LottieProperty
    let position: LottieProperty
    let scale: LottieProperty
    let rotation: LottieProperty
    let opacity: LottieProperty

    private enum CodingKeys: String, CodingKey {
        case anchor = "a"
        case position = "p"
        case scale = "s"
        case rotation = "r"
        case opacity = "o"
    }

    func apply(to context: inout GraphicsContext, at frame: Double) {
        let anchor = anchor.point(at: frame)
        let position = position.point(at: frame)
        let scale = scale.size(at: frame)
        context.opacity *= opacity.number(at: frame) / 100
        context.translateBy(x: position.x, y: position.y)
        context.rotate(by: .degrees(rotation.number(at: frame)))
        context.scaleBy(x: scale.width / 100, y: scale.height / 100)
        context.translateBy(x: -anchor.x, y: -anchor.y)
    }
}

private indirect enum LottieShape: Decodable {
    case rectangle(center: LottieProperty, size: LottieProperty, radius: LottieProperty)
    case ellipse(center: LottieProperty, size: LottieProperty)
    case path(Path)
    case trim(start: LottieProperty, end: LottieProperty)
    case fill(LottiePaint, opacity: LottieProperty)
    case stroke(LottiePaint, width: LottieProperty, opacity: LottieProperty)
    case group([LottieShape], LottieTransform)

    private enum CodingKeys: String, CodingKey {
        case type = "ty"
        case position = "p"
        case size = "s"
        case radius = "r"
        case path = "ks"
        case end = "e"
        case color = "c"
        case opacity = "o"
        case width = "w"
        case items = "it"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func property(_ key: CodingKeys) throws -> LottieProperty {
            try container.decode(LottieProperty.self, forKey: key)
        }
        switch try container.decode(String.self, forKey: .type) {
        case "rc":
            self = try .rectangle(center: property(.position), size: property(.size), radius: property(.radius))
        case "el":
            self = try .ellipse(center: property(.position), size: property(.size))
        case "sh":
            self = try .path(container.decode(LottieFixedPath.self, forKey: .path).path)
        case "tm":
            self = try .trim(start: property(.size), end: property(.end))
        case "fl":
            self = try .fill(container.decode(LottiePaint.self, forKey: .color), opacity: property(.opacity))
        case "st":
            self = try .stroke(
                container.decode(LottiePaint.self, forKey: .color),
                width: property(.width),
                opacity: property(.opacity)
            )
        case "gr":
            self = try Self.group(in: container)
        case let type:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Shape \(type) is not supported"
            )
        }
    }

    private static func group(in container: KeyedDecodingContainer<CodingKeys>) throws -> LottieShape {
        var shapes: [LottieShape] = []
        var transform: LottieTransform?
        for item in try container.decode([LottieGroupItem].self, forKey: .items) {
            switch item {
            case let .shape(shape): shapes.append(shape)
            case let .transform(placement): transform = placement
            }
        }
        guard let transform else {
            throw DecodingError.dataCorruptedError(
                forKey: .items,
                in: container,
                debugDescription: "A group has no transform"
            )
        }
        return .group(shapes, transform)
    }
}

private enum LottieGroupItem: Decodable {
    case shape(LottieShape)
    case transform(LottieTransform)

    private enum CodingKeys: String, CodingKey {
        case type = "ty"
    }

    init(from decoder: any Decoder) throws {
        let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .type)
        self = try type == "tr" ? .transform(LottieTransform(from: decoder)) : .shape(LottieShape(from: decoder))
    }
}

private struct LottiePaint: Decodable {
    let color: Color
    let slot: String?

    private enum CodingKeys: String, CodingKey {
        case color = "k"
        case slot = "sid"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let parts = try container.decode([Double].self, forKey: .color)
        guard parts.count >= 3 else {
            throw DecodingError.dataCorruptedError(
                forKey: .color,
                in: container,
                debugDescription: "A color needs three parts"
            )
        }
        color = Color(.sRGB, red: parts[0], green: parts[1], blue: parts[2])
        slot = try container.decodeIfPresent(String.self, forKey: .slot)
    }

    func shading(opacity: Double, colors: [String: Color]) -> GraphicsContext.Shading {
        .color((slot.flatMap { colors[$0] } ?? color).opacity(opacity))
    }
}

private struct LottieFixedPath: Decodable {
    let path: Path

    private enum CodingKeys: String, CodingKey {
        case outline = "k"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let outline = try container.decode(LottieOutline.self, forKey: .outline)
        let count = outline.points.count
        guard count > 1, outline.arriving.count == count, outline.leaving.count == count,
              (outline.points + outline.arriving + outline.leaving).allSatisfy({ $0.count == 2 })
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .outline,
                in: container,
                debugDescription: "A path needs two or more points with both tangents"
            )
        }
        func point(_ index: Int, _ tangents: [[Double]]? = nil) -> CGPoint {
            CGPoint(
                x: outline.points[index][0] + (tangents?[index][0] ?? 0),
                y: outline.points[index][1] + (tangents?[index][1] ?? 0)
            )
        }
        var path = Path()
        path.move(to: point(0))
        for index in 1 ..< (outline.isClosed ? count + 1 : count) {
            path.addCurve(
                to: point(index % count),
                control1: point(index - 1, outline.leaving),
                control2: point(index % count, outline.arriving)
            )
        }
        if outline.isClosed {
            path.closeSubpath()
        }
        self.path = path
    }
}

private struct LottieOutline: Decodable {
    let isClosed: Bool
    let points: [[Double]]
    let arriving: [[Double]]
    let leaving: [[Double]]

    private enum CodingKeys: String, CodingKey {
        case isClosed = "c"
        case points = "v"
        case arriving = "i"
        case leaving = "o"
    }
}

// MARK: - Values over time

// A number or pair of numbers, fixed or keyframed. Single numbers fill both parts.
struct LottieProperty: Decodable {
    private enum CodingKeys: String, CodingKey {
        case animated = "a"
        case value = "k"
    }

    private let fixed: SIMD2<Double>
    private let keyframes: [LottieKeyframe]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decode(Int.self, forKey: .animated) == 1 {
            keyframes = try container.decode([LottieKeyframe].self, forKey: .value)
            guard let first = keyframes.first else {
                throw DecodingError.dataCorruptedError(
                    forKey: .value,
                    in: container,
                    debugDescription: "An animated value has no keyframes"
                )
            }
            fixed = first.value
        } else {
            keyframes = []
            fixed = try (try? container.decode(Double.self, forKey: .value)).map { SIMD2(repeating: $0) }
                ?? pair(container.decode([Double].self, forKey: .value))
        }
    }

    func value(at frame: Double) -> SIMD2<Double> {
        guard let index = keyframes.lastIndex(where: { $0.time <= frame }) else { return fixed }
        let current = keyframes[index]
        guard let ease = current.ease, index + 1 < keyframes.count else { return current.value }
        let next = keyframes[index + 1]
        let progress = ease.value(at: (frame - current.time) / (next.time - current.time))
        return current.value + (next.value - current.value) * progress
    }

    func number(at frame: Double) -> Double {
        value(at: frame).x
    }

    func point(at frame: Double) -> CGPoint {
        let value = value(at: frame)
        return CGPoint(x: value.x, y: value.y)
    }

    func size(at frame: Double) -> CGSize {
        let value = value(at: frame)
        return CGSize(width: value.x, height: value.y)
    }
}

private struct LottieKeyframe: Decodable {
    let time: Double
    let value: SIMD2<Double>
    let ease: UnitCurve?

    private enum CodingKeys: String, CodingKey {
        case time = "t"
        case value = "s"
        case hold = "h"
        case leaving = "o"
        case arriving = "i"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try container.decode(Double.self, forKey: .time)
        value = try pair(container.decode([Double].self, forKey: .value))
        guard try container.decodeIfPresent(Int.self, forKey: .hold) != 1 else {
            ease = nil
            return
        }
        let leaving = try container.decode(LottieHandle.self, forKey: .leaving)
        let arriving = try container.decode(LottieHandle.self, forKey: .arriving)
        ease = .bezier(startControlPoint: leaving.point, endControlPoint: arriving.point)
    }
}

private struct LottieHandle: Decodable {
    let x: [Double]
    let y: [Double]

    var point: UnitPoint {
        UnitPoint(x: x.first ?? 0, y: y.first ?? 0)
    }
}

private func pair(_ values: [Double]) -> SIMD2<Double> {
    SIMD2(values.first ?? 0, values.count > 1 ? values[1] : values.first ?? 0)
}
