// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

extension OverviewLayerRenderer {
    func updatePlacement(_ layout: OverviewLayout, state: OverviewRenderState) {
        controls.update(layout, state: state, contentsScale: contentsScale)
        updateDropTarget(layout, state: state)
        updatePlaceLabel(layout, state: state)
    }

    func setDropTarget(_ target: OverviewDragTarget?, in layout: inout OverviewLayout, state: OverviewRenderState) {
        let workspace = layout.targetWorkspaceId
        let newWorkspace = layout.isTargetingNewWorkspace
        layout.dragTarget = target
        OverviewRenderer.withoutAnimation {
            let next = layout.targetWorkspaceId
            if workspace != next {
                if let workspace { blockLayers[workspace]?.setTarget(false, palette: state.palette) }
                if let next { blockLayers[next]?.setTarget(true, palette: state.palette) }
            }
            if newWorkspace != layout.isTargetingNewWorkspace {
                self.newWorkspace.update(layout, state: state, contentsScale: contentsScale)
            }
            updatePlacement(layout, state: state)
        }
    }

    func updateBlocks(_ layout: OverviewLayout, state: OverviewRenderState) {
        let target = layout.targetWorkspaceId
        let searching = !state.searchQuery.isEmpty && state.takenHandle == nil
        let look = OverviewBlockLayer.Look(
            style: state.palette.style, metrics: layout.metrics, contentsScale: contentsScale
        )
        for section in layout.workspaceSections {
            let block: OverviewBlockLayer
            if let existing = blockLayers[section.workspaceId] {
                block = existing
            } else {
                block = OverviewBlockLayer()
                blockLayers[section.workspaceId] = block
                blocks.addSublayer(block.root)
                headers.addSublayer(block.header)
            }
            block.update(
                section, look: look, isQuiet: searching && !section.windows.contains(where: \.matchesSearch),
                showsCount: !layout.showsEverything
            )
            block.setTarget(section.workspaceId == target, palette: state.palette)
        }
        if blockLayers.count > layout.workspaceSections.count {
            for id in blockLayers.keys where !layout.workspaceSections.contains(where: { $0.workspaceId == id }) {
                guard let removed = blockLayers.removeValue(forKey: id) else { continue }
                removed.root.removeFromSuperlayer()
                removed.header.removeFromSuperlayer()
            }
        }
        newWorkspace.update(layout, state: state, contentsScale: contentsScale)
    }

    struct TopBandAppearance: Equatable {
        let frame: CGRect
        let fade: CGFloat
        let dark: Bool
    }

    func placeTopBand(_ layout: OverviewLayout, style: OverviewRenderStyle) {
        let hidden = layout.scrollOffset.y >= 0
        if topBand.isHidden != hidden { topBand.isHidden = hidden }
        guard !hidden else { return }
        let fade = layout.metrics.padding
        let bottom = layout.areaFrame.maxY - fade
        let frame = CGRect(
            x: layout.viewportFrame.minX, y: bottom,
            width: layout.viewportFrame.width, height: layout.viewportFrame.maxY - bottom
        )
        let next = TopBandAppearance(frame: frame, fade: fade, dark: style.isDark)
        guard next != topBandAppearance else { return }
        topBandAppearance = next
        topBand.frame = frame
        topBand.colors = [style.topBand.copy(alpha: 0) ?? style.topBand, style.topBand, style.topBand]
        topBand.locations = [0, NSNumber(value: Double(fade * 2 / max(1, frame.height))), 1]
    }

    func placeHeaders(_ layout: OverviewLayout, pointed: WorkspaceDescriptor.ID?) {
        let visible = CGRect(
            origin: CGPoint(
                x: layout.areaFrame.minX + layout.scrollOffset.x, y: layout.areaFrame.minY + layout.scrollOffset.y
            ),
            size: layout.areaFrame.size
        )
        var floats = false
        for section in layout.workspaceSections {
            floats = blockLayers[section.workspaceId]?.placeHeader(
                section, visible: visible, metrics: layout.metrics, isPointed: section.workspaceId == pointed
            ) == true || floats
        }
        headers.zPosition = floats ? 1 : 0
    }

    func updateTabControls(_ layout: OverviewLayout, state: OverviewRenderState) {
        var handles: Set<WindowHandle> = []
        for section in layout.workspaceSections {
            for control in layout.tabControls(for: section) {
                guard let window = layout.window(for: control.handle),
                      let card = windowLayers[control.handle] else { continue }
                let layer = tabControlLayers[control.handle] ?? CALayer()
                layer.frame = control.frame.offsetBy(dx: -window.overviewFrame.minX, dy: -window.overviewFrame.minY)
                updateTabControlLayer(layer, control: control, style: state.palette.style)
                card.showTabControl(layer, clearsCloseButton: control.style == .segmented)
                tabControlLayers[control.handle] = layer
                handles.insert(control.handle)
            }
        }
        for handle in tabControlLayers.keys where !handles.contains(handle) {
            tabControlLayers.removeValue(forKey: handle)?.removeFromSuperlayer()
            windowLayers[handle]?.removeTabControl()
        }
    }

