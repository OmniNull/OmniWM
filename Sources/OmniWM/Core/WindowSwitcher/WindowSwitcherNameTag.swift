// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WindowSwitcherNameTag {
    private static let edge: CGFloat = 17
    private static let gap: CGFloat = 12
    private static let iconSize: CGFloat = 38
    private static let badgeHeight: CGFloat = 20

    let layer = WindowSwitcherStyle.layer(cornerRadius: WindowSwitcherStage.tagHeight / 2)
    private let icon = WindowSwitcherStyle.layer()
    private let badge = WindowSwitcherStyle.layer()
    private let name: CATextLayer
    private let workspace: CATextLayer
    private var badges: [WindowSwitcherWorkspace: NSImage] = [:]
    private var nameSize = CGSize.zero
    private var workspaceSize = CGSize.zero

    init(style: WindowSwitcherStyle) {
        name = style.textLayer()
        workspace = style.textLayer()
        layer.backgroundColor = style.solid
        layer.borderColor = style.edge
        layer.borderWidth = 1 / style.scale
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: -3)
        for part in [icon, badge, name, workspace] { layer.addSublayer(part) }
    }

    private var fixedWidth: CGFloat {
        2 * Self.edge + Self.iconSize + 2 * Self.gap + badge.bounds.width + 7 + workspaceSize.width
    }

    func show(_ item: WindowSwitcherItem, name: WindowSwitcherName, style: WindowSwitcherStyle) -> CGFloat {
        icon.contents = item.icon
        icon.opacity = item.isMinimized ? 0.6 : 1
        let image = badges[item.workspace] ?? style.badge(item.workspace, height: Self.badgeHeight)
        badges[item.workspace] = image
        badge.contents = image
        badge.bounds.size = image.size
        let title = style.attributed(name, size: 21, weight: .semibold)
        nameSize = title.size().roundedUp
        self.name.show(title)
        let place = style.label(item.isMinimized ? "Minimized" : item.workspace.title, size: 14)
        workspaceSize = place.size().roundedUp
        workspace.show(place)
        return fixedWidth + nameSize.width
    }

    func stand(in frame: CGRect) {
        layer.frame = frame
        layer.shadowPath = CGPath(
            roundedRect: layer.bounds, cornerWidth: frame.height / 2, cornerHeight: frame.height / 2, transform: nil
        )
        let middle = frame.height / 2
        icon.frame = CGRect(x: Self.edge, y: middle - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize)
        name.frame = CGRect(
            x: icon.frame.maxX + Self.gap, y: (middle - nameSize.height / 2).rounded(),
            width: max(0, min(nameSize.width, frame.width - fixedWidth)), height: nameSize.height
        )
        badge.frame.origin = CGPoint(x: name.frame.maxX + Self.gap, y: middle - badge.bounds.height / 2)
        workspace.frame = CGRect(
            x: badge.frame.maxX + 7, y: (middle - workspaceSize.height / 2).rounded(),
            width: workspaceSize.width, height: workspaceSize.height
        )
    }
}

extension CGSize {
    fileprivate var roundedUp: CGSize {
        CGSize(width: width.rounded(.up) + 1, height: height.rounded(.up))
    }
}
