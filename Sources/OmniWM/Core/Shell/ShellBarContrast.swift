// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMShellCore

enum ShellBarContrast: Equatable {
    case light, dark

    init(background: CGColor) {
        self = ShellRGBA(background).luminance > 0.179 ? .light : .dark
    }

    private var gray: CGFloat {
        self == .light ? 1 : 0
    }

    private static let lightGround = 0.48
    private static let darkGround = 0.08

    func gradientStops(opacity: Double) -> [(location: CGFloat, color: CGColor)] {
        let strength = CGFloat(min(max(opacity, 0), 1))
        return [
            (0, CGColor(srgbRed: gray, green: gray, blue: gray, alpha: strength)),
            (0.45, CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 0.65 * strength)),
            (1, CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 0))
        ]
    }

    static let shadowRadius: CGFloat = 1.25

    var glyphShadow: CGColor {
        CGColor(srgbRed: gray, green: gray, blue: gray, alpha: self == .light ? 0.68 : 0.62)
    }

    func adjust(_ colors: inout [CGColor]) {
        // Reserve headroom for text drawn over the partially transparent gradient.
        let ground = self == .light ? Self.lightGround : Self.darkGround
        let roles: [ShellRole] = [
            .foreground, .secondaryForeground, .mutedForeground, .accent, .success, .warning, .error, .focus,
            .red, .orange, .yellow, .green, .mint, .teal, .cyan, .blue, .indigo, .purple, .pink, .brown, .gray,
            .secondaryAccent, .tertiaryAccent
        ]
        for role in roles {
            let ratio: Double = switch role {
            case .foreground: 6.5
            case .secondaryForeground: 5
            default: ShellRGBA.readableTextContrast
            }
            colors[role.rawValue] = Self.ink(colors[role.rawValue], on: ground, minimumRatio: ratio)
        }
        // The focused workspace number is drawn directly on the corrected accent.
        colors[ShellRole.accentForeground.rawValue] = Self.ink(
            colors[ShellRole.accentForeground.rawValue], on: ShellRGBA(colors[ShellRole.accent.rawValue]).luminance,
            minimumRatio: ShellRGBA.readableTextContrast
        )
    }

    private static func ink(_ original: CGColor, on ground: Double, minimumRatio: Double) -> CGColor {
        var ink = ShellRGBA(original)
        ink.alpha = 1
        let gray = ground > 0.179 ? 0.0 : 1.0
        let target = ShellRGBA(red: gray, green: gray, blue: gray)
        // Move only as far toward black or white as the role needs.
        for step in 0 ... 100 {
            let candidate = ink.mixed(with: target, Double(step) / 100)
            let luminance = candidate.luminance
            if (max(luminance, ground) + 0.05) / (min(luminance, ground) + 0.05) >= minimumRatio {
                return candidate.cgColor
            }
        }
        return target.cgColor
    }
}

extension ShellWidgetSurface {
    func barGlyphShadow(_ handle: ElementHandle, paint: Paint) -> CGColor? {
        guard palette.barContrast != nil, !paint.shadow.isVisible, paint.shadowRadius == 0,
              paint.material == 0, !paint.gradientSpecified else { return nil }
        let ink: CGColor?
        switch layout.core.kind(of: handle) {
        case .label,
             .symbol,
             .image:
            // A layer with a background or an outline casts a rectangular shadow.
            guard !paint.fill.isVisible, !paint.stroke.isVisible else { return nil }
            ink = palette.color(layout.core.content(of: handle).color, default: .foreground)
        case .path:
            ink = palette.color(paint.stroke) ?? palette.color(paint.fill)
        default:
            return nil
        }
        guard let ink else { return nil }
        return ShellRGBA(ink).luminance > 0.179 ? ShellBarContrast.dark.glyphShadow : ShellBarContrast.light.glyphShadow
    }
}
