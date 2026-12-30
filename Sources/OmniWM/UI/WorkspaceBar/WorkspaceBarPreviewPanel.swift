// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WorkspaceBarPreviewPanel: NSPanel {
    private static let surfaceId = "workspace-bar-hover-preview"
    static let padding: CGFloat = 8
    private static let textHeight: CGFloat = 34
    static let minimumHeight = textHeight + padding * 2
    private static let minimumThumbnailSide: CGFloat = 24
    private static let minimumTileWidth: CGFloat = 96

    private let ownedWindowRegistry: OwnedWindowRegistry
    private let effectView = NSVisualEffectView()
    private var tiles: [WorkspaceBarPreviewTile] = []
    private var trackingArea: NSTrackingArea?
    var onSelect: (WindowHandle) -> Void = { _ in }
    var onPointerInside: (Bool) -> Void = { _ in }

    init(ownedWindowRegistry: OwnedWindowRegistry) {
        self.ownedWindowRegistry = ownedWindowRegistry
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 10
        effectView.layer?.masksToBounds = true
        contentView = effectView
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    static func fits(_ size: CGSize, windowCount: Int) -> Bool {
        size.height >= minimumHeight && size.width * 3 / 4 > CGFloat(windowCount + 2) * padding
    }

    static func tileSize(forWindowCount count: Int) -> CGSize {
        count > 1 ? CGSize(width: 160, height: 100) : CGSize(width: 240, height: 150)
    }

    static func thumbnailSize(for windowSize: CGSize?, windowCount: Int) -> CGSize {
        let box = tileSize(forWindowCount: windowCount)
        guard let windowSize, windowSize.hasFinitePositiveDimensions() else { return box }
        let fitted = OverviewRenderGeometry.aspectFitRect(
            contentSize: windowSize, in: CGRect(origin: .zero, size: box)
        ).size
        return CGSize(
            width: max(fitted.width, minimumThumbnailSide), height: max(fitted.height, minimumThumbnailSide)
        )
    }

    func show(
        _ target: WorkspaceBarHoverTarget,
        windows: [WorkspaceBarHoverTarget.Window],
        overflowCount: Int,
        showsThumbnails: Bool,
        cachedPreview: (WindowHandle) -> OverviewPreviewFrame?
    ) {
        refreshAppearance()
        guard let size = layoutTiles(
            windows,
            overflowCount: overflowCount,
            showsThumbnails: showsThumbnails,
            maximumSize: target.attachment.availableSize(in: target.visibleFrame),
            cachedPreview: cachedPreview
        ) else {
            hide()
            return
        }
        level = NSWindow.Level(rawValue: target.level.rawValue + 1)
        ignoresMouseEvents = windows.count <= 1
        setFrame(
            target.attachment.frame(size: size, visibleFrame: target.visibleFrame),
            display: true
        )
        updateTrackingArea()
        ownedWindowRegistry.register(
            self,
            surfaceId: Self.surfaceId,
            policy: SurfacePolicy(
                kind: .workspaceBar,
                hitTestPolicy: windows.count > 1 ? .interactive : .passthrough,
                capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            )
        )
        orderFrontRegardless()
    }

    private func layoutTiles(
        _ windows: [WorkspaceBarHoverTarget.Window],
        overflowCount: Int,
        showsThumbnails: Bool,
        maximumSize: CGSize,
        cachedPreview: (WindowHandle) -> OverviewPreviewFrame?
    ) -> CGSize? {
        guard !windows.isEmpty, Self.fits(maximumSize, windowCount: windows.count) else { return nil }
        let more: NSTextField? = overflowCount > 0
            ? NSTextField(labelWithString: "+\(overflowCount) more") : nil
        more?.font = .systemFont(ofSize: 11, weight: .medium)
        more?.textColor = .secondaryLabelColor
        more?.lineBreakMode = .byTruncatingTail
        more?.sizeToFit()
        if let more {
            more.frame.size.width = min(more.frame.width, maximumSize.width / 4)
        }
        let overflowWidth = more.map { $0.frame.width + Self.padding } ?? 0
        let sizes = windows.map {
            showsThumbnails ? Self.thumbnailSize(for: $0.size, windowCount: windows.count)
                : CGSize(width: 200, height: 0)
        }
        let widths = sizes.map { showsThumbnails ? max($0.width, Self.minimumTileWidth) : $0.width }
        let availableWidth = maximumSize.width - Self.padding - overflowWidth - CGFloat(windows.count) * Self.padding
        let rowHeight = sizes.map(\.height).max() ?? 0
        let availableHeight = maximumSize.height - Self.textHeight - Self.padding * 2
        let scale = min(
            1, availableWidth / widths.reduce(0, +), rowHeight > 0 ? availableHeight / rowHeight : 1
        )
        effectView.subviews.forEach { $0.removeFromSuperview() }
        let tileHeight = rowHeight * scale + Self.textHeight
        var width = Self.padding
        tiles = zip(windows, widths).map { window, tileWidth in
            let tile = WorkspaceBarPreviewTile(
                window: window,
                thumbnailSize: CGSize(width: tileWidth * scale, height: rowHeight * scale),
                isSelectable: windows.count > 1
            )
            tile.frame.origin = CGPoint(x: width, y: Self.padding)
            tile.onSelect = { [weak self] in self?.onSelect(window.handle) }
            tile.updatePreview(cachedPreview(window.handle))
            effectView.addSubview(tile)
            width += tile.frame.width + Self.padding
            return tile
        }
        if let more {
            more.frame.origin = CGPoint(x: width, y: Self.padding + (tileHeight - more.frame.height) / 2)
            effectView.addSubview(more)
            width += more.frame.width + Self.padding
        }
        return CGSize(width: width, height: tileHeight + Self.padding * 2)
    }

    func updatePreview(_ frame: OverviewPreviewFrame?, for handle: WindowHandle) {
        tiles.first { $0.handle === handle }?.updatePreview(frame)
    }

    func hide() {
        guard isVisible else { return }
        orderOut(nil)
        ownedWindowRegistry.unregister(surfaceId: Self.surfaceId)
        tiles.forEach { $0.updatePreview(nil) }
    }

    override func mouseEntered(with event: NSEvent) {
        onPointerInside(true)
    }

    override func mouseExited(with event: NSEvent) {
        onPointerInside(false)
    }

    private func updateTrackingArea() {
        if let trackingArea {
            effectView.removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: effectView.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        effectView.addTrackingArea(area)
        trackingArea = area
    }

    private func refreshAppearance() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectView.material = reduceTransparency ? .windowBackground : .hudWindow
        effectView.blendingMode = reduceTransparency ? .withinWindow : .behindWindow
    }
}

