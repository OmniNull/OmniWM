// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class MousePassThrough {
    private let point: CGPoint
    private var panels: [ShellFocusPanel] = []

    init(at quartzPoint: CGPoint) {
        point = ScreenCoordinateSpace.toAppKit(point: quartzPoint)
        for case let panel as ShellFocusPanel in NSApp?.windows ?? []
            where panel.isVisible && panel.frame.contains(point)
        {
            panel.openSpot(at: point)
            panels.append(panel)
        }
    }

    func end() {
        panels.forEach { $0.closeSpot(at: point) }
        panels = []
    }

    nonisolated static func spot(at point: CGPoint) -> CGRect {
        CGRect(origin: point, size: .zero).insetBy(dx: -2, dy: -2)
    }
}

extension CGRect {
    func cuttingOut(_ hole: CGRect) -> [CGRect] {
        let hole = intersection(hole)
        guard !hole.isEmpty else { return [self] }
        return [
            CGRect(x: minX, y: minY, width: width, height: hole.minY - minY),
            CGRect(x: minX, y: hole.maxY, width: width, height: maxY - hole.maxY),
            CGRect(x: minX, y: hole.minY, width: hole.minX - minX, height: hole.height),
            CGRect(x: hole.maxX, y: hole.minY, width: maxX - hole.maxX, height: hole.height)
        ].filter { !$0.isEmpty }
    }
}
