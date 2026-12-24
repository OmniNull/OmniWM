// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
protocol TabRailContentView: NSView {
    var onSelect: ((Int) -> Void)? { get set }
    var onDrag: ((TabRailDragGesture.Event, CGPoint) -> Void)? { get set }
    var acceptsDrags: () -> Bool { get set }
    var onHoverChange: ((TabRailTabInfo?, CGRect?) -> Void)? { get set }
    func update(tabs: [TabRailTabInfo], activeVisualIndex: Int, style: TabRailStyle)
    func performWithoutAccessibilityGeometryUpdates(_ body: () -> Void)
    func invalidateHover()
    func refreshAppearance()
    func refreshAccessibilityFrames()
    func dragTarget(at point: CGPoint) -> (token: WindowToken, visualIndex: Int)?
}
