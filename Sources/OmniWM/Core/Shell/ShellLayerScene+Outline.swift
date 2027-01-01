// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import QuartzCore

extension ShellLayerScene {
    struct BoxStyle {
        let fill: CGColor?
        var border: CGColor?
        var borderWidth: CGFloat
        let radius: CGFloat
    }

    static func cut(_ radius: CGFloat, to size: CGSize) -> CGFloat {
        min(radius, min(size.width, size.height) / 2)
    }

    func boxStyle(_ slot: Int32, _ paint: ShellLayerPaint, fill: CGColor?, on layer: CALayer) -> BoxStyle {
        var style = BoxStyle(
            fill: fill, border: paint.border, borderWidth: paint.borderWidth,
            radius: paint.radius == radii[slot] ?? 0
                ? layer.cornerRadius : Self.cut(paint.radius, to: paint.frameSize ?? layer.bounds.size)
        )
        let pixels = paint.borderWidth * scale
        let whole = pixels.rounded(.up)
        if whole - pixels == 0.5, let color = paint.border {
            style.border = color.copy(alpha: color.alpha * pixels / whole)
            style.borderWidth = whole / scale
        }
        return style
    }

    func round(_ layer: CALayer, by asked: CGFloat, to size: CGSize, animation: ShellAnimation?) {
        let radius = Self.cut(asked, to: size)
        guard radius != layer.cornerRadius || layer.bounds.size != size || layer
            .animation(forKey: "cornerRadius") != nil
        else { return }
        if let animation, radius != asked || layer.cornerRadius != asked {
            let shown = layer.presentation() ?? layer
            let isPill = max(radius, Self.cut(asked, to: shown.bounds.size)) < asked
            add(
                animation, to: layer, "cornerRadius", from: radius == asked ? asked : shown.cornerRadius,
                to: isPill ? radius : asked,
                changed: shown.bounds.size != size && shown.cornerRadius != radius
            )
        }
        layer.cornerRadius = radius
    }
}
