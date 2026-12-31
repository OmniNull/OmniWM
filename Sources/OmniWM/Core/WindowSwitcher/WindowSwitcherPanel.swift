// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WindowSwitcherPanel: NSPanel {
    struct Content {
        var look = WindowSwitcherLook.picture
        let items: [WindowSwitcherItem]
        let selected: WindowToken?
        let scope: WindowSwitcherScope
        var current: WindowHandle?
        let hasCaptureAccess: Bool
        var showsFooter = true

        func differsOnlyInSelection(from other: Self) -> Bool {
            look == other.look && scope == other.scope && current === other.current
                && hasCaptureAccess == other.hasCaptureAccess && showsFooter == other.showsFooter && items == other
                .items
        }
    }

    private static let surfaceId = "window-switcher"
    private static let headerBadgeHeight: CGFloat = 18
    private static let masks = [WindowSwitcherLook.picture: mask(33), .name: mask(26), .place: mask(30)]

    private static func mask(_ radius: CGFloat) -> NSImage {
        let size = NSSize(width: radius * 2 + 1, height: radius * 2 + 1)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    private struct Badge: Hashable {
        let workspace: WindowSwitcherWorkspace
        let height: CGFloat
    }

    private let ownedWindowRegistry: OwnedWindowRegistry
    private let effectView = NSVisualEffectView()
    let header = WindowSwitcherHeader()
    let footer = WindowSwitcherFooter()
    let scopeButton = WindowSwitcherScopeButton()
    private let message = NSTextField(wrappingLabelWithString: "No windows in this workspace")
    private let scrollView = NSScrollView()
    private let grid = WindowSwitcherGrid()
    private(set) var tiles: [WindowSwitcherTile] = []
    private var style: WindowSwitcherStyle?
    private var styleAppearance: NSAppearance.Name?
    private var badges: [Badge: NSImage] = [:]
    private var selected: WindowToken?
    private var shown: (content: Content, screenFrame: CGRect)?
    private weak var hovered: WindowSwitcherTile?
    private var isLayingOut = false
    private(set) var layout: WindowSwitcherLayout?
    var onSelect: (WindowToken) -> Void = { _ in }
    var onClose: (WindowToken) -> Void = { _ in }
    var onVisibleItemsChanged: ([WindowSwitcherItem]) -> Void = { _ in }
    var onCycleScope: () -> Void = {}

    var columns: Int {
        layout?.columns ?? 1
    }

    init(ownedWindowRegistry: OwnedWindowRegistry) {
        self.ownedWindowRegistry = ownedWindowRegistry
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        effectView.state = .active
        effectView.wantsLayer = true
        contentView = effectView
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = grid
        scrollView.contentView.postsBoundsChangedNotifications = true
        for part in [header, scrollView, message, footer, scopeButton] { effectView.addSubview(part) }
        scopeButton.onCycleScope = { [weak self] in self?.onCycleScope() }
        grid.onPointer = { [weak self] in self?.updateHover(at: $0) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(forgetStyle), name: NSColor.systemColorsDidChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(forgetStyle), name: NSWindow.didChangeBackingPropertiesNotification, object: self
        )
        setAccessibilityLabel("Window Switcher")
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    func prepare(content: Content, screenFrame: CGRect) {
        if let shown, style != nil, styleAppearance == effectiveAppearance.name, shown.screenFrame == screenFrame,
           content.differsOnlyInSelection(from: shown.content)
        {
            select(content.selected)
            return
        }
        updateContent(content, screenFrame: screenFrame)
        registerSurface()
        reportVisibleItems()
    }

    func present() {
        guard !isVisible else { return }
        orderFrontRegardless()
        refreshHover()
    }

    func hide() {
        orderOut(nil)
        ownedWindowRegistry.unregister(surfaceId: Self.surfaceId)
        for tile in tiles {
            tile.updatePreview(nil)
            tile.removeFromSuperview()
        }
        tiles.removeAll()
        selected = nil
        layout = nil
        shown = nil
    }

    @objc private func forgetStyle() {
        style = nil
    }

    private func registerSurface() {
        ownedWindowRegistry.register(
            self,
            surfaceId: Self.surfaceId,
            policy: SurfacePolicy(
                kind: .utility,
                hitTestPolicy: .interactive,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: true
            )
        )
    }
}

extension WindowSwitcherPanel {
    func updateContent(_ content: Content, screenFrame: CGRect) {
        isLayingOut = true
        defer { isLayingOut = false }
        let style = currentStyle(on: screenFrame)
        let oldOrigin = scrollView.contentView.bounds.origin
        let layout = WindowSwitcherLayout(
            look: content.look, count: content.items.count, screen: screenFrame.size,
            hasPictures: content.hasCaptureAccess, showsFooter: content.showsFooter
        )
        let reveals = !isVisible || self.layout != layout || selected != content.selected
            || tiles.map(\.handle.id) != content.items.map(\.handle.id)
        self.layout = layout
        shown = (content, screenFrame)
        selected = content.selected
        layoutChrome(content, layout: layout, style: style)
        layoutTiles(content, layout: layout, style: style)
        showSelection(style)
        setFrame(CGRect(origin: layout.origin(on: screenFrame), size: layout.size), display: false)
        scrollView.contentView.scroll(to: CGPoint(
            x: min(oldOrigin.x, layout.content.width - layout.viewport.width),
            y: min(oldOrigin.y, layout.content.height - layout.viewport.height)
        ))
        if reveals, let tile = tile(for: selected) { reveal(tile) }
        scrollView.reflectScrolledClipView(scrollView.contentView)
        refreshHover()
    }

    private func layoutChrome(_ content: Content, layout: WindowSwitcherLayout, style: WindowSwitcherStyle) {
        let size = layout.size, headerHeight = layout.shape.header, isStrip = content.look == .place
        effectView.maskImage = Self.masks[content.look]
        header.isHidden = content.look != .picture
        header.frame = CGRect(x: 0, y: size.height - headerHeight, width: size.width, height: headerHeight)
        footer.isHidden = isStrip || !content.showsFooter
        footer.frame = CGRect(x: 0, y: 0, width: size.width, height: WindowSwitcherFooter.height)
        scrollView.frame = CGRect(
            x: layout.viewport.minX, y: size.height - layout.viewport.maxY,
            width: layout.viewport.width, height: layout.viewport.height
        )
        scrollView.hasVerticalScroller = !isStrip
        grid.frame = CGRect(origin: .zero, size: layout.content)
        message.isHidden = !content.items.isEmpty
        message.frame = CGRect(x: 16, y: scrollView.frame.midY - 10, width: size.width - 32, height: 20)
        scopeButton.show(content.scope, style: style)
        scopeButton.isHidden = content.look != .picture && footer.isHidden
        let button = scopeButton.frame.size
        scopeButton.setFrameOrigin(
            content.look == .picture
                ? CGPoint(
                    x: size.width - WindowSwitcherFooter.edge(for: .picture) - button.width,
                    y: size.height - 48 - button.height / 2
                )
                : CGPoint(x: 18, y: WindowSwitcherFooter.middle - button.height / 2)
        )
    }

    private func currentStyle(on screenFrame: CGRect) -> WindowSwitcherStyle {
        let scale = NSScreen.screens.first { $0.frame.intersects(screenFrame) }?.backingScaleFactor ?? 2
        let appearance = effectiveAppearance
        if let style, style.scale == scale, styleAppearance == appearance.name { return style }
        let made = WindowSwitcherStyle(appearance: appearance, scale: scale)
        style = made
        styleAppearance = appearance.name
        badges.removeAll()
        header.forgetStyle()
        footer.forgetStyle()
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectView.material = reduceTransparency ? .windowBackground : .hudWindow
        effectView.blendingMode = reduceTransparency ? .withinWindow : .behindWindow
        return made
    }

    private func layoutTiles(_ content: Content, layout: WindowSwitcherLayout, style: WindowSwitcherStyle) {
        let names = WindowSwitcherTitle.names(of: content.items.map { ($0.appName, $0.title) })
        var previous = Dictionary(uniqueKeysWithValues: tiles.map { (ObjectIdentifier($0.handle), $0) })
        tiles = content.items.enumerated().map { index, item in
            let tile: WindowSwitcherTile
            if let old = previous.removeValue(forKey: ObjectIdentifier(item.handle)),
               old.matches(item, look: content.look, hasPicture: content.hasCaptureAccess)
            {
                tile = old
            } else {
                tile = .make(content.look, item: item, name: names[index], hasPicture: content.hasCaptureAccess)
                tile.onSelect = { [weak self, handle = item.handle] in self?.onSelect(handle.id) }
                tile.onClose = { [weak self, handle = item.handle] in self?.onClose(handle.id) }
            }
            tile.frame = layout.frame(at: index)
            tile.isSelected = item.token == content.selected
            tile.show(
                item, name: names[index], isCurrent: item.handle === content.current,
                badge: badge(item.workspace, height: content.look == .place ? 17 : 22, style: style), style: style
            )
            tile.select(tile.isSelected, style: style)
            return tile
        }
        for tile in previous.values {
            tile.updatePreview(nil)
            tile.removeFromSuperview()
        }
        for tile in grid.subviews where !tiles.contains(where: { $0 === tile }) { tile.removeFromSuperview() }
        for tile in tiles where tile.superview == nil { grid.addSubview(tile) }
    }

    private func badge(_ workspace: WindowSwitcherWorkspace, height: CGFloat, style: WindowSwitcherStyle) -> NSImage {
        let key = Badge(workspace: workspace, height: height)
        if let image = badges[key] { return image }
        let image = style.badge(workspace, height: height)
        badges[key] = image
        return image
    }

    func tile(for token: WindowToken?) -> WindowSwitcherTile? {
        tiles.first { $0.handle.id == token }
    }

    func select(_ token: WindowToken?) {
        guard token != selected, let style else { return }
        let previous = tiles.firstIndex { $0.handle.id == selected }
        previous.map { tiles[$0].select(false, style: style) }
        selected = token
        guard let tile = tile(for: token) else { return }
        tile.select(true, style: style)
        showSelection(style, previous: previous)
        reveal(tile)
    }

    private func reveal(_ tile: WindowSwitcherTile) {
        let isStrip = tile.look == .place
        grid.scrollToVisible(tile.frame.insetBy(dx: isStrip ? -tile.frame.width : 0, dy: 0))
    }

    private func showSelection(_ style: WindowSwitcherStyle, previous: Int? = nil) {
        guard let look = shown?.content.look else { return }
        let index = tiles.firstIndex { $0.handle.id == selected }
        let tile = index.map { tiles[$0] }
        switch look {
        case .picture:
            header.show(
                tile?.item, name: tile?.name,
                badge: tile.map { badge($0.item.workspace, height: Self.headerBadgeHeight, style: style) },
                trailing: scopeButton.frame.minX, style: style
            )
        case .name:
            let changed = previous.map { [$0 - 1, $0] + (index.map { [$0 - 1, $0] } ?? []) } ?? Array(tiles.indices)
            for position in changed where tiles.indices.contains(position) {
                tiles[position].showLine(
                    position != index && position + 1 != index && position + 1 < tiles.count
                )
            }
        case .place: break
        }
        guard !footer.isHidden else { return }
        footer.show(selected: index, of: tiles.count, look: look, style: style)
    }
}

extension WindowSwitcherPanel {
    func updatePreview(_ frame: OverviewPreviewFrame?, for handle: WindowHandle) {
        tiles.first { $0.handle === handle }?.updatePreview(frame)
    }

    func forgetPictures() {
        for tile in tiles { tile.updatePreview(nil) }
    }

    func setCapturePending(_ pending: Bool) {
        for tile in tiles { tile.setCapturePending(pending) }
    }

    @objc private func didScroll() {
        guard !isLayingOut, isVisible else { return }
        refreshHover()
        reportVisibleItems()
    }

    private func reportVisibleItems() {
        let visible = scrollView.documentVisibleRect
        onVisibleItemsChanged(tiles.compactMap { tile in
            if tile.frame.intersects(visible) { return tile.item }
            tile.updatePreview(nil)
            return nil
        })
    }

    private func refreshHover() {
        updateHover(at: mouseLocationOutsideOfEventStream)
    }

    func updateHover(at windowPoint: NSPoint?) {
        let point = windowPoint.map { grid.convert($0, from: nil) }
        let index = point.flatMap { scrollView.documentVisibleRect.contains($0) ? layout?.index(at: $0) : nil }
        let tile = index.map { tiles[$0] }
        guard tile !== hovered else { return }
        hovered?.setHovered(false)
        tile?.setHovered(true)
        hovered = tile
    }
}

@MainActor
private final class WindowSwitcherGrid: NSView {
    var onPointer: (NSPoint?) -> Void = { _ in }
    private var pointerTracking: NSTrackingArea?

    override var isFlipped: Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerTracking == nil else { return }
        let tracking = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        )
        addTrackingArea(tracking)
        pointerTracking = tracking
    }

    override func mouseEntered(with event: NSEvent) {
        onPointer(event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        onPointer(event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        onPointer(nil)
    }
}
