// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

extension OverviewLayerRenderer {
    var chromeMotionLayers: [CALayer] {
        blockLayers.values.flatMap(\.motionLayers) + newWorkspace.motionLayers + tabMotionLayers
    }

    var tabMotionLayers: [CALayer] {
        tabControlLayers.values.flatMap { [$0] + ($0.sublayers ?? []) }
    }

    var isReflowing: Bool {
        reflowTransition != nil && (
            content.animation(forKey: "overview.position") != nil
                || windowLayers.values.contains(where: \.isAnimating)
                || chromeMotionLayers.contains {
                    $0.animation(forKey: "overview.position") != nil || $0.animation(forKey: "overview.bounds") != nil
                }
        )
    }

    func cancelReflow() {
        guard reflowTransition != nil else { return }
        reflowTransition = nil
        reflowArrivals.removeAll(keepingCapacity: true)
        OverviewLayerMotion.remove(from: content)
        for layers in windowLayers.values { layers.cancelAnimation() }
        for mask in windowMasks.values { OverviewLayerMotion.remove(from: mask) }
        for layer in chromeMotionLayers { OverviewLayerMotion.remove(from: layer) }
    }

    func freezingReflow(in layout: OverviewLayout) -> OverviewLayout {
        guard isReflowing else { return layout }
        var frozen = layout
        let displayed = OverviewLayerMotion.displayedFrame(of: content)
        frozen.scrollOffset = CGPoint(x: -displayed.minX, y: -displayed.minY)
        OverviewRenderer.withoutAnimation {
            for layer in chromeMotionLayers {
                layer.frame = OverviewLayerMotion.displayedFrame(of: layer)
                OverviewLayerMotion.remove(from: layer)
            }
        }
        frozen.replaceWorkspaceSections(layout.workspaceSections.map { section in
            var section = section
            for index in section.windows.indices {
                if let layers = windowLayers[section.windows[index].handle] {
                    section.windows[index].overviewFrame = layers.displayedFrame
                }
            }
            return section
        })
        return frozen
    }

    func tabControl(at point: CGPoint, layout: OverviewLayout) -> OverviewTabControl? {
        let displayedContent = OverviewLayerMotion.displayedFrame(of: content)
        let local = CGPoint(x: point.x - displayedContent.minX, y: point.y - displayedContent.minY)
        for section in layout.workspaceSections.reversed() where section.contentFrame.contains(local) {
            for control in layout.tabControls(for: section) {
                guard let layers = windowLayers[control.handle], !layers.root.isHidden,
                      let controlLayer = tabControlLayers[control.handle] else { continue }
                let frame = OverviewLayerMotion.displayedFrame(of: controlLayer).offsetBy(
                    dx: layers.displayedFrame.minX,
                    dy: layers.displayedFrame.minY
                )
                guard frame.contains(local) else { continue }
                return OverviewTabControl(
                    handle: control.handle,
                    previousHandle: control.previousHandle,
                    nextHandle: control.nextHandle,
                    frame: frame.offsetBy(dx: displayedContent.minX, dy: displayedContent.minY),
                    positionLabel: control.positionLabel,
                    style: control.style,
                    unit: control.unit
                )
            }
        }
        return nil
    }

    func name(at contentPoint: CGPoint, layout: OverviewLayout) -> WorkspaceDescriptor.ID? {
        layout.workspaceSections.first {
            !$0.isEmpty && $0.sectionFrame.contains(contentPoint)
                && blockLayers[$0.workspaceId]?.header.frame.contains(contentPoint) == true
        }?.workspaceId
    }

    func layoutPoint(at point: CGPoint, layout: OverviewLayout) -> CGPoint {
        let displayed = OverviewLayerMotion.displayedFrame(of: content)
        return CGPoint(
            x: point.x - displayed.minX - layout.scrollOffset.x, y: point.y - displayed.minY - layout.scrollOffset.y
        )
    }

    func visibleContentRect(for layout: OverviewLayout, state: OverviewRenderState) -> CGRect {
        let visible = OverviewRenderGeometry.visibleContentRect(
            bounds: state.bounds,
            scrollOffset: layout.scrollOffset,
            progress: state.progress,
            transitioning: activeTransition != nil
        )
        guard reflowTransition != nil else { return visible }
        let displayed = OverviewLayerMotion.displayedFrame(of: content)
        return visible.union(state.bounds.offsetBy(dx: -displayed.minX, dy: -displayed.minY))
    }

    func updateWindowPresentation(
        _ section: OverviewWorkspaceSection,
        anchored: Bool,
        state: OverviewRenderState,
        visible: CGRect,
        pass: (replacing: Bool, time: CFTimeInterval)
    ) {
        for window in section.windows {
            let frame = window.interpolatedFrame(progress: state.progress)
            guard let layers = windowLayers[window.handle] else { continue }
            let transition = activeTransition ?? reflowTransition
            if reflowArrivals.contains(window.handle) {
                layers.updateGeometry(window, frame: frame, state: state, anchored: anchored)
                layers.root.opacity = 0
            }
            let covered = activeTransition != nil
                ? (window.restFrame ?? window.originalFrame).union(window.overviewFrame)
                : (reflowTransition == nil ? frame : layers.displayedFrame.union(frame))
            place(layers, of: window, in: section, frame: covered, visible: visible)
            updateMask(for: window, layers: layers, clip: section.contentFrame, frame: frame, pass: pass)
            layers.updateGeometry(
                window,
                frame: frame,
                state: state,
                transition: transition,
                replacing: pass.replacing,
                time: pass.time,
                anchored: anchored
            )
        }
    }

    @discardableResult
    func place(
        _ layers: OverviewWindowLayer, of window: OverviewWindowItem, in section: OverviewWorkspaceSection,
        frame: CGRect, visible: CGRect
    ) -> Bool {
        let isHidden = !window.isDisplayed
            || !OverviewRenderGeometry.shouldRender(frame: frame, visibleContentRect: visible)
        let block = section.contentFrame
        let left = frame.intersects(visible) ? max(block.minX, visible.minX) : block.minX
        layers.limits = left ... max(left, min(block.maxX, visible.maxX))
        guard layers.root.isHidden != isHidden else { return false }
        layers.root.isHidden = isHidden
        return true
    }

    private func updateMask(
        for window: OverviewWindowItem,
        layers: OverviewWindowLayer,
        clip: CGRect,
        frame: CGRect,
        pass: (replacing: Bool, time: CFTimeInterval)
    ) {
        guard activeTransition == nil, frame == window.overviewFrame,
              !window.isTiled, !clip.insetBy(dx: -1, dy: -1).contains(frame)
        else {
            layers.root.mask = nil
            return
        }
        let mask = windowMasks[window.handle] ?? CALayer()
        windowMasks[window.handle] = mask
        mask.backgroundColor = CGColor(gray: 1, alpha: 1)
        if layers.root.mask !== mask {
            OverviewLayerMotion.remove(from: mask)
            let displayed = layers.displayedFrame
            mask.frame = clip.offsetBy(dx: -displayed.minX, dy: -displayed.minY)
        }
        let motion = reflowTransition.map { _ in OverviewLayerMotion(mask) }
        mask.frame = clip.offsetBy(dx: -frame.minX, dy: -frame.minY)
        layers.root.mask = mask
        if let reflowTransition { motion?.apply(reflowTransition, at: pass.time, replacing: pass.replacing) }
    }
}
