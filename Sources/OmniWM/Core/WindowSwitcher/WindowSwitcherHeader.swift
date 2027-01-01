// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WindowSwitcherHeader: NSView {
    private struct Texts {
        let name: CATextLayer
        let app: CATextLayer
        let workspace: CATextLayer

        var all: [CATextLayer] {
            [name, app, workspace]
        }
    }

    private static let nameSize: (usual: CGFloat, smallest: CGFloat) = (30, 19)
    private static let textStart: CGFloat = 98

    private let icon = WindowSwitcherStyle.layer()
    private let badge = WindowSwitcherStyle.layer()
    private var texts: Texts?
    private(set) var name: WindowSwitcherName?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(icon)
        layer?.addSublayer(badge)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show(
        _ item: WindowSwitcherItem?,
        name: WindowSwitcherName?,
        badge image: NSImage?,
        trailing: CGFloat,
        style: WindowSwitcherStyle
    ) {
        let texts = texts ?? makeTexts(style)
        self.name = name
        for part in [icon, badge] + texts.all { part.isHidden = item == nil }
        guard let item, let name, let image else { return }
        icon.contents = item.icon
        icon.frame = CGRect(x: 18, y: bounds.height - 84, width: 72, height: 72)
        let width = trailing - 16 - Self.textStart
        var line = style.attributed(name, size: Self.nameSize.usual, weight: .semibold)
        let needed = line.size().width
        if needed > width {
            let fitting = max(Self.nameSize.smallest, (Self.nameSize.usual * width / needed).rounded(.down))
            line = style.attributed(name, size: fitting, weight: .semibold)
        }
        let height = line.size().height.rounded(.up)
        texts.name.show(line)
        texts.name.frame = CGRect(x: Self.textStart, y: bounds.height - 36 - height / 2, width: width, height: height)

        let app = style.label(item.appName, size: 15)
        let appSize = app.size()
        let middle = bounds.height - 68
        texts.app.show(app)
        texts.app.frame = CGRect(
            x: Self.textStart + 1, y: middle - appSize.height / 2,
            width: min(appSize.width.rounded(.up) + 1, width / 2), height: appSize.height
        )
        badge.contents = image
        badge.frame = CGRect(
            x: texts.app.frame.maxX + 12, y: middle - image.size.height / 2,
            width: image.size.width, height: image.size.height
        )
        texts.workspace.show(style.label(item.workspace.title, size: 15))
        texts.workspace.frame = CGRect(
            x: badge.frame.maxX + 7, y: texts.app.frame.minY,
            width: max(0, trailing - 16 - badge.frame.maxX - 7), height: appSize.height
        )
    }

    func forgetStyle() {
        for text in texts?.all ?? [] { text.removeFromSuperlayer() }
        texts = nil
    }

    private func makeTexts(_ style: WindowSwitcherStyle) -> Texts {
        let made = Texts(name: style.textLayer(), app: style.textLayer(), workspace: style.textLayer())
        for text in made.all { layer?.addSublayer(text) }
        texts = made
        return made
    }
}