@MainActor
private final class WorkspaceBarPreviewTile: NSView {
    let handle: WindowHandle
    private let thumbnail = CALayer()
    private let thumbnailBounds: CGRect
    private let iconView = NSImageView()
    private let isSelectable: Bool
    private var preview: OverviewPreviewFrame?
    var onSelect: () -> Void = {}

    init(window: WorkspaceBarHoverTarget.Window, thumbnailSize: CGSize, isSelectable: Bool) {
        handle = window.handle
        self.isSelectable = isSelectable
        thumbnailBounds = CGRect(x: 0, y: 34, width: thumbnailSize.width, height: thumbnailSize.height)
        super.init(frame: CGRect(x: 0, y: 0, width: thumbnailSize.width, height: thumbnailSize.height + 34))
        wantsLayer = true
        if thumbnailSize.height > 0 {
            let placeholder = CALayer()
            placeholder.frame = window.size.map {
                OverviewRenderGeometry.aspectFitRect(contentSize: $0, in: thumbnailBounds)
            } ?? thumbnailBounds
            placeholder.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
            placeholder.cornerRadius = 6
            layer?.addSublayer(placeholder)
            iconView.image = window.icon
            iconView.frame = CGRect(x: thumbnailBounds.midX - 16, y: thumbnailBounds.midY - 16, width: 32, height: 32)
            addSubview(iconView)
            thumbnail.contentsGravity = .resize
            thumbnail.cornerRadius = 4
            thumbnail.masksToBounds = true
            layer?.addSublayer(thumbnail)
        }
        let title = label(window.title, size: 12, weight: .medium, color: .labelColor)
        title.frame = CGRect(x: 0, y: 16, width: thumbnailSize.width, height: 16)
        let app = label(window.appName, size: 10.5, weight: .regular, color: .secondaryLabelColor)
        app.frame = CGRect(x: 0, y: 1, width: thumbnailSize.width, height: 14)
        addSubview(title)
        addSubview(app)
        setAccessibilityElement(true)
        setAccessibilityRole(isSelectable ? .button : .group)
        setAccessibilityLabel("\(window.appName), \(window.title)")
    }

    required init?(coder: NSCoder) {
        nil
    }

    func updatePreview(_ frame: OverviewPreviewFrame?) {
        guard preview !== frame else { return }
        let previous = preview
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
        preview = frame
        thumbnail.contents = frame?.surface
        thumbnail.contentsRect = frame?.layerContentsRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let contentSize = frame.map {
            CGSize(
                width: CGFloat($0.surface.width) * $0.contentsRect.width,
                height: CGFloat($0.surface.height) * $0.contentsRect.height
            )
        } ?? .zero
        thumbnail.frame = OverviewRenderGeometry.aspectFitRect(contentSize: contentSize, in: thumbnailBounds)
        iconView.isHidden = frame != nil
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isSelectable else { return super.hitTest(point) }
        return frame.contains(point) ? self : nil
    }

    override func mouseUp(with event: NSEvent) {
        guard isSelectable, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onSelect()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        return field
    }
}
