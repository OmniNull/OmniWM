// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

final class TabBarView: NSView, TabRailContentView {
    let appInfoCache: AppInfoCache
    let backgroundView = NSVisualEffectView()
    let tabsView = TabBarTabsView()
    private(set) var tabs: [TabRailTabInfo] = []
    private(set) var activeVisualIndex = 0
    private(set) var style: TabRailStyle = .topBar
    private(set) var barLayout = TabBarLayout(tabCount: 0, width: 0, height: TabBarMetrics.height)
    private(set) var clipOrigin = CGPoint.zero
    private var barWidth: CGFloat?
    var drawingStyle = TabBarDrawingStyle()
    var titleWidths: [TabBarTitle: CGFloat] = [:]
    private(set) var hoveredVisualIndex: Int? {
        didSet {
            guard oldValue != hoveredVisualIndex else { return }
            tabsView.needsDisplay = true
        }
    }

    private var tracking: NSTrackingArea?
    private var dragGesture = TabRailDragGesture()
    var accessibilityTabElements: [TabRailAccessibilityElement] = []
    var suppressAccessibilityGeometryUpdates = false

    var onSelect: ((Int) -> Void)?
    var onDrag: ((TabRailDragGesture.Event, CGPoint) -> Void)?
    var acceptsDrags: () -> Bool = { false }
    var onHoverChange: ((TabRailTabInfo?, CGRect?) -> Void)?

    init(frame frameRect: NSRect, appInfoCache: AppInfoCache = AppInfoCache()) {
        self.appInfoCache = appInfoCache
        super.init(frame: frameRect)
        backgroundView.state = .active
        backgroundView.wantsLayer = true
        backgroundView.frame = bounds
        backgroundView.autoresizingMask = [.width, .height]
        tabsView.bar = self
        tabsView.frame = bounds
        tabsView.autoresizingMask = [.width, .height]
        addSubview(backgroundView)
        addSubview(tabsView)
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    var clampedActiveVisualIndex: Int {
        min(max(0, activeVisualIndex), max(0, tabs.count - 1))
    }

    func tab(atVisualIndex visualIndex: Int) -> TabRailTabInfo? {
        tabs.indices.contains(visualIndex) ? tabs[visualIndex] : nil
    }

    func update(tabs: [TabRailTabInfo], activeVisualIndex: Int, style: TabRailStyle) {
        let styleChanged = self.style != style
        let tabsChanged = self.tabs != tabs
        let activeChanged = self.activeVisualIndex != activeVisualIndex
        guard styleChanged || tabsChanged || activeChanged else { return }
        if styleChanged {
            self.style = style
            refreshAppearance()
        }
        let metadataChanged = !TabRailTabInfo.haveSameAccessibilityMetadata(self.tabs, tabs)
        let countChanged = self.tabs.count != tabs.count
        if metadataChanged {
            titleWidths.removeAll(keepingCapacity: true)
        }
        self.tabs = tabs
        self.activeVisualIndex = activeVisualIndex
        if countChanged || styleChanged {
            invalidateHover()
            rebuildLayout()
        }
        tabsView.needsDisplay = true

        if metadataChanged || styleChanged {
            refreshAccessibilityElements()
        } else if activeChanged {
            refreshAccessibilityFrames()
            updateAccessibilitySelection(postNotification: true)
        }
        if hoveredVisualIndex != nil, tabsChanged || activeChanged {
            reportHover()
        }
    }

    func setBarGeometry(barWidth: CGFloat, clipOrigin: CGPoint) {
        let widthChanged = self.barWidth != barWidth
        let originChanged = self.clipOrigin != clipOrigin
        guard widthChanged || originChanged else { return }
        self.barWidth = barWidth
        self.clipOrigin = clipOrigin
        let previousLayout = barLayout
        rebuildLayout()
        guard originChanged || barLayout != previousLayout else { return }
        invalidateHover()
        tabsView.needsDisplay = true
        if !suppressAccessibilityGeometryUpdates {
            refreshAccessibilityFrames()
        }
    }

    func tabRect(for visualIndex: Int) -> CGRect? {
        barLayout.tabRect(at: visualIndex)?.offsetBy(dx: -clipOrigin.x, dy: -clipOrigin.y)
    }

    func visualIndex(at point: CGPoint) -> Int? {
        barLayout.index(at: CGPoint(x: point.x + clipOrigin.x, y: point.y + clipOrigin.y))
    }

    func dragTarget(at point: CGPoint) -> (token: WindowToken, visualIndex: Int)? {
        guard let visualIndex = visualIndex(at: point), let token = tab(atVisualIndex: visualIndex)?.token
        else { return nil }
        return (token, visualIndex)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let sizeChanged = frame.size != newSize
        super.setFrameSize(newSize)
        guard sizeChanged else { return }
        rebuildLayout()
        if !suppressAccessibilityGeometryUpdates {
            refreshAccessibilityElements()
        }
    }

    func performWithoutAccessibilityGeometryUpdates(_ body: () -> Void) {
        let wasSuppressed = suppressAccessibilityGeometryUpdates
        suppressAccessibilityGeometryUpdates = true
        body()
        suppressAccessibilityGeometryUpdates = wasSuppressed
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshAppearance()
        refreshAccessibilityFrames()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func invalidateHover() {
        let wasHovered = hoveredVisualIndex != nil
        hoveredVisualIndex = nil
        if wasHovered {
            onHoverChange?(nil, nil)
        }
    }

    override func updateTrackingAreas() {
        if let tracking {
            removeTrackingArea(tracking)
        }
        let nextTracking = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        tracking = nextTracking
        addTrackingArea(nextTracking)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        updateHoveredVisualIndex(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHoveredVisualIndex(with: event)
    }

    override func mouseExited(with _: NSEvent) {
        invalidateHover()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let visualIndex = visualIndex(at: point) else { return }
        if acceptsDrags() {
            dragGesture.press(
                visualIndex: visualIndex,
                token: tab(atVisualIndex: visualIndex)?.token,
                at: NSEvent.mouseLocation
            )
        }
        onSelect?(visualIndex)
    }

    override func mouseDragged(with event: NSEvent) {
        guard acceptsDrags() else { return super.mouseDragged(with: event) }
        let location = NSEvent.mouseLocation
        guard let gestureEvent = dragGesture.drag(to: location) else { return }
        onDrag?(gestureEvent, location)
    }

    override func mouseUp(with event: NSEvent) {
        dragGesture.release()
        guard acceptsDrags() else { return super.mouseUp(with: event) }
    }

    private func rebuildLayout() {
        barLayout = TabBarLayout(tabCount: tabs.count, width: barWidth ?? bounds.width, height: TabBarMetrics.height)
    }

    private func updateHoveredVisualIndex(with event: NSEvent) {
        let visualIndex = visualIndex(at: convert(event.locationInWindow, from: nil))
        guard hoveredVisualIndex != visualIndex else { return }
        hoveredVisualIndex = visualIndex
        reportHover()
    }

    private func reportHover() {
        guard let hoveredVisualIndex,
              let tab = tab(atVisualIndex: hoveredVisualIndex),
              let rect = tabRect(for: hoveredVisualIndex),
              isTitleCutOff(tab, in: rect, active: hoveredVisualIndex == clampedActiveVisualIndex)
        else {
            onHoverChange?(nil, nil)
            return
        }
        onHoverChange?(tab, rect)
    }
}
