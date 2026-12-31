// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class WindowSwitcherRing {
    private let operations: BorderWindow.Operations
    private lazy var border = makeBorder()
    private(set) var config = BorderConfig(enabled: true, width: 5)
    private(set) var shown: DesiredBorderSurface?
    private var corners: WindowCornerSample?

    init(operations: BorderWindow.Operations = .live) {
        self.operations = operations
    }

    func takeAccentColor() {
        config.color = SettingsColor(nsColor: .controlAccentColor, preservesAlpha: false) ?? BorderConfig().color
    }

    func show(_ ring: DesiredBorderSurface?, corners: WindowCornerSample? = nil) {
        guard ring != shown || corners != self.corners else { return }
        shown = ring
        self.corners = corners
        guard let ring else {
            border.hide()
            return
        }
        border.updateConfig(ring.config)
        apply()
    }

    private func makeBorder() -> BorderWindow {
        let border = BorderWindow(config: config, operations: operations)
        border.onWindowLevelResolved = { [weak self] in self?.apply() }
        return border
    }

    private func apply() {
        guard let shown else { return }
        border.update(
            frame: shown.frame, targetToken: shown.token, presentation: shown.presentation, isMoving: shown.isMoving,
            cornerRadii: corners?.radii, cornerContour: corners?.contour, ordersAboveTarget: true
        )
    }
}
