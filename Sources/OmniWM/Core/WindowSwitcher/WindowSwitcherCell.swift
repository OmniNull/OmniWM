// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WindowSwitcherCell: WindowSwitcherTile {
    private static let iconSize: CGFloat = 54
    private static let iconMiddle: CGFloat = 62

    private var title: CATextLayer?

    override var closeButtonOrigin: CGPoint {
        CGPoint(x: 3, y: bounds.height - 27)
    }

    override func arrange(badge image: NSImage, style: WindowSwitcherStyle) {
        layer?.cornerRadius = 20
        badge.frame.origin = CGPoint(
            x: bounds.midX + 27 - image.size.width, y: Self.iconMiddle - Self.iconSize / 2 - 2
        )
    }

    override func arrangeIcon() {
        icon.frame = CGRect(
            x: bounds.midX - Self.iconSize / 2, y: Self.iconMiddle - Self.iconSize / 2,
            width: Self.iconSize, height: Self.iconSize
        )
        icon.opacity = item.isMinimized ? 0.6 : 1
    }

    override func paintSelection(style: WindowSwitcherStyle) {
        layer?.backgroundColor = isSelected ? style.accent : nil
        let title = text(title, style: style)
        title.show(style.attributed(
            name, size: 11.5, weight: isSelected ? .semibold : .medium, isOnAccent: isSelected
        ))
        title.alignmentMode = .center
        title.truncationMode = name.endsWithWhatMatters ? .start : .end
        title.frame = CGRect(x: 5, y: 13, width: bounds.width - 10, height: 16)
        self.title = title
    }
}