    private func updateTabControlLayer(
        _ layer: CALayer, control: OverviewTabControl, style: OverviewRenderStyle
    ) {
        layer.backgroundColor = style.controlBackground
        layer.cornerRadius = layer.bounds.height / 2
        if layer.sublayers == nil {
            layer.sublayers = OverviewTabControl.Segment.allCases.map { _ in
                OverviewRenderer.textLayer(size: 12, color: style.controlText, alignment: .center)
            }
        }
        for (segment, child) in zip(OverviewTabControl.Segment.allCases, layer.sublayers ?? []) {
            guard let text = child as? CATextLayer else { continue }
            text.isHidden = control.style == .pickerOnly && segment != .picker
            guard !text.isHidden else { continue }
            text.setFont(.systemFont(ofSize: 12 * control.unit, weight: .medium))
            text.foregroundColor = style.controlText
            text.centerVertically(
                in: control.frame(for: segment).offsetBy(dx: -control.frame.minX, dy: -control.frame.minY)
            )
            text.string = control.label(for: segment)
            text.opacity = control.isEnabled(segment) ? 1 : 0.35
            text.contentsScale = contentsScale
        }
    }

    func updateDropTarget(_ layout: OverviewLayout, state: OverviewRenderState) {
        guard let mark = layout.dropMark else {
            dropTarget.path = nil
            return
        }
        let unit = layout.metrics.unit
        let accent = state.palette.selectedBorder
        switch mark {
        case let .line(frame):
            dropTarget.fillColor = accent
            dropTarget.strokeColor = nil
            dropTarget.path = CGPath(
                roundedRect: frame, cornerWidth: min(frame.width, frame.height) / 2,
                cornerHeight: min(frame.width, frame.height) / 2, transform: nil
            )
        case let .area(frame):
            dropTarget.fillColor = accent.copy(alpha: 0.3)
            dropTarget.strokeColor = accent
            dropTarget.lineWidth = 3 * unit
            let area = frame.insetBy(dx: dropTarget.lineWidth / 2, dy: dropTarget.lineWidth / 2)
            let radius = min(layout.metrics.windowCornerRadius, area.width / 2, area.height / 2)
            dropTarget.path = CGPath(
                roundedRect: area, cornerWidth: max(0, radius), cornerHeight: max(0, radius), transform: nil
            )
        }
    }

    func updatePlaceLabel(_ layout: OverviewLayout, state: OverviewRenderState) {
        guard let moving = state.moving, let place = moving.place, layout.dragTarget == place.target else {
            labeledHandle = nil
            placeLabel.root.isHidden = true
            return
        }
        let metrics = layout.metrics
        if labeledHandle !== moving.handle {
            labeledHandle = moving.handle
            placeLabel.dress(
                icon: moving.appIcon, palette: state.palette, metrics: metrics, contentsScale: contentsScale
            )
        }
        let screen = layout.viewportFrame
        placeLabel.show(
            OverviewPillLayer.Content(text: place.label, detail: "Return places it"),
            widest: screen.width - metrics.edge * 2
        )
        let mark = place.frame.offsetBy(dx: -layout.scrollOffset.x, dy: -layout.scrollOffset.y)
        let size = placeLabel.root.bounds.size
        let isUpright = mark.height > size.height * 4 && mark.width < size.height
        var origin = isUpright
            ? CGPoint(x: mark.maxX + metrics.padding, y: mark.midY - size.height / 2)
            : CGPoint(x: mark.minX, y: mark.minY - size.height - metrics.padding)
        if origin.y < screen.minY + metrics.bottomEdge { origin.y = mark.maxY + metrics.padding }
        origin.x = origin.x.clamped(to: screen.minX + metrics.edge ... max(
            screen.minX + metrics.edge, screen.maxX - metrics.edge - size.width
        ))
        placeLabel.root.position = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    }

    func updateSelectionOutline(_ layout: OverviewLayout, state: OverviewRenderState) {
        guard let selection = state.selection, selection.windowHandle == nil,
              let frame = selection.frame(in: layout)
        else {
            selectionOutline.path = nil
            return
        }
        let radius = layout.metrics.blockCornerRadius
        selectionOutline.strokeColor = state.palette.selectedBorder
        selectionOutline.lineWidth = 3 * layout.metrics.unit
        selectionOutline.path = CGPath(
            roundedRect: frame, cornerWidth: min(radius, frame.width / 2),
            cornerHeight: min(radius, frame.height / 2), transform: nil
        )
    }
}

