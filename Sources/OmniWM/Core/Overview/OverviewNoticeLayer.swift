// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import QuartzCore

struct OverviewNotice: Equatable {
    enum Button: String {
        case undo = "Undo"
        case pictures = "Show Pictures…"
        case restart = "Restart OmniWM"
        case notNow = "Not Now"
    }

    static let pictures = OverviewNotice(
        text: "You see app icons because pictures of your windows are off.", buttons: [.pictures, .notNow], stays: true
    )
    static let picturesAfterRestart = OverviewNotice(
        text: "Pictures of your windows start after a restart of OmniWM.", buttons: [.restart, .notNow], stays: true
    )

    static func aboutPictures(
        _ access: @autoclosure () -> PrivacyAnswer, whilePracticing: Bool, offerDeclined: Bool
    ) -> OverviewNotice? {
        guard whilePracticing || !offerDeclined else { return nil }
        let answer = access()
        guard answer != .granted else { return nil }
        let notice = answer == .afterRestart ? picturesAfterRestart : pictures
        return whilePracticing ? OverviewNotice(text: notice.text, stays: true) : notice
    }

    let text: String
    var buttons: [Button] = []
    var stays = false
}

@MainActor
final class OverviewNoticeLayer {
    private static let visibleKey = "overview.notice"
    private static let fade: CFTimeInterval = 0.2
    private static let readingTime: CFTimeInterval = 4.2

    @MainActor private struct Choice {
        let plate = CALayer()
        let text = OverviewRenderer.textLayer(size: 13, color: CGColor(gray: 0, alpha: 1), alignment: .center)
    }

    let root = CALayer()
    private let text = OverviewRenderer.textLayer(size: 15, color: CGColor(gray: 1, alpha: 1))
    private let choices = [Choice(), Choice()]
    private(set) var notice: OverviewNotice?

    init() {
        root.opacity = 0
        root.borderWidth = 1
        root.addSublayer(text)
        for choice in choices {
            choice.plate.addSublayer(choice.text)
            root.addSublayer(choice.plate)
        }
    }

    private var isShown: Bool {
        root.opacity > 0 || root.animation(forKey: Self.visibleKey) != nil
    }

    func show(
        _ notice: OverviewNotice,
        layout: OverviewLayout,
        palette: OverviewRenderPalette,
        contentsScale: CGFloat
    ) {
        let shown = isShown ? root.presentation()?.opacity ?? root.opacity : 0
        self.notice = notice
        OverviewRenderer.withoutAnimation {
            root.opacity = notice.stays ? 1 : 0
            draw(notice, layout: layout, palette: palette, contentsScale: contentsScale)
        }
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        if notice.stays {
            animation.values = [shown, 1]
            animation.duration = Self.fade
        } else {
            let duration = Self.readingTime + Self.fade * 2
            animation.values = [shown, 1, 1, 0]
            animation.keyTimes = [0, Self.fade / duration, 1 - Self.fade / duration, 1].map { NSNumber(value: $0) }
            animation.duration = duration
        }
        root.add(animation, forKey: Self.visibleKey)
    }

    func hide() {
        notice = nil
        OverviewRenderer.withoutAnimation { root.opacity = 0 }
        root.removeAnimation(forKey: Self.visibleKey)
    }

    func button(at point: CGPoint) -> OverviewNotice.Button? {
        guard isShown, let notice else { return nil }
        return zip(choices, notice.buttons).first { choice, _ in
            choice.plate.frame.offsetBy(dx: root.frame.minX, dy: root.frame.minY).contains(point)
        }?.1
    }

    private func draw(
        _ notice: OverviewNotice, layout: OverviewLayout, palette: OverviewRenderPalette, contentsScale: CGFloat
    ) {
        let unit = layout.metrics.unit
        let height = 38 * unit
        root.backgroundColor = notice.stays ? palette.style.plate.copy(alpha: 1) : palette.style.plate
        root.borderColor = palette.style.barBorder
        root.cornerRadius = height / 2
        text.setFont(.systemFont(ofSize: 14.5 * unit, weight: .medium))
        text.string = notice.text
        text.foregroundColor = palette.style.text
        text.contentsScale = contentsScale
        var widths: [CGFloat] = []
        for (index, choice) in choices.enumerated() {
            let button = notice.buttons.indices.contains(index) ? notice.buttons[index] : nil
            choice.plate.isHidden = button == nil
            guard let button else { continue }
            choice.plate.backgroundColor = index == 0 ? palette.selectedBorder : nil
            choice.plate.cornerRadius = 13 * unit
            choice.text.setFont(.systemFont(ofSize: 13 * unit, weight: .bold))
            choice.text.foregroundColor = index == 0
                ? OverviewRenderStyle.ink(on: palette.selectedBorder) : palette.style.text
            choice.text.contentsScale = contentsScale
            choice.text.string = button.rawValue
            widths.append(choice.text.naturalWidth + 23 * unit)
        }
        let buttonsWidth = widths.reduce(0, +) + (widths.isEmpty ? 0 : 14 * unit)
        let widest = layout.viewportFrame.width - layout.metrics.edge * 2
        let textWidth = min(text.naturalWidth, widest - 36 * unit - buttonsWidth)
        text.centerVertically(in: CGRect(x: 18 * unit, y: 0, width: textWidth, height: height))
        var end = text.frame.maxX + 14 * unit
        for (choice, width) in zip(choices, widths) {
            choice.plate.frame = CGRect(x: end, y: (height - 26 * unit) / 2, width: width, height: 26 * unit)
            choice.text.centerVertically(in: choice.plate.bounds)
            end += width
        }
        let width = widths.isEmpty ? text.frame.maxX + 18 * unit : end + 7 * unit
        root.frame = CGRect(
            x: layout.viewportFrame.midX - width / 2, y: layout.viewportFrame.minY + 26 * unit,
            width: width, height: height
        )
    }
}
