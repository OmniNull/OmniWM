// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class WorkspaceBarPanel: ShellFocusPanel {
    var targetScreen: NSScreen?
    var widgetProfile: (() -> String?)?
    var moveWidget: ((_ profile: String, _ name: String, _ anchor: String, _ after: Bool) -> Void)?
    var onPress: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            onPress?()
        }
        super.sendEvent(event)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let constrainingScreen = targetScreen ?? screen else {
            return frameRect
        }

        var constrained = frameRect
        let screenFrame = constrainingScreen.frame

        constrained.origin.x = max(screenFrame.minX, min(constrained.origin.x, screenFrame.maxX - constrained.width))
        constrained.origin.y = WorkspaceBarGeometry.constrainedOriginY(
            constrained.origin.y, height: constrained.height, screenFrame: screenFrame
        )

        return constrained
    }

    static func defaultPanel() -> WorkspaceBarPanel {
        let panel = WorkspaceBarPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.allowsToolTipsWhenApplicationIsInactive = true

        return panel
    }
}
