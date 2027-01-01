// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import IOSurface
import QuartzCore

@MainActor
final class OverviewWindowLayer {
    let root = CALayer()
    let thumbnail = CALayer()
    let border = CALayer()
    private let backing = CALayer()
    let caption = OverviewCaptionLayer()
    private let picture = CALayer()
    let placeholder = CALayer()
    private let closeButton = CALayer()
    private let closeMark = CAShapeLayer()
    private let taken = CAShapeLayer()
    private var tabHolder: CALayer?
    private var tabControlBottom: CGFloat = .infinity
    private var tabControlClearsCloseButton = false
    private var focusEffects: BorderEffectLayers?
    private struct FocusEffectKey: Equatable {
        let config: BorderConfig
        let bounds: CGRect
        let contentsScale: CGFloat
    }

    private var focusEffectKey: FocusEffectKey?
    private var contentsScale: CGFloat = 1
    private var metrics = OverviewMetrics()
    var orderIndex: Int?
    var limits: ClosedRange<CGFloat> = -.infinity ... .infinity
    private(set) var preview: OverviewPreviewFrame?
    private var previewContentSize = CGSize.zero
    private var isRevealing = false
    private var activeTransition: OverviewNativeTransition?
    private static let borderWidth: CGFloat = 1
    static let selectedBorderWidth: CGFloat = 3

    init() {
        root.addSublayer(backing)
        root.addSublayer(picture)
        picture.masksToBounds = true
        picture.addSublayer(placeholder)
        placeholder.contentsGravity = .resizeAspect
        picture.addSublayer(thumbnail)
        thumbnail.contentsGravity = .resize
        root.addSublayer(border)
        root.addSublayer(caption.root)
        root.addSublayer(closeButton)
        closeButton.addSublayer(closeMark)
        closeMark.lineCap = .round
        taken.fillColor = nil
        taken.isHidden = true
        root.addSublayer(taken)
    }

    func updateContent(_ window: OverviewWindowItem, state: OverviewRenderState, contentsScale: CGFloat) {
        self.contentsScale = contentsScale
        if metrics != state.metrics {
            metrics = state.metrics
            closeMark.path = nil
            taken.path = nil
        }
        if (placeholder.contents as AnyObject?) !== window.appIcon { placeholder.contents = window.appIcon }
        picture.backgroundColor = state.palette.style.window
        picture.cornerRadius = metrics.windowCornerRadius
        caption.updateContent(window, state: state, contentsScale: contentsScale)
    }

    func updateGeometry(
        _ window: OverviewWindowItem,
        frame: CGRect,
        state: OverviewRenderState,
        transition: OverviewNativeTransition? = nil,
        replacing: Bool = false,
        time: CFTimeInterval = CACurrentMediaTime(),
        anchored: Bool = false
    ) {
        let motion = transition.map { _ in motionLayers.map { OverviewLayerMotion($0) } } ?? []
        activeTransition = transition
        root.frame = frame
        let compact = window.isCompact(state.metrics)
        root.backgroundColor = compact ? state.palette.style.compactWindow : nil
        root.cornerRadius = compact ? metrics.windowCornerRadius : 0
        let coverage = anchored && preview != nil && !compact ? 1 : state.progress
        root.opacity = Float(coverage * opacity(of: window, state: state))
        picture.isHidden = compact
        picture.frame = pictureFrame(compact: compact, progress: state.progress)
        let iconSize = min(picture.bounds.width, picture.bounds.height) / 2
        placeholder.frame = CGRect(
            x: picture.bounds.midX - min(iconSize, 64 * metrics.unit) / 2,
            y: picture.bounds.midY - min(iconSize, 64 * metrics.unit) / 2,
            width: min(iconSize, 64 * metrics.unit), height: min(iconSize, 64 * metrics.unit)
        )
        updateThumbnailGeometry()
        placeTabHolder()
        updateEmphasis(window, state: state)
        if let transition {
            for snapshot in motion { snapshot.apply(transition, at: time, replacing: replacing) }
        }
    }

    private func opacity(of window: OverviewWindowItem, state: OverviewRenderState) -> Double {
        if window.handle == state.takenHandle { return OverviewRenderStyle.takenOpacity }
        return window.matchesSearch || state.takenHandle != nil ? 1 : OverviewRenderStyle.foundOpacity
    }

    private func pictureFrame(compact: Bool, progress: Double) -> CGRect {
        let caption = compact ? 0 : metrics.caption * CGFloat(progress)
        return CGRect(
            x: 0, y: caption, width: root.bounds.width, height: max(0, root.bounds.height - caption)
        )
    }

