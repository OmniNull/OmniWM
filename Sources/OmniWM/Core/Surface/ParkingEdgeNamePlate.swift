// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

struct ParkingEdgeDestination: Equatable {
    let title: String
    let icon: CGImage?
    let following: Int
    let display: CGRect
    var isDark = true

    var detail: String {
        following > 0 ? "and \(following) more after it" : ""
    }
}

@MainActor
final class ParkingEdgeNamePlate: NSPanel {
    static let delay: Duration = .milliseconds(250)
    private static let shadowMargin: CGFloat = 28
    private static let distance: CGFloat = 10
    private static let widestText: CGFloat = 300
    private static let revealDuration: TimeInterval = 0.16

    private let key: ParkingEdgeMaskKey
    private let surfaceId: String
    private let plate = CALayer()
    private let icon = CALayer()
    private let name = OverviewRenderer.textLayer(size: 16, color: CGColor(gray: 1, alpha: 1))
    private let detail = OverviewRenderer.textLayer(size: 12, color: CGColor(gray: 1, alpha: 1))
    private(set) var destination: ParkingEdgeDestination?

    init(key: ParkingEdgeMaskKey) {
        self.key = key
        surfaceId = "parking-edge-name-\(key.monitorId.displayId)-\(key.side.rawValue)"
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        level = ParkingEdgeMaskWindow.windowLevel
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        let view = NSView()
        view.wantsLayer = true
        contentView = view
        plate.cornerCurve = .continuous
        plate.borderWidth = 1
        plate.shadowOpacity = 0.4
        plate.shadowRadius = 14
        plate.shadowOffset = CGSize(width: 0, height: -4)
        icon.contentsGravity = .resizeAspect
        view.layer?.addSublayer(plate)
        for layer in [icon, name, detail] { plate.addSublayer(layer) }
        SurfaceCoordinator.shared.register(
            window: self, id: surfaceId,
            policy: SurfacePolicy(
                kind: .parkingEdgeMask, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            )
        )
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    func show(_ next: ParkingEdgeDestination, beside fin: CGRect, animated: Bool) {
        guard next != destination || !isVisible else { return }
        let isNew = !isVisible
        destination = next
        let metrics = OverviewMetrics(displaySize: next.display.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let size = fill(next, style: .matching(isDark: next.isDark), unit: metrics.unit)
        let frame = Self.frame(size: size, beside: fin, side: key.side, on: next.display)
        setFrame(frame.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin), display: false)
        plate.frame = CGRect(origin: CGPoint(x: Self.shadowMargin, y: Self.shadowMargin), size: size)
        plate.shadowPath = CGPath(
            roundedRect: plate.bounds, cornerWidth: plate.cornerRadius, cornerHeight: plate.cornerRadius, transform: nil
        )
        for layer in [icon, name, detail] { layer.contentsScale = backingScaleFactor }
        CATransaction.commit()
        guard isNew else { return }
        orderFrontRegardless()
        if animated { reveal() }
    }

    func hide() {
        destination = nil
        guard isVisible else { return }
        plate.removeAllAnimations()
        orderOut(nil)
    }

    func destroy() {
        SurfaceCoordinator.shared.unregister(id: surfaceId)
        hide()
        close()
    }

    static func frame(
        size: CGSize, beside fin: CGRect, side: ParkingEdgeMaskKey.Side, on display: CGRect
    ) -> CGRect {
        let origin = switch side {
        case .left: CGPoint(x: fin.maxX + distance, y: fin.midY - size.height / 2)
        case .right: CGPoint(x: fin.minX - distance - size.width, y: fin.midY - size.height / 2)
        case .top: CGPoint(x: fin.midX - size.width / 2, y: fin.minY - distance - size.height)
        case .bottom: CGPoint(x: fin.midX - size.width / 2, y: fin.maxY + distance)
        }
        return FloatingFrameGeometry.clamped(
            CGRect(origin: origin, size: size), in: display.insetBy(dx: distance, dy: distance)
        )
    }

    private func fill(_ next: ParkingEdgeDestination, style: OverviewRenderStyle, unit: CGFloat) -> CGSize {
        plate.backgroundColor = style.plate
        plate.borderColor = style.barBorder
        plate.cornerRadius = 18 * unit
        icon.contents = next.icon
        name.setFont(.systemFont(ofSize: 16 * unit, weight: .semibold))
        detail.setFont(.systemFont(ofSize: 12.5 * unit, weight: .medium))
        name.string = next.title
        detail.string = next.detail
        name.foregroundColor = style.text
        detail.foregroundColor = style.secondaryText
        let height = 52 * unit, iconSize = next.icon == nil ? 0 : 31 * unit
        let start = 14 * unit + iconSize + (next.icon == nil ? 0 : 11 * unit)
        let width = min(Self.widestText * unit, max(name.naturalWidth, detail.naturalWidth))
        icon.frame = CGRect(x: 14 * unit, y: (height - iconSize) / 2, width: iconSize, height: iconSize)
        if next.detail.isEmpty {
            name.centerVertically(in: CGRect(x: start, y: 0, width: width, height: height))
        } else {
            name.centerVertically(in: CGRect(x: start, y: height / 2 - 2 * unit, width: width, height: 21 * unit))
            detail.centerVertically(in: CGRect(x: start, y: height / 2 - 19 * unit, width: width, height: 17 * unit))
        }
        return CGSize(width: ceil(start + width + 18 * unit), height: height)
    }

    private func reveal() {
        let offset: CGFloat = key.side == .left || key.side == .bottom ? -8 : 8
        let slide = CABasicAnimation(
            keyPath: key.side == .left || key.side == .right ? "transform.translation.x" : "transform.translation.y"
        )
        slide.fromValue = offset
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        for animation in [slide, fade] {
            animation.duration = Self.revealDuration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            plate.add(animation, forKey: animation.keyPath)
        }
    }
}
