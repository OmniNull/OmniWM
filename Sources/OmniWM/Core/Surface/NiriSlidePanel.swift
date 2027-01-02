// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMLayerCorners
import QuartzCore

@MainActor
final class NiriSlidePanel: NSPanel {
    private static let fadeKey = "landing"
    static let landingFade: CFTimeInterval = 0.08

    let content = CALayer()
    private let root = CALayer()
    private let wallpaper = CALayer()

    private(set) var isRevealed = false
    private var wallpaperReservation: PreviewCaptureCoordinator.Reservation?

    init(area: CGRect, monitorFrame: CGRect) {
        super.init(
            contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        root.frame = CGRect(origin: .zero, size: area.size)
        root.masksToBounds = true
        root.opacity = 0
        wallpaper.frame = monitorFrame.offsetBy(dx: -area.minX, dy: -area.minY)
        wallpaper.contentsGravity = .resizeAspectFill
        content.frame = root.bounds
        root.addSublayer(wallpaper)
        root.addSublayer(content)
        let view = NSView(frame: root.frame)
        view.wantsLayer = true
        view.layer = root
        contentView = view
        isOpaque = false
        backgroundColor = .clear
        level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    var hasWallpaper: Bool {
        wallpaper.contents != nil
    }

    func setWallpaper(_ image: CGImage, reservation: PreviewCaptureCoordinator.Reservation) {
        wallpaperReservation = reservation
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wallpaper.contents = image
        CATransaction.commit()
    }

    func discardWallpaper() {
        wallpaper.contents = nil
        wallpaperReservation = nil
    }

    func reveal() {
        guard !isRevealed else { return }
        isRevealed = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.removeAnimation(forKey: Self.fadeKey)
        root.opacity = 1
        CATransaction.commit()
    }

    func conceal(fading completion: (@MainActor () -> Void)? = nil) {
        isRevealed = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.removeAnimation(forKey: Self.fadeKey)
        if let completion {
            CATransaction.setCompletionBlock(completion)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = Self.landingFade
            root.add(fade, forKey: Self.fadeKey)
        }
        root.opacity = 0
        CATransaction.commit()
    }
}

@MainActor
final class NiriSlideWindowLayer {
    struct Outline: Equatable {
        let border: BorderConfig
        let corners: WindowCornerSample?
    }

    private struct Shadow {
        let opacity: Float
        let radius: CGFloat
        let offset: CGFloat

        static let focused = Shadow(opacity: 0.63, radius: 22, offset: -16)
        static let other = Shadow(opacity: 0.35, radius: 12, offset: -6)
    }

    let root = CALayer()
    private let picture = CALayer()
    private let scale: CGFloat
    private var ring: NiriSlideRing?
    private var focus: Outline?
    private var unfocused: Outline?

    init(size: CGSize, scale: CGFloat) {
        self.scale = scale
        root.bounds = CGRect(origin: .zero, size: size)
        root.anchorPoint = .zero
        picture.frame = root.bounds
        picture.contentsScale = scale
        picture.contentsGravity = .topLeft
        picture.shadowColor = .black
        picture.zPosition = 1
        root.addSublayer(picture)
        apply(.other, cornerRadius: WindowCornerRadii.systemDefault.topLeft)
    }

    func resize(to size: CGSize) {
        root.bounds = CGRect(origin: .zero, size: size)
        picture.frame = root.bounds
        clearPicture()
        dress()
    }

    func setPicture(_ next: OverviewPreviewFrame) {
        picture.contents = next.surface
        picture.contentsRect = next.layerContentsRect
    }

    func clearPicture() {
        picture.contents = nil
    }

    func setFocus(_ next: Outline?) {
        guard focus != next else { return }
        focus = next
        dress()
    }

    func setUnfocused(_ next: Outline?) {
        guard unfocused != next else { return }
        unfocused = next
        if focus == nil { dress() }
    }

    private func dress() {
        let radii = focus?.corners?.radii ?? .systemDefault
        apply(focus == nil ? .other : .focused, cornerRadius: radii.topLeft)
        guard let outline = focus ?? unfocused, outline.border.enabled else {
            ring?.root.isHidden = true
            return
        }
        let ring = ring ?? NiriSlideRing()
        if self.ring == nil {
            root.addSublayer(ring.root)
            self.ring = ring
        }
        ring.root.isHidden = false
        ring.root.zPosition = outline.border.aboveWindows ? 2 : 0
        ring.update(around: root.bounds.size, as: outline, scale: scale)
    }

    private func apply(_ shadow: Shadow, cornerRadius: CGFloat) {
        picture.shadowOpacity = shadow.opacity
        picture.shadowRadius = shadow.radius
        picture.shadowOffset = CGSize(width: 0, height: shadow.offset)
        picture.shadowPath = CGPath(
            roundedRect: picture.bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil
        )
    }
}

@MainActor
private final class NiriSlideRing {
    let root = CALayer()
    private let rim = CALayer()
    private let effects = BorderEffectLayers()

    init() {
        rim.cornerCurve = .continuous
        root.addSublayer(effects.root)
        root.addSublayer(rim)
    }

    func update(around size: CGSize, as outline: NiriSlideWindowLayer.Outline, scale: CGFloat) {
        let config = outline.border
        let radii = outline.corners?.radii ?? .systemDefault
        let geometry = config.resolvedGeometry(for: CGRect(origin: .zero, size: size), scale: scale)
        let color = BorderEffectLayers.cgColor(config.color)
        rim.frame = geometry.targetFrame
        rim.contentsScale = scale
        rim.setRim(width: geometry.width, color: color, radii: radii.normalized(to: size))
        effects.root.frame = geometry.surfaceFrame
        effects.updateEffects(
            geometry: geometry.localized(), cornerRadii: radii, config: config, baseColor: color, scale: scale,
            cornerContour: outline.corners?.contour
        )
        rim.rimOpacity = config.gradient?.enabled == true || outline.corners?.contour != nil ? 0 : 1
    }
}
