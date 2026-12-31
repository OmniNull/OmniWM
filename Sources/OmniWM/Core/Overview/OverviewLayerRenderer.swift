// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class OverviewLayerRenderer {
    static let closeRevealKey = "overview.closeReveal"

    let root = CALayer()
    private let backdropGroup = CALayer()
    weak var desktopLayer: CALayer?
    private var presentationProgress: Double = 0
    var windowMasks: [WindowHandle: CALayer] = [:]
    private let backdrop = CALayer()
    private let completionLayer = CALayer()
    private(set) var activeTransition: OverviewNativeTransition?
    var reflowTransition: OverviewNativeTransition?
    private var reflowGeneration: UInt64 = 0
    var reflowArrivals: Set<WindowHandle> = []
    let content = CALayer()
    let blocks = CALayer()
    private let cards = CALayer()
    let headers = CALayer()
    let newWorkspace = OverviewNewWorkspaceLayer()
    let dropTarget = CAShapeLayer()
    let selectionOutline = CAShapeLayer()
    let topBand = CAGradientLayer()
    var topBandAppearance: TopBandAppearance?
    let search = OverviewSearchLayer()
    let controls = OverviewControlsLayer()
    let notice = OverviewNoticeLayer()
    let placeLabel = OverviewPillLayer()
    var labeledHandle: WindowHandle?
    private(set) var windowLayers: [WindowHandle: OverviewWindowLayer] = [:]
    var blockLayers: [WorkspaceDescriptor.ID: OverviewBlockLayer] = [:]
    var tabControlLayers: [WindowHandle: CALayer] = [:]
    var previewForHandle: ((WindowHandle) -> OverviewPreviewFrame?)?
    private var previewAnimationsEnabled = true
    var contentsScale: CGFloat = 1

    init() {
        root.masksToBounds = true
        root.addSublayer(backdropGroup)
        backdropGroup.addSublayer(backdrop)
        root.addSublayer(completionLayer)
        root.addSublayer(content)
        for layer in [blocks, headers, cards, dropTarget, selectionOutline] { content.addSublayer(layer) }
        dropTarget.zPosition = 2
        selectionOutline.zPosition = 2
        blocks.addSublayer(newWorkspace.root)
        root.addSublayer(topBand)
        root.addSublayer(search.root)
        root.addSublayer(controls.root)
        root.addSublayer(placeLabel.root)
        root.addSublayer(notice.root)
        selectionOutline.fillColor = nil
    }

    var fadingLayers: [CALayer] {
        [blocks, headers, dropTarget, selectionOutline, topBand, search.root, controls.root]
    }

    private var cameraLayers: [CALayer] {
        [blocks, headers, dropTarget, selectionOutline]
    }

    func updateLayout(
        _ layout: OverviewLayout,
        state: OverviewRenderState,
        caretAnimated: Bool,
        update: OverviewLayoutUpdate = .preserve,
        animationsEnabled: Bool = true
    ) {
        previewAnimationsEnabled = animationsEnabled
        if !animationsEnabled {
            for layers in windowLayers.values { layers.finishPreviewReveal() }
        }
        if update == .immediate || !animationsEnabled { cancelReflow() }
        let reflow = (update == .structural || update == .viewport) && animationsEnabled
            && state.progress == 1 && activeTransition == nil && !root.bounds.isEmpty
        let motion = reflow || reflowTransition != nil ? chromeMotionLayers.map { OverviewLayerMotion($0) } : []
        if reflow, update == .structural { rememberArrivals(in: layout) }
        OverviewRenderer.withoutAnimation {
            reconcileWindows(layout, state: state)
            updateBlocks(layout, state: state)
            updateTabControls(layout, state: state)
            search.update(layout, state: state, caretAnimated: caretAnimated, contentsScale: contentsScale)
            updateSelectionOutline(layout, state: state)
            updatePlacement(layout, state: state)
        }
        if reflow {
            reflowGeneration &+= 1
            reflowTransition = OverviewNativeTransition(
                generation: reflowGeneration,
                startTime: CACurrentMediaTime(),
                from: 0,
                to: 1
            )
            updatePresentation(layout, state: state, replacing: true)
            reflowArrivals.removeAll(keepingCapacity: true)
        }
        if let reflowTransition {
            for snapshot in motion {
                snapshot.apply(reflowTransition, at: CACurrentMediaTime(), replacing: reflow)
            }
        }
    }

    private func rememberArrivals(in layout: OverviewLayout) {
        reflowArrivals = Set(layout.workspaceSections.flatMap { section in
            section.windows.compactMap { window in
                window.isDisplayed && windowLayers[window.handle]?.root.isHidden != false ? window.handle : nil
            }
        })
    }

    func installAnimation(
        _ transition: OverviewNativeTransition,
        layout: OverviewLayout,
        state: OverviewRenderState,
        completion: OverviewAnimationCompletion
    ) {
        reflowTransition = nil
        reflowArrivals.removeAll(keepingCapacity: true)
        for mask in windowMasks.values { OverviewLayerMotion.remove(from: mask) }
        activeTransition = transition
        updatePresentation(layout, state: state, replacing: true)
        let animation = transition.makeAnimation(keyPath: "opacity")
        animation.beginTime = completionLayer.convertTime(transition.startTime, from: nil)
        animation.fromValue = 0
        animation.toValue = 1
        animation.delegate = completion
        completionLayer.add(animation, forKey: "overview.completion")
        root.removeAnimation(forKey: Self.closeRevealKey)
        if let reveal = transition.makeCloseReveal() {
            reveal.beginTime = root.convertTime(transition.startTime, from: nil)
            root.add(reveal, forKey: Self.closeRevealKey)
        }
    }

    func cancelAnimation() {
        activeTransition = nil
        reflowTransition = nil
        reflowArrivals.removeAll(keepingCapacity: true)
        completionLayer.removeAnimation(forKey: "overview.completion")
        if root.animation(forKey: Self.closeRevealKey) != nil {
            OverviewRenderer.withoutAnimation {
                root.opacity = OverviewLayerMotion.displayedOpacity(of: root, animationKey: Self.closeRevealKey)
                root.removeAnimation(forKey: Self.closeRevealKey)
            }
        }
        for layer in [backdropGroup, content] + fadingLayers + chromeMotionLayers {
            OverviewLayerMotion.remove(from: layer)
        }
        if let desktopLayer { OverviewLayerMotion.remove(from: desktopLayer) }
        for layer in cameraLayers { OverviewCameraMotion.remove(from: layer) }
        for layers in windowLayers.values { layers.cancelAnimation() }
        for mask in windowMasks.values { OverviewLayerMotion.remove(from: mask) }
    }

    func windowHit(at point: CGPoint, layout: OverviewLayout) -> OverviewLayout.WindowHit? {
        let displayedContent = OverviewLayerMotion.displayedFrame(of: content)
        let local = CGPoint(x: point.x - displayedContent.minX, y: point.y - displayedContent.minY)
        for section in layout.workspaceSections.reversed() {
            if presentationProgress == 1, activeTransition == nil, !section.contentFrame.contains(local) { continue }
            for window in section.windows.reversed() where window.matchesSearch && window.isDisplayed {
                if let close = windowLayers[window.handle]?.hit(at: local) {
                    return OverviewLayout.WindowHit(window: window, isCloseButton: close)
                }
            }
        }
        return nil
    }

    func updatePresentation(_ layout: OverviewLayout, state: OverviewRenderState, replacing: Bool = false) {
        let time = CACurrentMediaTime()
        if !replacing, reflowTransition != nil, !isReflowing { reflowTransition = nil }
        presentationProgress = state.progress
        let motion = activeTransition.map(captureMotion)
            ?? (reflowTransition == nil ? [] : [OverviewLayerMotion(content)])
        let cameraMotion = activeTransition == nil ? [] : cameraLayers.map(OverviewCameraMotion.init)
        let visible = visibleContentRect(for: layout, state: state)
        OverviewRenderer.withoutAnimation {
            root.frame = state.bounds
            root.opacity = 1
            backdropGroup.frame = root.bounds
            desktopLayer?.opacity = Float(state.progress)
            backdrop.frame = root.bounds
            backdropGroup.backgroundColor = state.palette.style.scrim
            backdrop.backgroundColor = state.palette.backdrop
            backdropGroup.opacity = Float(state.progress)
            let share = CGFloat(state.progress)
            content.frame = root.bounds.offsetBy(
                dx: -layout.scrollOffset.x * share, dy: -layout.scrollOffset.y * share
            )
            for layer in fadingLayers { layer.opacity = Float(state.progress) }
            let camera = OverviewRenderGeometry.cameraTransform(for: layout, progress: state.progress)
            for layer in cameraLayers { layer.transform = camera }
            for control in tabControlLayers.values { control.opacity = Float(state.progress) }
            if state.progress < 1 { search.stopCaret() }
            placeTopBand(layout, style: state.palette.style)
            placeHeaders(layout, pointed: state.hoveredName)
            if state.progress != 1 { headers.zPosition = 0 }
            for section in layout.workspaceSections {
                updateWindowPresentation(
                    section,
                    anchored: section.workspaceId == layout.anchorWorkspaceId,
                    state: state,
                    visible: visible,
                    pass: (replacing, time)
                )
            }
            if let transition = activeTransition ?? reflowTransition {
                for snapshot in motion { snapshot.apply(transition, at: time, replacing: replacing) }
                for snapshot in cameraMotion { snapshot.apply(transition, at: time, replacing: replacing) }
            }
        }
    }

    func scroll(to layout: OverviewLayout, state: OverviewRenderState) -> OverviewScrollOutcome {
        guard state.progress == 1, activeTransition == nil, reflowTransition == nil else { return .refused }
        var outcome = OverviewScrollOutcome.moved
        OverviewRenderer.withoutAnimation {
            content.frame = root.bounds.offsetBy(dx: -layout.scrollOffset.x, dy: -layout.scrollOffset.y)
            placeTopBand(layout, style: state.palette.style)
            placeHeaders(layout, pointed: state.hoveredName)
            updatePlaceLabel(layout, state: state)
            let visible = visibleContentRect(for: layout, state: state)
            for section in layout.workspaceSections {
                for window in section.windows {
                    guard let layers = windowLayers[window.handle] else { continue }
                    if place(layers, of: window, in: section, frame: window.overviewFrame, visible: visible) {
                        outcome = .changedVisibleWindows
                    }
                    if window.handle == state.selectedWindowHandle || window.handle == state.hoveredWindowHandle {
                        layers.updateEmphasis(window, state: state)
                    }
                }
            }
        }
        return outcome
    }

    func updateHover(from previous: WindowHandle?, layout: OverviewLayout, state: OverviewRenderState) {
        OverviewRenderer.withoutAnimation {
            let handles: InlineArray<2, WindowHandle?> = [previous, state.hoveredWindowHandle]
            for index in handles.indices {
                guard let handle = handles[index], let window = layout.window(for: handle) else { continue }
                windowLayers[handle]?.updateEmphasis(window, state: state)
            }
            controls.update(layout, state: state, contentsScale: contentsScale)
            placeHeaders(layout, pointed: state.hoveredName)
        }
    }

    private func captureMotion(for transition: OverviewNativeTransition) -> [OverviewLayerMotion] {
        [OverviewLayerMotion(backdropGroup), OverviewLayerMotion(content)]
            + (desktopLayer.map { [OverviewLayerMotion($0)] } ?? [])
            + (fadingLayers + tabMotionLayers)
            .map { OverviewLayerMotion($0, response: transition.chromeExitResponse) }
    }

    func updatePreview(_ frame: OverviewPreviewFrame?, for handle: WindowHandle, animated: Bool = true) {
        guard let layers = windowLayers[handle] else { return }
        layers.updatePreview(frame, animated: animated && previewAnimationsEnabled && !layers.root.isHidden)
    }

    func clearPreviews() {
        search.stopCaret()
        for layers in windowLayers.values { layers.updatePreview(nil) }
    }

    func updateContentsScale(_ scale: CGFloat) {
        guard scale != contentsScale else { return }
        contentsScale = scale
        OverviewRenderer.withoutAnimation { updateScale(in: root) }
    }

    private func updateScale(in layer: CALayer) {
        layer.contentsScale = contentsScale
        for sublayer in layer.sublayers ?? [] { updateScale(in: sublayer) }
    }

    private func reconcileWindows(_ layout: OverviewLayout, state: OverviewRenderState) {
        var count = 0
        var reorder = false
        for section in layout.workspaceSections {
            for window in section.windows {
                let layers: OverviewWindowLayer
                if let existing = windowLayers[window.handle] {
                    layers = existing
                } else {
                    layers = OverviewWindowLayer()
                    windowLayers[window.handle] = layers
                    layers.updatePreview(previewForHandle?(window.handle))
                }
                layers.updateContent(window, state: state, contentsScale: contentsScale)
                if layers.orderIndex != count {
                    reorder = true
                    layers.orderIndex = count
                }
                count += 1
            }
        }
        if windowLayers.count > count {
            for handle in windowLayers.keys where layout.window(for: handle) == nil {
                guard let removed = windowLayers.removeValue(forKey: handle) else { continue }
                removed.updatePreview(nil)
                removed.root.removeFromSuperlayer()
                windowMasks.removeValue(forKey: handle)
            }
        }
        if reorder { updateCardOrder(layout, count: count) }
    }

    private func updateCardOrder(_ layout: OverviewLayout, count: Int) {
        var order: [CALayer] = []
        order.reserveCapacity(count)
        for section in layout.workspaceSections {
            for window in section.windows {
                if let card = windowLayers[window.handle] { order.append(card.root) }
            }
        }
        cards.sublayers = order
    }
}
