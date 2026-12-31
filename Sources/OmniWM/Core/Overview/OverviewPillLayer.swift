// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import QuartzCore

@MainActor
final class OverviewPillLayer {
    struct Content: Equatable {
        var text = ""
        var detail = ""
        var isValid = true
    }

    private static let detailOpacity: Float = 0.72

    let root = CALayer()
    private let icon = CALayer()
    private let label = OverviewRenderer.textLayer(size: 14, color: CGColor(gray: 1, alpha: 1))
    private let detail = OverviewRenderer.textLayer(size: 12, color: CGColor(gray: 1, alpha: 1))
    private var metrics = OverviewMetrics()
    private var accent: CGColor?
    private var style = OverviewRenderStyle.dark
    private(set) var content = Content()

    init() {
        icon.contentsGravity = .resizeAspect
        detail.opacity = Self.detailOpacity
        for layer in [icon, label, detail] { root.addSublayer(layer) }
        root.isHidden = true
    }

    func dress(icon image: CGImage?, palette: OverviewRenderPalette, metrics: OverviewMetrics, contentsScale: CGFloat) {
        self.metrics = metrics
        accent = palette.selectedBorder
        style = palette.style
        icon.contents = image
        label.setFont(.systemFont(ofSize: 14 * metrics.unit, weight: .bold))
        detail.setFont(.systemFont(ofSize: 12 * metrics.unit, weight: .semibold))
        for layer in [icon, label, detail] { layer.contentsScale = contentsScale }
        content = Content()
        root.isHidden = true
    }

    static func height(_ metrics: OverviewMetrics) -> CGFloat {
        34 * metrics.unit
    }

    func show(_ next: Content, widest: CGFloat) {
        guard next != content else { return }
        content = next
        root.isHidden = next.text.isEmpty
        guard !root.isHidden else { return }
        let unit = metrics.unit
        let height = Self.height(metrics)
        let ink = next.isValid ? accent.map(OverviewRenderStyle.ink) : style.text
        root.backgroundColor = next.isValid ? accent : style.plate
        root.cornerRadius = height / 2
        for (layer, text) in [(label, next.text), (detail, next.detail)] {
            layer.string = text
            layer.foregroundColor = ink
        }
        let size = icon.contents == nil ? 0 : 23 * unit
        icon.frame = CGRect(x: 7 * unit, y: (height - size) / 2, width: size, height: size)
        let start = size > 0 ? icon.frame.maxX + 7 * unit : 14 * unit
        let detailWidth = next.detail.isEmpty ? 0 : detail.naturalWidth + 9 * unit
        let width = min(widest - start - detailWidth - 14 * unit, label.naturalWidth)
        label.centerVertically(in: CGRect(x: start, y: 0, width: max(0, width), height: height))
        detail.centerVertically(in: CGRect(
            x: label.frame.maxX + 9 * unit, y: 0, width: max(0, detailWidth - 9 * unit), height: height
        ))
        root.bounds.size = CGSize(width: label.frame.maxX + detailWidth + 14 * unit, height: height)
    }
}