    func updateEmphasis(_ window: OverviewWindowItem, state: OverviewRenderState) {
        let selected = window.handle == state.selectedWindowHandle
        let hovered = window.handle == state.hoveredWindowHandle && state.takenHandle == nil
        let compact = window.isCompact(metrics)
        var captionBounds = root.bounds
        if compact { captionBounds.size.height = min(captionBounds.height, tabControlBottom - 2 * metrics.unit) }
        caption.updateGeometry(
            in: captionBounds, compact: compact,
            emphasis: !window.matchesSearch ? .none : selected ? .chosen : hovered ? .pointed : .none,
            limits: limits.lowerBound - root.frame.minX ... limits.upperBound - root.frame.minX
        )
        caption.root.opacity = compact ? 1 : Float(state.progress)
        root.zPosition = hovered ? 2 : selected ? 1 : 0
        let ring = root.bounds.insetBy(dx: -metrics.unit, dy: -metrics.unit)
        backing.isHidden = !selected && !hovered
        backing.frame = ring
        backing.cornerRadius = metrics.windowCornerRadius + metrics.unit
        backing.backgroundColor = selected ? state.palette.selectedFill : state.palette.style.pointedFill
        updateBorder(
            around: selected || hovered ? ring : compact ? root.bounds : picture.frame,
            selected: selected, hovered: hovered, state
        )
        updateCloseButton(hovered: hovered, state: state)
        updateTaken(window.handle == state.takenHandle, state: state)
    }

    private func updateBorder(
        around frame: CGRect, selected: Bool, hovered: Bool, _ state: OverviewRenderState
    ) {
        let radius = metrics.windowCornerRadius
        guard selected, var config = state.palette.focusBorder, state.progress == 1 || focusEffects != nil else {
            let width = selected ? Self.selectedBorderWidth * metrics.unit : hovered ? 1.5 * metrics.unit : Self
                .borderWidth
            border.frame = selected || hovered ? frame.insetBy(dx: -width, dy: -width) : frame
            border.borderWidth = width
            border.cornerRadius = selected || hovered ? radius + metrics.unit + width : radius
            border.borderColor = OverviewRenderer.borderColor(
                isSelected: selected, isHovered: hovered, palette: state.palette
            )
            focusEffects?.root.isHidden = true
            return
        }
        let share = Self.selectedBorderWidth * metrics.unit / max(1, config.width)
        config.width *= share
        if let radius = config.glow?.radius { config.glow?.radius = radius * min(1, share) }
        let geometry = config.resolvedGeometry(for: frame, scale: contentsScale)
        border.frame = geometry.targetFrame.insetBy(dx: -geometry.width, dy: -geometry.width)
        border.borderWidth = geometry.width
        border.cornerRadius = radius + metrics.unit + geometry.width
        border.borderColor = state.palette.selectedBorder
        let hasEffects = config.enabled && (config.gradient?.enabled == true || config.glow?.enabled == true)
        if hasEffects { updateFocusEffects(config, around: frame, geometry: geometry, state: state) }
        focusEffects?.root.isHidden = !hasEffects
        if config.enabled, config.gradient?.enabled == true {
            border.borderColor = CGColor(gray: 0, alpha: 0)
        }
    }

    private func updateCloseButton(hovered: Bool, state: OverviewRenderState) {
        let size = 21 * metrics.unit
        let fits = root.bounds.width >= 92 * metrics.unit && root.bounds.height >= 46 * metrics.unit
        closeButton.isHidden = !hovered || !fits
        closeButton.frame = CGRect(
            x: root.bounds.maxX - size - 6 * metrics.unit, y: root.bounds.maxY - size - 6 * metrics.unit,
            width: size, height: size
        )
        guard !closeButton.isHidden else { return }
        let style = state.palette.style
        closeButton.cornerRadius = size / 2
        closeButton.backgroundColor = state.closeButtonHovered ? style.closeButtonPointed : style.closeButton
        closeMark.strokeColor = style.closeButtonMark
        guard closeMark.path == nil else { return }
        closeMark.lineWidth = 1.8 * metrics.unit
        let inset = size * 0.32
        let path = CGMutablePath()
        path.move(to: CGPoint(x: inset, y: inset))
        path.addLine(to: CGPoint(x: size - inset, y: size - inset))
        path.move(to: CGPoint(x: size - inset, y: inset))
        path.addLine(to: CGPoint(x: inset, y: size - inset))
        closeMark.path = path
    }

    private func updateTaken(_ isTaken: Bool, state: OverviewRenderState) {
        taken.isHidden = !isTaken
        guard isTaken else { return }
        taken.strokeColor = state.palette.style.takenBorder
        if taken.path == nil {
            taken.lineWidth = 2.3 * metrics.unit
            taken.lineDashPattern = [6 * metrics.unit, 5 * metrics.unit].map { NSNumber(value: Double($0)) }
        } else if taken.bounds.size == root.bounds.size { return }
        taken.frame = root.bounds
        let bounds = root.bounds.insetBy(dx: taken.lineWidth / 2, dy: taken.lineWidth / 2)
        taken.path = CGPath(
            roundedRect: bounds, cornerWidth: min(metrics.windowCornerRadius, bounds.width / 2),
            cornerHeight: min(metrics.windowCornerRadius, bounds.height / 2), transform: nil
        )
    }

