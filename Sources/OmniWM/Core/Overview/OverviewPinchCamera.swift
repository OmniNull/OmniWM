// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

enum OverviewPinch: Equatable {
    case began(CGPoint, magnification: CGFloat)
    case changed(magnification: CGFloat)
    case ended(CGPoint, magnification: CGFloat)
    case cancelled

    init?(_ event: NSEvent, pointer: () -> CGPoint?) {
        switch event.phase {
        case .began:
            guard let point = pointer() else { return nil }
            self = .began(point, magnification: event.magnification)
        case .changed:
            self = .changed(magnification: event.magnification)
        case .ended:
            guard let point = pointer() else { return nil }
            self = .ended(point, magnification: event.magnification)
        case .cancelled:
            self = .cancelled
        default:
            return nil
        }
    }

    func mapPoint(_ transform: (CGPoint) -> CGPoint) -> OverviewPinch {
        switch self {
        case let .began(point, magnification): .began(transform(point), magnification: magnification)
        case let .ended(point, magnification): .ended(transform(point), magnification: magnification)
        case .changed,
             .cancelled: self
        }
    }
}

@MainActor
final class OverviewPinchCamera {
    let layer = CALayer()
    private static let config = SpatialCameraConfig(
        minScale: 1, maxScale: 2, overviewScale: 1, rubberBandResistance: 0, snapToFocusThreshold: 1.5
    )
    private static let returnKey = "overview.cameraReturn"
    private var viewport = SpatialCameraViewport(config: config)
    private var target: WindowHandle?
    private var returnStart: SpatialCameraTransform?
    private var overviewIsSettledOpen = false
    private var animationsEnabled = true

    var isTracking: Bool {
        target != nil
    }

    init() {
        layer.anchorPoint = .zero
    }

    func updateLayout(_ layout: OverviewLayout, state: OverviewState, animationsEnabled: Bool) {
        overviewIsSettledOpen = state.isOpen && !state.isAnimating
        self.animationsEnabled = animationsEnabled
        guard let target else { return }
        let window = layout.window(for: target)
        if !overviewIsSettledOpen || window?.isDisplayed != true || window?.matchesSearch != true { reset() }
    }

    func begin(at point: CGPoint, magnification: CGFloat, in bounds: CGRect, hitTest: (CGPoint) -> WindowHandle?) {
        guard overviewIsSettledOpen else { return }
        guard let target = hitTest(point) else {
            reset()
            return
        }
        let transform = displayedTransform()
        viewport = SpatialCameraViewport(config: Self.config, initial: transform)
        viewport.beginGesture(anchor: transform.unproject(point: point))
        self.target = target
        returnStart = nil
        layer.removeAnimation(forKey: Self.returnKey)
        update(magnification: magnification, in: bounds)
    }

    func update(magnification: CGFloat, in bounds: CGRect) {
        guard isTracking else { return }
        viewport.updateMagnify(delta: magnification)
        keepGridInView(bounds)
        let transform = viewport.current.caTransform3D
        OverviewRenderer.withoutAnimation { layer.transform = transform }
    }

    func end(
        at point: CGPoint,
        magnification: CGFloat,
        in bounds: CGRect,
        hitTest: (CGPoint) -> WindowHandle?
    ) -> WindowHandle? {
        guard let target else { return nil }
        update(magnification: magnification, in: bounds)
        let focus = viewport.endGesture() == .focusedWindow && hitTest(point) === target
        reset(animated: animationsEnabled)
        return focus ? target : nil
    }

    func cancel() {
        if isTracking { reset(animated: animationsEnabled) }
    }

    func scenePoint(at point: CGPoint) -> CGPoint {
        guard isTracking || returnStart != nil else { return point }
        return displayedTransform().unproject(point: point)
    }

    func reset(animated: Bool = false) {
        guard isTracking || returnStart != nil else { return }
        let from = isTracking ? viewport.current : .identity
        target = nil
        returnStart = nil
        OverviewRenderer.withoutAnimation {
            layer.removeAnimation(forKey: Self.returnKey)
            layer.transform = CATransform3DIdentity
        }
        guard animated, !from.affineTransform.isIdentity else { return }
        let now = CACurrentMediaTime()
        let transition = OverviewNativeTransition(generation: 0, startTime: now, from: 0, to: 1)
        let spring = transition.makeAnimation(keyPath: "transform")
        spring.beginTime = layer.convertTime(now, from: nil)
        spring.fromValue = NSValue(caTransform3D: from.caTransform3D)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        layer.add(spring, forKey: Self.returnKey)
        returnStart = from
    }

    private func keepGridInView(_ bounds: CGRect) {
        guard viewport.current.translation != .zero else { return }
        let grid = viewport.current.project(rect: bounds)
        viewport.updatePan(delta: CGPoint(
            x: min(0, bounds.minX - grid.minX) + max(0, bounds.maxX - grid.maxX),
            y: min(0, bounds.minY - grid.minY) + max(0, bounds.maxY - grid.maxY)
        ))
    }

    private func displayedTransform() -> SpatialCameraTransform {
        if isTracking { return viewport.current }
        guard let returnStart else { return .identity }
        guard layer.animation(forKey: Self.returnKey) != nil else {
            self.returnStart = nil
            return .identity
        }
        guard let transform = layer.presentation()?.affineTransform() else { return returnStart }
        return SpatialCameraTransform(scale: transform.a, translation: CGPoint(x: transform.tx, y: transform.ty))
    }
}
