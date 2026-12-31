// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import QuartzCore

struct OverviewNotice: Equatable {
    let text: String
    var offersUndo = false
}

@MainActor
final class OverviewNoticeLayer {
    static let undoLabel = "Undo"
    private static let visibleKey = "overview.notice"
    private static let fade: CFTimeInterval = 0.2
    private static let readingTime: CFTimeInterval = 4.2

    let root = CALayer()
    private let text = OverviewRenderer.textLayer(size: 15, color: CGColor(gray: 1, alpha: 1))
    private let button = CALayer()
    private let buttonText = OverviewRenderer.textLayer(size: 13, color: CGColor(gray: 0, alpha: 1), alignment: .center)
    private(set) var notice: OverviewNotice?

    init() {
        root.opacity = 0
        root.borderWidth = 1
        button.addSublayer(buttonText)
        buttonText.string = Self.undoLabel
        for layer in [text, button] { root.addSublayer(layer) }
    }

    func show(
        _ notice: OverviewNotice,
        layout: OverviewLayout,
        palette: OverviewRenderPalette,
        contentsScale: CGFloat
    ) {
        self.notice = notice
        let shown = root.animation(forKey: Self.visibleKey) == nil ? 0 : root.presentation()?.opacity ?? 0
        OverviewRenderer.withoutAnimation {
            draw(notice, layout: layout, palette: palette, contentsScale: contentsScale)
        }
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        let duration = Self.readingTime + Self.fade * 2
        animation.values = [shown, 1, 1, 0]
        animation.keyTimes = [0, Self.fade / duration, 1 - Self.fade / duration, 1].map { NSNumber(value: $0) }
        animation.duration = duration
        root.add(animation, forKey: Self.visibleKey)
    }

    func hide() {
        notice = nil
        root.removeAnimation(forKey: Self.visibleKey)
    }

    func offersUndo(at point: CGPoint) -> Bool {
        guard root.animation(forKey: Self.visibleKey) != nil, !button.isHidden else { return false }
        return button.frame.offsetBy(dx: root.frame.minX, dy: root.frame.minY).contains(point)
    }

    private func draw(
        _ notice: OverviewNotice, layout: OverviewLayout, palette: OverviewRenderPalette, contentsScale: CGFloat
    ) {
        let unit = layout.metrics.unit
        let height = 38 * unit
        root.backgroundColor = palette.style.plate
        root.borderColor = palette.style.barBorder
        root.cornerRadius = height / 2
        text.setFont(.systemFont(ofSize: 14.5 * unit, weight: .medium))
        text.string = notice.text
        text.foregroundColor = palette.style.text
        buttonText.setFont(.systemFont(ofSize: 13 * unit, weight: .bold))
        buttonText.foregroundColor = OverviewRenderStyle.ink(on: palette.selectedBorder)
        for layer in [text, buttonText] { layer.contentsScale = contentsScale }
        button.isHidden = !notice.offersUndo
        button.backgroundColor = palette.selectedBorder
        button.cornerRadius = 13 * unit
        let buttonWidth = notice.offersUndo ? buttonText.naturalWidth + 23 * unit : 0
        let widest = layout.viewportFrame.width - layout.metrics.edge * 2
        let textWidth = min(text.naturalWidth, widest - 36 * unit - (buttonWidth > 0 ? buttonWidth + 14 * unit : 0))
        text.centerVertically(in: CGRect(x: 18 * unit, y: 0, width: textWidth, height: height))
        button.frame = CGRect(
            x: text.frame.maxX + 14 * unit, y: (height - 26 * unit) / 2, width: buttonWidth, height: 26 * unit
        )
        buttonText.centerVertically(in: button.bounds)
        let width = notice.offersUndo ? button.frame.maxX + 7 * unit : text.frame.maxX + 18 * unit
        root.frame = CGRect(
            x: layout.viewportFrame.midX - width / 2, y: layout.viewportFrame.minY + 26 * unit,
            width: width, height: height
        )
    }
}