    func updatePreview(_ frame: OverviewPreviewFrame?, animated: Bool = false) {
        if frame == nil || !animated { finishPreviewReveal() }
        guard preview !== frame else { return }
        let previous = preview
        let motion = activeTransition.map { _ in OverviewLayerMotion(thumbnail) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { withExtendedLifetime(previous) {} }
        preview = frame
        thumbnail.contents = frame?.surface
        thumbnail.contentsRect = frame?.contentsRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        previewContentSize = frame.map {
            CGSize(
                width: CGFloat($0.surface.width) * $0.contentsRect.width,
                height: CGFloat($0.surface.height) * $0.contentsRect.height
            )
        } ?? .zero
        updateThumbnailGeometry()
        if (previous == nil) != (frame == nil) { placeholder.opacity = frame == nil ? 1 : 0 }
        if let activeTransition { motion?.apply(activeTransition, at: CACurrentMediaTime(), replacing: false) }
        if previous == nil, frame != nil, animated {
            isRevealing = true
            fade(thumbnail, from: 0, to: 1)
            fade(placeholder, from: 1, to: 0)
        }
        CATransaction.commit()
    }

    private func fade(_ layer: CALayer, from start: Double, to end: Double) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = start
        animation.toValue = end
        animation.duration = 0.15
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "overview.previewReveal")
    }

    func finishPreviewReveal() {
        guard isRevealing else { return }
        isRevealing = false
        thumbnail.removeAnimation(forKey: "overview.previewReveal")
        placeholder.removeAnimation(forKey: "overview.previewReveal")
    }

    private var motionLayers: [CALayer] {
        var layers = [root, picture, thumbnail, placeholder, border, closeButton] + caption.motionLayers
        if let tabHolder { layers.append(tabHolder) }
        if let focusEffects { layers.append(focusEffects.root) }
        return layers
    }

    func cancelAnimation() {
        activeTransition = nil
        for layer in motionLayers { OverviewLayerMotion.remove(from: layer) }
    }

    func hit(at point: CGPoint) -> Bool? {
        let frame = displayedFrame
        let bounds = OverviewLayerMotion.displayedBounds(of: root)
        guard !root.isHidden, OverviewLayerMotion.displayedOpacity(of: root) > 0,
              frame.contains(point) else { return nil }
        let local = CGPoint(
            x: point.x - frame.minX + bounds.minX,
            y: point.y - frame.minY + bounds.minY
        )
        let size = 21 * metrics.unit
        return bounds.width >= 92 * metrics.unit && bounds.height >= 46 * metrics.unit
            && local.x >= bounds.maxX - size - 6 * metrics.unit && local.y >= bounds.maxY - size - 6 * metrics.unit
    }

    var displayedFrame: CGRect {
        OverviewLayerMotion.displayedFrame(of: root)
    }

    var showsCloseButton: Bool {
        !closeButton.isHidden
    }

    var isAnimating: Bool {
        root.animation(forKey: "overview.position") != nil
            || root.animation(forKey: "overview.bounds") != nil
            || root.animation(forKey: "overview.opacity") != nil
    }

    private func updateThumbnailGeometry() {
        let width = picture.bounds.width
        let height = previewContentSize.width > 0
            ? width * previewContentSize.height / previewContentSize.width : picture.bounds.height
        thumbnail.frame = CGRect(x: 0, y: picture.bounds.height - height, width: width, height: height)
    }
}

extension OverviewWindowLayer {
    func showTabControl(_ control: CALayer, clearsCloseButton: Bool) {
        let holder = tabHolder ?? CALayer()
        if tabHolder == nil {
            holder.masksToBounds = true
            root.insertSublayer(holder, below: closeButton)
            tabHolder = holder
        }
        tabControlClearsCloseButton = clearsCloseButton
        tabControlBottom = control.frame.minY
        if control.superlayer !== holder { holder.addSublayer(control) }
    }

    func removeTabControl() {
        tabHolder?.removeFromSuperlayer()
        tabHolder = nil
        tabControlBottom = .infinity
    }

    private func placeTabHolder() {
        let top = tabControlClearsCloseButton ? 30 * metrics.unit : 0
        tabHolder?.frame = CGRect(
            x: 0, y: 0, width: root.bounds.width, height: max(0, root.bounds.height - top)
        )
    }

    private func updateFocusEffects(
        _ config: BorderConfig, around frame: CGRect, geometry: BorderConfig.ResolvedGeometry,
        state: OverviewRenderState
    ) {
        let effects: BorderEffectLayers
        if let focusEffects {
            effects = focusEffects
        } else {
            effects = BorderEffectLayers()
            root.insertSublayer(effects.root, below: border)
            focusEffects = effects
        }
        let key = FocusEffectKey(config: config, bounds: frame, contentsScale: contentsScale)
        guard focusEffectKey != key else { return }
        focusEffectKey = key
        effects.root.frame = geometry.surfaceFrame
        effects.updateEffects(
            geometry: geometry.localized(),
            cornerRadii: WindowCornerRadii(uniform: metrics.windowCornerRadius),
            config: config,
            baseColor: state.palette.selectedBorder,
            scale: contentsScale
        )
    }
}
