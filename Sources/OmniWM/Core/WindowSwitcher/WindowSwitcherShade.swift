// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMLayerCorners
import QuartzCore

@MainActor
final class WindowSwitcherShade: NSPanel {
    static let fadeTime: CFTimeInterval = 0.2
    private static let fadeKey = "arrival"
    static let ringWidth: CGFloat = 5
    private static let iconSize: CGFloat = 152

    let darkness = WindowSwitcherStyle.layer()
    let hole = WindowSwitcherStyle.layer()
    let ring = WindowSwitcherStyle.layer()
    let card = WindowSwitcherStyle.layer()
    private let picture = WindowSwitcherStyle.layer()
    private let icon = WindowSwitcherStyle.layer()
    private let stand = WindowSwitcherShadeView()
    private var shown: OverviewPreviewFrame?
    var onPress: () -> Void = {}
    var onRelease: (CGPoint) -> Void = { _ in }

    init(display: CGRect) {
        super.init(
            contentRect: display, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        stand.wantsLayer = true
        stand.layer?.masksToBounds = true
        contentView = stand
        darkness.addSublayer(hole)
        for edge in [hole, ring] { edge.rimOpacity = 1 }
        card.masksToBounds = true
        picture.contentsGravity = .resizeAspect
        card.addSublayer(picture)
        card.addSublayer(icon)
        for part in [darkness, card, ring] { stand.layer?.addSublayer(part) }
        stand.onPress = { [weak self] in self?.onPress() }
        stand.onRelease = { [weak self] point in
            guard let self else { return }
            onRelease(convertPoint(toScreen: point))
        }
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    func arrive(fades: Bool, style: WindowSwitcherStyle) {
        darkness.frame = CGRect(origin: .zero, size: frame.size)
        card.backgroundColor = style.solid
        if fades {
            let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Self.fadeTime
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            stand.layer?.add(fade, forKey: Self.fadeKey)
        }
        orderFrontRegardless()
    }

    func leave() {
        orderOut(nil)
        stand.layer?.removeAnimation(forKey: Self.fadeKey)
        fill(nil, icon: nil)
    }

    func show(_ stage: WindowSwitcherStage?, tag: CALayer, style: WindowSwitcherStyle) {
        let showsHole = stage?.isPicture == false
        darkness.backgroundColor = showsHole ? nil : style.darkness
        hole.isHidden = !showsHole
        ring.isHidden = stage == nil
        card.isHidden = stage?.isPicture != true
        if ignoresMouseEvents != card.isHidden { ignoresMouseEvents = card.isHidden }
        if card.isHidden, showsPicture { fill(nil, icon: nil) }
        guard let stage else {
            if tag.superlayer === stand.layer { tag.removeFromSuperlayer() }
            return
        }
        if tag.superlayer !== stand.layer { stand.layer?.addSublayer(tag) }
        let lit = stage.lit.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let radii = stage.radii.normalized(to: lit.size)
        ring.frame = lit
        ring.setRim(width: Self.ringWidth, color: style.accent, radii: radii)
        guard stage.isPicture else {
            hole.frame = lit
            hole.setRim(width: frame.width + frame.height, color: style.darkness, radii: radii)
            return
        }
        card.frame = lit
        card.cornerRadius = radii.topLeft
        icon.frame = CGRect(
            x: (lit.width - Self.iconSize) / 2, y: (lit.height - Self.iconSize) / 2,
            width: Self.iconSize, height: Self.iconSize
        )
    }

    var showsPicture: Bool {
        shown != nil
    }

    func fill(_ frame: OverviewPreviewFrame?, icon image: NSImage?) {
        let previous = shown
        CATransaction.begin()
        CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
        shown = frame
        icon.contents = image
        icon.isHidden = frame != nil
        picture.contents = frame?.surface
        if let frame { picture.contentsRect = frame.layerContentsRect }
        picture.frame = card.bounds
        CATransaction.commit()
    }
}

@MainActor
private final class WindowSwitcherShadeView: NSView {
    var onPress: () -> Void = {}
    var onRelease: (CGPoint) -> Void = { _ in }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onPress()
    }

    override func mouseUp(with event: NSEvent) {
        onRelease(event.locationInWindow)
    }
}
