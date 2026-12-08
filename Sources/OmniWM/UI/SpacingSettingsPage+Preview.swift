// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SpacingSettingsPreview: View {
    let gaps: ResolvedGapSettings
    let menuBarInset: CGFloat
    @Binding var fullscreen: Bool

    private let windowColor = Color.accentColor
    private let marginColor = Color.secondary.opacity(0.15)

    var body: some View {
        GroupBox("Preview") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Preview layout", selection: $fullscreen) {
                    Text("Tiled").tag(false)
                    Text("OmniWM Full Screen").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Canvas { context, size in
                    draw(in: context, size: size)
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: 350)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)

                HStack(spacing: 12) {
                    legend("Window area", color: windowColor.opacity(0.28))
                    legend("Outer margin", color: marginColor)
                }
                SettingsCaption(
                    "Window placement also depends on macOS available space, Workspace Bar reservations, and the layout engine."
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func legend(_ label: String, color: Color) -> some View {
        Label {
            Text(label)
        } icon: {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .overlay {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Color.secondary.opacity(0.45))
                }
                .frame(width: 11, height: 11)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        guard size.width > 2, size.height > 2 else { return }
        let display = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
        let scale = display.width / 360
        let frame = RoundedRectangle(cornerRadius: 8).path(in: display)
        context.fill(frame, with: .color(marginColor))
        var clipped = context
        clipped.clip(to: frame)

        let menuBar = CGRect(x: display.minX, y: display.minY, width: display.width, height: menuBarInset * scale)
        clipped.fill(Path(menuBar), with: .color(.secondary.opacity(0.24)))

        let area = windowArea(in: display, scale: scale)
        if fullscreen {
            drawWindow(area, in: clipped, opacity: 0.28)
        } else {
            let gap = min(area.width, gaps.innerGap * scale)
            let width = (area.width - gap) / 2
            let tile = CGRect(x: area.minX, y: area.minY, width: width, height: area.height)
            drawWindow(tile, in: clipped, opacity: 0.28)
            drawWindow(tile.offsetBy(dx: width + gap, dy: 0), in: clipped, opacity: 0.17)
        }
        context.stroke(frame, with: .color(.secondary.opacity(0.55)), lineWidth: 1)
    }

    private func windowArea(in display: CGRect, scale: CGFloat) -> CGRect {
        let keepMargins = !fullscreen || gaps.fullscreenUsesOuterGaps
        let left = keepMargins ? max(0, gaps.outerGapLeft) * scale : 0
        let right = keepMargins ? max(0, gaps.outerGapRight) * scale : 0
        let bottom = keepMargins ? max(0, gaps.outerGapBottom) * scale : 0
        let top = max(menuBarInset, keepMargins ? gaps.outerGapTop : 0) * scale
        return CGRect(
            x: display.minX + left,
            y: display.minY + top,
            width: max(0, display.width - left - right),
            height: max(0, display.height - top - bottom)
        )
    }

    private func drawWindow(_ rect: CGRect, in context: GraphicsContext, opacity: Double) {
        guard rect.width > 1, rect.height > 1 else { return }
        let frame = RoundedRectangle(cornerRadius: 5).path(in: rect)
        context.fill(frame, with: .color(windowColor.opacity(opacity)))
        context.stroke(frame, with: .color(windowColor.opacity(0.8)), lineWidth: 1)
        guard rect.height >= 22, rect.width >= 24 else { return }
        let titleLine = CGRect(x: rect.minX, y: rect.minY + 12, width: rect.width, height: 1)
        context.fill(Path(titleLine), with: .color(windowColor.opacity(0.34)))
        for offset in [5.0, 10.0, 15.0] {
            let dot = CGRect(x: rect.minX + offset, y: rect.minY + 5, width: 2, height: 2)
            context.fill(Path(ellipseIn: dot), with: .color(windowColor.opacity(0.68)))
        }
    }
}