@MainActor
final class OverviewNewWorkspaceLayer {
    private struct Look: Equatable {
        let style: OverviewRenderStyle
        let accent: CGColor
        let metrics: OverviewMetrics
        let contentsScale: CGFloat
        let isTarget: Bool
    }

    let root = CALayer()
    private var look: Look?
    private var labelWidth: CGFloat = 0
    private var wrappedWidth: CGFloat = 0
    private let outline = CAShapeLayer()
    private let sign = OverviewRenderer.textLayer(size: 34, color: CGColor(gray: 1, alpha: 1), alignment: .center)
    private let label = OverviewRenderer.textLayer(size: 13, color: CGColor(gray: 1, alpha: 1), alignment: .center)

    init() {
        outline.fillColor = nil
        for layer in [outline, sign, label] { root.addSublayer(layer) }
        sign.string = "+"
        label.isWrapped = true
    }

    var motionLayers: [CALayer] {
        [root, sign, label]
    }

    func update(_ layout: OverviewLayout, state: OverviewRenderState, contentsScale: CGFloat) {
        root.isHidden = layout.newWorkspaceTarget == nil
        guard let frame = layout.newWorkspaceTarget?.frame else { return }
        let next = Look(
            style: state.palette.style, accent: state.palette.selectedBorder, metrics: layout.metrics,
            contentsScale: contentsScale, isTarget: layout.isTargetingNewWorkspace
        )
        let isNew = look != next
        if isNew { dress(next) }
        look = next
        guard isNew || root.frame.size != frame.size else {
            root.frame = frame
            return
        }
        root.frame = frame
        place(next.metrics)
    }

    private func dress(_ look: Look) {
        let unit = look.metrics.unit
        outline.strokeColor = look.isTarget ? look.accent : look.style.newWorkspaceBorder
        outline.lineWidth = (look.isTarget ? 3 : 2.3) * unit
        outline.lineDashPattern = look.isTarget ? nil : [
            NSNumber(value: Double(6 * unit)),
            NSNumber(value: Double(5 * unit))
        ]
        if self.look?.metrics != look.metrics || self.look?.contentsScale != look.contentsScale {
            sign.setFont(.systemFont(ofSize: 26 * unit, weight: .regular))
            label.setFont(.systemFont(ofSize: look.metrics.titleFontSize, weight: .semibold))
            label.string = "New workspace"
            labelWidth = label.naturalWidth
            label.string = "workspace"
            wrappedWidth = label.naturalWidth
        }
        for layer in [sign, label] {
            layer.foregroundColor = look.style.text
            layer.contentsScale = look.contentsScale
        }
    }

    private func place(_ metrics: OverviewMetrics) {
        let unit = metrics.unit
        outline.frame = root.bounds
        let inner = root.bounds.insetBy(dx: outline.lineWidth / 2, dy: outline.lineWidth / 2)
        let radius = min(metrics.blockCornerRadius, inner.width / 2, inner.height / 2)
        outline.path = CGPath(
            roundedRect: inner, cornerWidth: max(0, radius), cornerHeight: max(0, radius), transform: nil
        )
        let line = ceil(metrics.titleFontSize * 1.25)
        let isWide = root.bounds.width > 190 * unit
        let short = root.bounds.height < 32 * unit + line * 2 + metrics.spacing
        label.isHidden = root.bounds.width < wrappedWidth + 8 * unit
        sign.isHidden = short && !isWide && !label.isHidden
        if label.isHidden {
            sign.centerVertically(in: root.bounds)
            return
        }
        label.string = isWide ? "New workspace" : "New\nworkspace"
        label.alignmentMode = isWide ? .left : .center
        if isWide {
            let width = labelWidth
            let start = root.bounds.midX - (width + 26 * unit) / 2
            sign.frame = CGRect(x: start, y: root.bounds.midY - 16 * unit, width: 20 * unit, height: 32 * unit)
            label.frame = CGRect(x: start + 26 * unit, y: root.bounds.midY - line / 2, width: width, height: line)
        } else {
            let height = (short ? 0 : 32 * unit) + line * 2
            let top = root.bounds.midY + height / 2
            sign.frame = CGRect(x: 0, y: top - 32 * unit, width: root.bounds.width, height: 32 * unit)
            label.frame = CGRect(
                x: 4 * unit, y: top - height, width: root.bounds.width - 8 * unit, height: line * 2
            )
        }
    }
}
