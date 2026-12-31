// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class WindowSwitcherScopeButton: NSButton {
    private static let height: CGFloat = 32
    private static let padding: CGFloat = 22

    var onCycleScope: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        font = .systemFont(ofSize: 14, weight: .medium)
        imagePosition = .imageLeading
        imageHugsTitle = true
        target = self
        action = #selector(cycleScope)
        toolTip = "Press S to choose which windows are shown"
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show(_ scope: WindowSwitcherScope, style: WindowSwitcherStyle) {
        layer?.backgroundColor = style.well
        contentTintColor = style.text
        image = style.keyCap("S")
        title = switch scope {
        case .activeWorkspace: "This Workspace"
        case .visibleWorkspaces: "What’s on Screen"
        case .allWorkspaces: "All Workspaces"
        }
        setFrameSize(CGSize(
            width: (intrinsicContentSize.width + Self.padding).rounded(.up), height: Self.height
        ))
    }

    @objc private func cycleScope() {
        onCycleScope()
    }
}
