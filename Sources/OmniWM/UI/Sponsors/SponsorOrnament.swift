// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SponsorOrnament: View {
    let rings: SponsorRings
    let palette: SponsorPalette
    let scale: CGFloat

    private static let dots = 156

    var body: some View {
        Canvas { [rings, palette, scale] context, _ in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: SponsorRings.center.x, y: SponsorRings.center.y)
            context.fill(Self.circle(rings.rim + 5), with: .color(palette.plate))
            for line in Self.lines(rings, palette) {
                context.stroke(Self.circle(line.radius), with: .color(line.color), lineWidth: line.width)
            }
            for dot in 0 ..< Self.dots {
                let angle = Double(dot) / Double(Self.dots) * 2 * .pi
                let isLarge = dot.isMultiple(of: 4)
                context.fill(
                    Self.circle(isLarge ? 1.05 : 0.55).offsetBy(dx: cos(angle) * rings.rim, dy: sin(angle) * rings.rim),
                    with: .color(palette.accent.opacity(isLarge ? 0.76 : 0.52))
                )
            }
            for side in [-1.0, 1] {
                let x = side * (rings.rim - 19)
                context.fill(Self.glint.offsetBy(dx: x, dy: 0), with: .color(palette.accent))
                for y in [-12.0, 12] {
                    context.fill(Self.circle(1.45).offsetBy(dx: x, dy: y), with: .color(palette.accent.opacity(0.7)))
                }
            }
        }
    }

    private struct Line {
        let radius: CGFloat
        let width: CGFloat
        let color: Color
    }

    private nonisolated static func lines(_ rings: SponsorRings, _ palette: SponsorPalette) -> [Line] {
        var lines = [
            Line(radius: 305, width: 0.8, color: palette.foil.opacity(0.51)),
            Line(radius: 301, width: 1.9, color: palette.foil.opacity(0.53)),
            Line(radius: rings.rim + 6, width: 0.68, color: palette.foil.opacity(0.42)),
            Line(radius: rings.rim + 3, width: 0.74, color: palette.accent.opacity(0.35)),
            Line(radius: rings.rim - 3, width: 0.74, color: palette.accent.opacity(0.2))
        ]
        if rings.radii.count == 1 {
            lines.append(Line(radius: 292, width: 1, color: palette.foil.opacity(0.55)))
            lines.append(Line(radius: 295, width: 0.75, color: palette.accent.opacity(0.28)))
        }
        return lines + rings.radii.map { Line(radius: $0, width: 0.8, color: palette.accent.opacity(0.58)) }
    }

    private nonisolated static func circle(_ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
    }

    private nonisolated static let glint = Path { path in
        path.move(to: CGPoint(x: 0, y: -6.7))
        for (x, y) in [(4.83, 0.0), (0, 6.7), (-4.83, 0), (0, -6.7)] {
            path.addQuadCurve(to: CGPoint(x: x, y: y), control: .zero)
        }
    }
}
