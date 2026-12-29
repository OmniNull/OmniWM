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
    struct Focus: Equatable {
        let border: BorderConfig
        let corners: WindowCornerSample?
    }

    let root = CALayer()
    private let picture = CALayer()
    private let scale: CGFloat
    private var ring: NiriSlideRing?
    private var focus: Focus?

    init(size: CGSize, scale: CGFloat) {
        self.scale = scale
        root.bounds = CGRect(origin: .zero, size: size)
        root.anchorPoint = .zero
        picture.zPosition = 1
        root.addSublayer(picture)
    }

    func resize(to size: CGSize) {
        root.bounds = CGRect(origin: .zero, size: size)
        clearPicture()
        let current = focus
        focus = nil
        setFocus(current)
    }

    func setPicture(_ next: OverviewPreviewFrame) {
        picture.contents = next.surface
        picture.frame = next.frame(placingWindowAtTopLeftOf: root.bounds)
    }

    func clearPicture() {
        picture.contents = nil
    }

    func setFocus(_ next: Focus?) {
        guard focus != next else { return }
        focus = next
        guard let next, next.border.enabled else {
            ring?.root.isHidden = true
            return
        }
        let radii = next.corners?.radii ?? .systemDefault
        let ring = ring ?? NiriSlideRing()
        if self.ring == nil {
            root.addSublayer(ring.root)
            self.ring = ring
        }
        ring.root.isHidden = false
        ring.root.zPosition = next.border.aboveWindows ? 2 : 0
        ring.update(around: root.bounds.size, focus: next, radii: radii, scale: scale)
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

    func update(around size: CGSize, focus: NiriSlideWindowLayer.Focus, radii: WindowCornerRadii, scale: CGFloat) {
        let config = focus.border
        let geometry = config.resolvedGeometry(for: CGRect(origin: .zero, size: size), scale: scale)
        let color = BorderEffectLayers.cgColor(config.color)
        rim.frame = geometry.targetFrame
        rim.contentsScale = scale
        rim.setRim(width: geometry.width, color: color, radii: radii.normalized(to: size))
        effects.root.frame = geometry.surfaceFrame
        effects.updateEffects(
            geometry: geometry.localized(), cornerRadii: radii, config: config, baseColor: color, scale: scale,
            cornerContour: focus.corners?.contour
        )
        rim.rimOpacity = config.gradient?.enabled == true || focus.corners?.contour != nil ? 0 : 1
    }
}
