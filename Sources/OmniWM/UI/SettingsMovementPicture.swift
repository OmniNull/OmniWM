// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsMovementPicture: View, Equatable {
    let feel: MotionFeel
    let isEnabled: Bool
    var compact = false

    static func position(of feel: MotionFeel) -> UnitPoint {
        switch feel {
        case .gentle: UnitPoint(x: 0.15, y: 0.64)
        case .balanced: .center
        case .lively: UnitPoint(x: 0.15, y: 0.36)
        case .snappy: UnitPoint(x: 0.85, y: 0.36)
        case .crisp: UnitPoint(x: 0.85, y: 0.64)
        }
    }

    static func feel(at point: UnitPoint) -> MotionFeel {
        func distance(to spot: MotionFeel) -> CGFloat {
            let center = position(of: spot)
            let dx = center.x - point.x
            let dy = center.y - point.y
            return dx * dx + dy * dy
        }
        let corner: MotionFeel = point.x < 0.5
            ? (point.y < 0.5 ? .lively : .gentle)
            : (point.y < 0.5 ? .snappy : .crisp)
        return distance(to: .balanced) <= distance(to: corner) ? .balanced : corner
    }

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let field = Path(roundedRect: bounds, cornerRadius: min(14, size.height / 5))
            context.fill(field, with: .linearGradient(
                Self.top, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
            ))
            context.fill(field, with: .linearGradient(
                Self.bottom, startPoint: CGPoint(x: 0, y: size.height), endPoint: CGPoint(x: size.height * 0.35, y: 0)
            ))
            context.fill(field, with: .radialGradient(
                Self.sunset, center: CGPoint(x: size.width, y: size.height),
                startRadius: 0, endRadius: size.height * 1.15
            ))
            if context.environment.colorScheme == .light {
                context.fill(field, with: .color(.black.opacity(0.09)))
            }
            if compact {
                let spot = Self.position(of: feel)
                let radius = size.height * 0.18
                context.fill(Path(ellipseIn: CGRect(
                    x: spot.x * size.width - radius, y: spot.y * size.height - radius,
                    width: 2 * radius, height: 2 * radius
                )), with: .color(.white))
                return
            }
            let unit = min(1, size.width / 194, size.height / 80)
            for (spot, name) in Self.spots {
                let position = Self.position(of: spot)
                let center = CGPoint(x: position.x * size.width, y: position.y * size.height)
                let label = Text(name)
                    .font(.system(size: unit * 11, weight: spot == feel ? .bold : .medium))
                    .foregroundStyle(.white)
                context.draw(label, at: CGPoint(x: center.x, y: center.y + (position.y < 0.5 ? -18 : 18) * unit))
                let radius = (spot == feel ? 9 : 2.5) * unit
                let dot = Path(ellipseIn: CGRect(
                    x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius
                ))
                var layer = context
                if spot == feel { layer.addFilter(.shadow(color: .black.opacity(0.36), radius: 4, y: 2)) }
                layer.fill(dot, with: .color(.white.opacity(spot == feel ? 1 : 0.52)))
            }
        }
        .saturation(isEnabled ? 1 : 0)
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityHidden(true)
    }

    private static let spots = MotionFeel.allCases.map { ($0, $0.rawValue.capitalized) }
    private static let top = Gradient(colors: [
        Color(red: 0.35, green: 0.26, blue: 0.86),
        Color(red: 0.93, green: 0.26, blue: 0.5)
    ])
    private static let bottom = Gradient(colors: [Color(red: 0.08, green: 0.33, blue: 0.66), .clear])
    private static let sunset = Gradient(colors: [Color(red: 1, green: 0.59, blue: 0.16), .clear])
}
