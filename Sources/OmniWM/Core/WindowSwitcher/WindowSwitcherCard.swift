// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WindowSwitcherCard: WindowSwitcherTile {
    static let selectedBorderWidth: CGFloat = 3
    private static let iconSize: CGFloat = 52
    private static let largeIconSize: CGFloat = 72

    private var title: CATextLayer?
    private var note: CATextLayer?

    private var area: CGRect {
        let inset = WindowSwitcherLayout.tileInset, size = well.bounds.size
        return CGRect(x: inset, y: bounds.height - inset - size.height, width: size.width, height: size.height)
    }

    override var closeButtonOrigin: CGPoint {
        CGPoint(x: area.minX + 6, y: area.maxY - 30)
    }

    override func arrange(badge image: NSImage, style: WindowSwitcherStyle) {
        layer?.cornerRadius = 21
        layer?.borderColor = style.accent
        well.cornerRadius = 15
        well.frame = area
        badge.frame.origin = CGPoint(x: area.maxX - image.size.width - 9, y: area.maxY - image.size.height - 9)
        let sharesCaption = mark != nil && (!hasPicture || !item.isMinimized)
        let title = text(title, lines: 2, style: style)
        title.show(style.attributed(name, size: 14.5, weight: .medium))
        title.alignmentMode = .center
        title.isWrapped = !sharesCaption
        title.truncationMode = sharesCaption ? .middle : .end
        title.frame = CGRect(x: 4, y: sharesCaption ? 21 : 2, width: bounds.width - 8, height: sharesCaption ? 19 : 38)
        self.title = title
        note?.isHidden = mark == nil
        guard let mark else { return }
        let note = text(note, style: style)
        note.show(style.label(mark, size: 12.5))
        note.alignmentMode = .center
        note.frame = CGRect(x: 4, y: sharesCaption ? 3 : area.minY + 18, width: bounds.width - 8, height: 17)
        self.note = note
    }

    override func arrangeIcon() {
        let isCornered = hasPicture && !item.isMinimized && (hasPreview || isWaiting)
        let size = isCornered ? Self.iconSize : Self.largeIconSize
        let origin = isCornered
            ? CGPoint(x: area.minX - 2, y: area.minY - 14)
            : CGPoint(x: area.midX - size / 2, y: area.midY - size / 2 + (item.isMinimized && hasPicture ? 11 : 0))
        icon.frame = CGRect(origin: origin, size: CGSize(width: size, height: size))
        icon.opacity = item.isMinimized ? 0.6 : 1
    }

    override func paintSelection(style: WindowSwitcherStyle) {
        layer?.borderWidth = isSelected ? Self.selectedBorderWidth : 0
        layer?.backgroundColor = isSelected ? style.selection : nil
    }
}
