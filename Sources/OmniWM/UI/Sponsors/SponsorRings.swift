// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct SponsorRings: Equatable {
    struct Seat: Equatable {
        let center: CGPoint
        let inward: CGVector
    }

    static let size = CGSize(width: 616, height: 792)
    static let center = CGPoint(x: size.width / 2, y: 340)
    static let outerEdge: CGFloat = 302
    static let largestFace: CGFloat = 36
    private static let shapes: [(rim: CGFloat, innerEdge: CGFloat)] = [
        (237, 232),
        (220, 227),
        (210, 216),
        (204, 209),
        (200, 204)
    ]
    private static let gap: CGFloat = 0.13

    let rim: CGFloat
    let face: CGFloat
    let radii: [CGFloat]
    let seats: [Seat]

    var letterScale: CGFloat {
        rim / Self.shapes[0].rim
    }

    var chosenFace: CGFloat {
        max(face * 1.17, 24)
    }

    init(count: Int) {
        var layout = Layout(rings: 1)
        while layout.capacity < count { layout = Layout(rings: layout.radii.count + 1) }
        rim = layout.rim
        face = layout.face
        radii = layout.radii
        seats = Self.seats(for: count, on: layout.radii)
    }

    private struct Layout {
        let rim: CGFloat
        let face: CGFloat
        let radii: [CGFloat]
        let capacity: Int

        init(rings: Int) {
            let shape = shapes[min(rings, shapes.count) - 1]
            let pitch = (outerEdge - shape.innerEdge) / CGFloat(rings)
            let face = min(pitch / (1 + gap), largestFace)
            let radii = (0 ..< rings).map { outerEdge - pitch * (CGFloat(rings - $0) - 0.5) }
            rim = shape.rim
            self.face = face
            self.radii = radii
            capacity = radii.map { Int(2 * .pi * $0 / (face * (1 + gap))) }.reduce(0, +)
        }
    }

    private static func seats(for count: Int, on radii: [CGFloat]) -> [Seat] {
        let length = radii.reduce(0, +)
        var left = count
        var turns: [(turn: CGFloat, radius: CGFloat)] = []
        for (ring, radius) in radii.enumerated() {
            let share = ring == radii.count - 1 ? left : Int((CGFloat(count) * radius / length).rounded())
            left -= share
            let start: CGFloat = ring.isMultiple(of: 2) ? 0 : 0.5
            turns += (0 ..< share).map { ((CGFloat($0) + start) / CGFloat(share), radius) }
        }
        return turns.sorted { ($0.turn, $0.radius) < ($1.turn, $1.radius) }.map { turn, radius in
            let angle = (turn - 0.25) * 2 * .pi
            let outward = CGVector(dx: cos(angle), dy: sin(angle))
            return Seat(
                center: CGPoint(x: center.x + outward.dx * radius, y: center.y + outward.dy * radius),
                inward: CGVector(dx: -outward.dx, dy: -outward.dy)
            )
        }
    }
}
