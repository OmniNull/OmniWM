// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class BarEditCard: NSPanel {
    struct Look {
        let fill: NSColor
        let ink: NSColor
    }

    private static let margin = BarEditTrack.band
    private static let padding = CGSize(width: 10, height: 6)
    private static let grip = CGSize(width: 14, height: 14)
    private static let longest: CGFloat = 260
    private static let tilt: CGFloat = -0.045
    private static let landing = 0.18

    private let registry: OwnedWindowRegistry
    private let card = CALayer()
    private var surfaceID: String?

    init(_ picture: NSImage, look: Look, scale: CGFloat, registry: OwnedWindowRegistry) {
        self.registry = registry
        let factor = min(1, Self.longest / max(1, picture.size.width, picture.size.height))
        let shown = CGSize(width: ceil(picture.size.width * factor), height: ceil(picture.size.height * factor))
        let size = CGSize(
            width: shown.width + Self.grip.width + Self.padding.width * 2,
            height: shown.height + Self.padding.height * 2
        )
        super.init(
            contentRect: CGRect(origin: .zero, size: size).insetBy(dx: -Self.margin, dy: -Self.margin),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        contentView = view
        draw(picture, shown: shown, size: size, look: look, scale: scale)
        root.addSublayer(card)
        let id = "workspace-bar-edit-card-\(ObjectIdentifier(self).hashValue)"
        surfaceID = id
        registry.register(self, surfaceId: id, policy: SurfacePolicy(
            kind: .dragGhost, hitTestPolicy: .passthrough, capturePolicy: .excluded,
            suppressesManagedFocusRecovery: false
        ))
    }

    isolated deinit {
        destroy()
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    var size: CGSize {
        card.bounds.size
    }

    func place(at origin: CGPoint) {
        setFrameOrigin(CGPoint(x: origin.x - Self.margin, y: origin.y - Self.margin))
    }

    func lift(from edge: PopupAttachment.Edge, animated: Bool) {
        orderFrontRegardless()
        let tilted = CATransform3DMakeRotation(Self.tilt, 0, 0, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.transform = tilted
        CATransaction.commit()
        guard animated else { return }
        let away = CGSize(width: size.width + Self.margin, height: size.height + Self.margin)
        let start = switch edge {
        case .below: CATransform3DMakeTranslation(0, away.height, 0)
        case .above: CATransform3DMakeTranslation(0, -away.height, 0)
        case .left: CATransform3DMakeTranslation(away.width, 0, 0)
        case .right: CATransform3DMakeTranslation(-away.width, 0, 0)
        }
        let spring = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.25)
        spring.keyPath = "transform"
        spring.fromValue = start
        spring.toValue = tilted
        card.add(spring, forKey: "lift")
    }

    func land(at center: CGPoint, beneath bar: NSWindow?, done: @escaping @MainActor () -> Void) {
        if let bar {
            level = bar.level
            order(.below, relativeTo: bar.windowNumber)
        }
        var target = frame
        target.origin = CGPoint(x: center.x - target.width / 2, y: center.y - target.height / 2)
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.landing)
        card.removeAnimation(forKey: "lift")
        card.transform = CATransform3DIdentity
        CATransaction.commit()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.landing
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(target, display: true)
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.destroy()
                done()
            }
        }
    }

    func destroy() {
        guard let surfaceID else { return }
        self.surfaceID = nil
        registry.unregister(surfaceId: surfaceID)
        orderOut(nil)
        close()
    }

    private func draw(_ picture: NSImage, shown: CGSize, size: CGSize, look: Look, scale: CGFloat) {
        card.frame = CGRect(origin: CGPoint(x: Self.margin, y: Self.margin), size: size)
        card.cornerRadius = 9
        card.cornerCurve = .continuous
        card.backgroundColor = look.fill.cgColor
        card.borderColor = look.ink.withAlphaComponent(0.35).cgColor
        card.borderWidth = 1
        card.shadowPath = CGPath(roundedRect: card.bounds, cornerWidth: 9, cornerHeight: 9, transform: nil)
        card.shadowColor = .black
        card.shadowOpacity = 0.4
        card.shadowRadius = 9
        card.shadowOffset = CGSize(width: 0, height: -5)
        let dots = CAShapeLayer()
        let path = CGMutablePath()
        for column in 0 ..< 2 {
            for row in 0 ..< 3 {
                path.addEllipse(in: CGRect(x: CGFloat(column) * 4, y: CGFloat(row) * 4.5, width: 2.2, height: 2.2))
            }
        }
        dots.path = path
        dots.fillColor = look.ink.withAlphaComponent(0.6).cgColor
        dots.position = CGPoint(x: Self.padding.width - 2, y: size.height / 2 - 5.6)
        card.addSublayer(dots)
        let image = CALayer()
        image.contents = (picture.isTemplate ? picture.tinted(look.ink) : picture)
            .layerContents(forContentsScale: scale)
        image.contentsScale = scale
        image.contentsGravity = .resizeAspect
        image.frame = CGRect(
            x: Self.padding.width + Self.grip.width, y: Self.padding.height, width: shown.width, height: shown.height
        )
        card.addSublayer(image)
    }
}

extension NSImage {
    fileprivate func tinted(_ color: NSColor) -> NSImage {
        let source = self
        return NSImage(size: size, flipped: false) { bounds in
            source.draw(in: bounds)
            color.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
    }
}
