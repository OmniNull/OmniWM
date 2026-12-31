// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsBorderPicture: View, Equatable {
    let border: BorderConfig

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        return Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let rounding = min(14, size.height / 6)
            context.drawBackdrop(ready ? .wallpaper : nil, in: bounds, radius: rounding)
            let inset = min(size.width, size.height) * 0.2
            let corner = CGRect(
                x: inset, y: inset, width: size.width * 1.3, height: size.height * 1.4
            )
            let radius = inset * 0.65
            context.drawBorder(border, frame: corner, radius: radius)
            context.drawWindow(corner, radius: radius, artwork: .editor, ready: ready)
        }
        .accessibilityHidden(true)
    }
}

extension GraphicsContext {
    func drawBorder(_ border: BorderConfig, frame: CGRect, radius: CGFloat) {
        guard border.enabled, border.width > 0 else { return }
        let width = border.width
        let paint: Shading
        if let gradient = border.gradient, gradient.enabled {
            let forward = gradient.direction == .topLeftToBottomRight
            paint = .linearGradient(
                Gradient(colors: [gradient.start.swiftUIColor, gradient.end.swiftUIColor]),
                startPoint: CGPoint(x: forward ? frame.minX : frame.maxX, y: frame.minY),
                endPoint: CGPoint(x: forward ? frame.maxX : frame.minX, y: frame.maxY)
            )
        } else {
            paint = .color(border.color.swiftUIColor)
        }
        if let glow = border.glow, glow.enabled, glow.opacity > 0, glow.radius > 0 {
            let padding = BorderConfig.renderPadding(glow: glow, scale: environment.displayScale)
            var halo = self
            halo.opacity = glow.opacity
            halo.addFilter(.blur(radius: padding / 2))
            halo.stroke(
                Path(roundedRect: frame.insetBy(dx: -width, dy: -width), cornerRadius: radius + width),
                with: glow.color.map { .color($0.swiftUIColor) } ?? paint, lineWidth: padding
            )
        }
        stroke(
            Path(roundedRect: frame.insetBy(dx: -width / 2, dy: -width / 2), cornerRadius: radius + width / 2),
            with: paint, lineWidth: width
        )
    }
}
