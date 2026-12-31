// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
class WindowSwitcherTile: NSView {
    let handle: WindowHandle
    let look: WindowSwitcherLook
    let hasPicture: Bool
    private(set) var item: WindowSwitcherItem
    private(set) var name: WindowSwitcherName
    var isSelected = false
    private(set) var isHovered = false
    private(set) var mark: String?
    let well: CALayer
    let icon = WindowSwitcherStyle.layer()
    let badge = WindowSwitcherStyle.layer()
    private let picture = WindowSwitcherStyle.layer()
    private var preview: OverviewPreviewFrame?
    private(set) var isWaiting = true
    private lazy var closeButton = makeCloseButton()
    var onSelect: () -> Void = {}
    var onClose: () -> Void = {}

    static func make(
        _ look: WindowSwitcherLook, item: WindowSwitcherItem, name: WindowSwitcherName, hasPicture: Bool
    ) -> WindowSwitcherTile {
        switch look {
        case .picture: WindowSwitcherCard(look: look, item: item, name: name, hasPicture: hasPicture)
        case .name: WindowSwitcherRow(look: look, item: item, name: name, hasPicture: hasPicture)
        case .place: WindowSwitcherCell(look: look, item: item, name: name, hasPicture: false)
        }
    }

    init(look: WindowSwitcherLook, item: WindowSwitcherItem, name: WindowSwitcherName, hasPicture: Bool) {
        handle = item.handle
        self.look = look
        self.item = item
        self.name = name
        self.hasPicture = hasPicture
        let shape = WindowSwitcherLayout.shape(of: look, hasPictures: hasPicture)
        well = WindowSwitcherStyle.layer()
        super.init(frame: CGRect(origin: .zero, size: shape.tile))
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.actions = WindowSwitcherStyle.still
        well.masksToBounds = true
        well.isGeometryFlipped = true
        well.bounds.size = shape.picture
        well.isHidden = !hasPicture
        picture.contentsGravity = .resize
        well.addSublayer(picture)
        for sublayer in [well, icon, badge] { layer?.addSublayer(sublayer) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) {
        nil
    }

    var closeButtonOrigin: CGPoint {
        .zero
    }

    func arrange(badge image: NSImage, style: WindowSwitcherStyle) {}

    func arrangeIcon() {}

    func paintSelection(style: WindowSwitcherStyle) {}

    func showLine(_ shows: Bool) {}

    func matches(_ item: WindowSwitcherItem, look: WindowSwitcherLook, hasPicture: Bool) -> Bool {
        handle === item.handle && self.look == look && self.hasPicture == hasPicture
    }

    func show(
        _ item: WindowSwitcherItem, name: WindowSwitcherName, isCurrent: Bool, badge image: NSImage,
        style: WindowSwitcherStyle
    ) {
        self.item = item
        self.name = name
        mark = item.isMinimized ? "Minimized" : isCurrent ? "You’re here" : nil
        setAccessibilityLabel("\(item.appName), \(item.title), \(item.workspace.name)")
        setAccessibilityHelp(item.isMinimized ? "Minimized" : nil)
        toolTip = item.title
        if item.isMinimized { updatePreview(nil) }
        well.backgroundColor = style.well
        well.borderColor = style.edge
        well.borderWidth = 1 / style.scale
        badge.contents = image
        badge.bounds.size = image.size
        icon.contents = item.icon
        arrange(badge: image, style: style)
        arrangeIcon()
    }

    func select(_ selected: Bool, style: WindowSwitcherStyle) {
        isSelected = selected
        paintSelection(style: style)
        setAccessibilityValue(isSelected ? "Selected" : "")
    }

    func text(_ existing: CATextLayer?, lines: Int = 1, style: WindowSwitcherStyle) -> CATextLayer {
        let text = existing ?? style.textLayer(lines: lines)
        if existing == nil { layer?.addSublayer(text) }
        text.contentsScale = style.scale
        return text
    }
}

extension WindowSwitcherTile {
    var hasPreview: Bool {
        preview != nil
    }

    func setCapturePending(_ pending: Bool) {
        guard isWaiting != pending else { return }
        isWaiting = pending
        arrangeIcon()
    }

    func updatePreview(_ frame: OverviewPreviewFrame?) {
        guard hasPicture, preview !== frame, frame == nil || !item.isMinimized else { return }
        let previous = preview
        CATransaction.begin()
        CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
        preview = frame
        picture.contents = frame?.surface
        picture.frame = frame.map(pictureFrame) ?? well.bounds
        arrangeIcon()
        CATransaction.commit()
    }

    private func pictureFrame(of frame: OverviewPreviewFrame) -> CGRect {
        let rect = frame.contentsRect
        let content = CGSize(
            width: CGFloat(frame.surface.width) * rect.width, height: CGFloat(frame.surface.height) * rect.height
        )
        let scale = max(well.bounds.width / content.width, well.bounds.height / content.height)
        let size = CGSize(width: CGFloat(frame.surface.width) * scale, height: CGFloat(frame.surface.height) * scale)
        return CGRect(
            x: (well.bounds.width - content.width * scale) / 2 - rect.minX * size.width, y: -rect.minY * size.height,
            width: size.width, height: size.height
        )
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        if hovered, closeButton.superview == nil { addSubview(closeButton) }
        closeButton.isHidden = !hovered
    }

    private func makeCloseButton() -> NSButton {
        let button = NSButton()
        button.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close Window")?
            .withSymbolConfiguration(
                .init(pointSize: 18, weight: .semibold).applying(.init(paletteColors: [.white, .systemRed]))
            )
        button.isBordered = false
        button.frame = CGRect(origin: closeButtonOrigin, size: CGSize(width: 24, height: 24))
        button.target = self
        button.action = #selector(closeWindow)
        button.toolTip = "Close Window"
        return button
    }

    @objc private func closeWindow() {
        onClose()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        if isHovered, closeButton.frame.contains(convert(point, from: superview)) { return closeButton }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onSelect()
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect()
        return true
    }
}
