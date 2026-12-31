// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WindowSwitcherRow: WindowSwitcherTile {
    private struct Strings {
        let isOnAccent: Bool
        let title: NSAttributedString
        let mark: NSAttributedString?
        let workspace: NSAttributedString
    }

    private static let iconSize: CGFloat = 42
    private static let textStart: CGFloat = 60
    private static let workspaceWidth: CGFloat = 124
    private static let pictureEdge: CGFloat = 11

    private var arranged: Strings?
    private var title: CATextLayer?
    private var note: CATextLayer?
    private var workspace: CATextLayer?
    private var line: CALayer?

    private var workspaceStart: CGFloat {
        bounds.width - Self.workspaceWidth - (hasPicture ? well.bounds.width + 2 * Self.pictureEdge : Self.pictureEdge)
    }

    override var closeButtonOrigin: CGPoint {
        CGPoint(x: 4, y: bounds.height - 27)
    }

    override func arrange(badge image: NSImage, style: WindowSwitcherStyle) {
        layer?.cornerRadius = 13
        well.cornerRadius = 6
        well.frame.origin = CGPoint(
            x: bounds.width - Self.pictureEdge - well.bounds.width, y: (bounds.height - well.bounds.height) / 2
        )
        badge.frame.origin = CGPoint(x: workspaceStart, y: (bounds.height - image.size.height) / 2)
        let line = line ?? makeLine()
        line.backgroundColor = style.edge
        line.frame = CGRect(x: Self.textStart, y: -1, width: bounds.width - Self.textStart, height: 1 / style.scale)
        arrangeTexts(style)
    }

    private func arrangeTexts(_ style: WindowSwitcherStyle) {
        let strings = strings(style)
        arranged = strings
        let title = text(title, style: style), workspace = text(workspace, style: style)
        let size = strings.title.size(), height = size.height.rounded(.up), width = size.width.rounded(.up) + 1
        var room = workspaceStart - 12 - Self.textStart
        if let mark = strings.mark {
            let note = text(note, style: style), markSize = mark.size()
            room -= markSize.width.rounded(.up) + 12
            note.frame = CGRect(
                x: Self.textStart + min(width, room) + 10, y: (bounds.height - markSize.height) / 2,
                width: markSize.width.rounded(.up) + 1, height: markSize.height
            )
            self.note = note
        }
        note?.isHidden = mark == nil
        title.frame = CGRect(
            x: Self.textStart, y: ((bounds.height - height) / 2).rounded(), width: max(0, min(width, room)),
            height: height
        )
        let placeHeight = strings.workspace.size().height
        workspace.frame = CGRect(
            x: badge.frame.maxX + 8, y: (bounds.height - placeHeight) / 2,
            width: max(0, workspaceStart + Self.workspaceWidth - badge.frame.maxX - 14), height: placeHeight
        )
        self.title = title
        self.workspace = workspace
    }

    private func strings(_ style: WindowSwitcherStyle) -> Strings {
        Strings(
            isOnAccent: isSelected,
            title: style.attributed(name, size: 16.5, weight: .medium, isOnAccent: isSelected),
            mark: mark.map { style.label($0, size: 14, isOnAccent: isSelected) },
            workspace: style.label(item.workspace.title, size: 14, isOnAccent: isSelected)
        )
    }

    private func makeLine() -> CALayer {
        let line = WindowSwitcherStyle.layer()
        clipsToBounds = false
        layer?.addSublayer(line)
        self.line = line
        return line
    }

    override func showLine(_ shows: Bool) {
        guard showsLine != shows else { return }
        line?.isHidden = !shows
    }

    var showsLine: Bool {
        line?.isHidden == false
    }

    override func arrangeIcon() {
        icon.frame = CGRect(
            x: 9, y: (bounds.height - Self.iconSize) / 2, width: Self.iconSize, height: Self.iconSize
        )
        icon.opacity = item.isMinimized ? 0.6 : 1
        well.isHidden = !hasPicture || !hasPreview
    }

    override func paintSelection(style: WindowSwitcherStyle) {
        layer?.backgroundColor = isSelected ? style.accent : nil
        let strings = arranged.flatMap { $0.isOnAccent == isSelected ? $0 : nil } ?? strings(style)
        arranged = nil
        title?.show(strings.title)
        if let mark = strings.mark { note?.show(mark) }
        workspace?.show(strings.workspace)
    }
}
