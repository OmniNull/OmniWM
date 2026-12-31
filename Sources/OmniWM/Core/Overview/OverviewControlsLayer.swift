// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class OverviewControlsLayer {
    let root = CALayer()
    private var drawn: (controls: OverviewControls, key: Key)?
    private var itemLayers: [CALayer] = []
    private var pointed: OverviewControl?
    private var target: OverviewControl?
    private var canMove = true
    private static let unavailableOpacity: Float = 0.4

    private struct Key: Equatable {
        let style: OverviewRenderStyle
        let metrics: OverviewMetrics
        let contentsScale: CGFloat
        let accent: CGColor
    }

    func update(_ layout: OverviewLayout, state: OverviewRenderState, contentsScale: CGFloat) {
        root.frame = layout.viewportFrame
        let key = Key(
            style: state.palette.style, metrics: layout.metrics, contentsScale: contentsScale,
            accent: state.palette.selectedBorder
        )
        let nextTarget = layout.dragTargetControl
        let nextCanMove = state.moving != nil || state.selectedWindowHandle != nil
        if drawn?.controls != layout.controls || drawn?.key != key {
            draw(layout.controls, key: key)
        } else if pointed == state.hoveredControl, target == nextTarget, canMove == nextCanMove {
            return
        }
        pointed = state.hoveredControl
        target = nextTarget
        canMove = nextCanMove
        for (item, layer) in zip(layout.controls.items, itemLayers) {
            layer.opacity = !item.isEnabled || item.control == .move && !canMove ? Self.unavailableOpacity : 1
            layer.backgroundColor = item.control == target
                ? key.accent : item.control == pointed ? key.style.displayPart : nil
        }
    }

    private func draw(_ controls: OverviewControls, key: Key) {
        drawn = (controls, key)
        root.sublayers = nil
        for frame in controls.bars {
            let bar = CALayer()
            bar.frame = frame
            bar.cornerRadius = frame.height / 2
            bar.backgroundColor = key.style.bar
            bar.borderColor = key.style.barBorder
            bar.borderWidth = 1
            root.addSublayer(bar)
        }
        itemLayers = controls.items.map { item in
            let layer = CALayer()
            layer.frame = item.frame.insetBy(dx: 3 * key.metrics.unit, dy: 4 * key.metrics.unit)
            layer.cornerRadius = layer.bounds.height / 2
            addContents(of: item, to: layer, key: key)
            root.addSublayer(layer)
            return layer
        }
    }

    private func addSymbol(_ name: String, to layer: CALayer, key: Key) {
        let sign = CALayer()
        sign.contents = OverviewSymbol.image(
            name, size: key.metrics.titleFontSize * 1.25, color: key.style.text, scale: key.contentsScale
        )
        sign.contentsGravity = .center
        sign.contentsScale = key.contentsScale
        sign.frame = layer.bounds
        layer.addSublayer(sign)
    }

    private func addBadge(_ badge: String, tint: Int?, to layer: CALayer, key: Key) -> CGFloat {
        let unit = key.metrics.unit
        let size = 24 * unit
        let width = max(size, OverviewLabelWidth.of(badge, size: key.metrics.titleFontSize) + 12 * unit)
        let plate = CALayer()
        plate.frame = CGRect(x: 2.5 * unit, y: layer.bounds.midY - size / 2, width: width, height: size)
        plate.cornerRadius = 7 * unit
        plate.backgroundColor = tint.map { key.style.block(tint: $0).badge }
        let number = OverviewRenderer.textLayer(
            size: 13, color: key.style.badgeText, alignment: .center, truncation: .none
        )
        number.setFont(.rounded(key.metrics.titleFontSize * 1.08, .heavy))
        number.string = badge
        number.contentsScale = key.contentsScale
        number.centerVertically(in: plate.bounds)
        plate.addSublayer(number)
        layer.addSublayer(plate)
        return plate.frame.maxX
    }

    private func addContents(of item: OverviewControls.Item, to layer: CALayer, key: Key) {
        if let symbol = item.control.symbolName {
            addSymbol(symbol, to: layer, key: key)
            return
        }
        let unit = key.metrics.unit
        var textStart = item.badge.map { addBadge($0, tint: item.tint, to: layer, key: key) + 7 * unit } ?? 0
        guard !item.label.isEmpty else { return }
        let isSign = item.badge == nil && item.label.count == 1
        let text = OverviewRenderer.textLayer(
            size: 13, color: key.style.text, alignment: item.badge == nil ? .center : .left
        )
        text.setFont(.systemFont(
            ofSize: key.metrics.titleFontSize * (isSign ? 1.75 : 1.12), weight: isSign ? .regular : .semibold
        ))
        text.string = item.label
        text.contentsScale = key.contentsScale
        let detail = item.detail.isEmpty ? nil : OverviewRenderer.textLayer(size: 12, color: key.style.secondaryText)
        if detail != nil {
            text.alignmentMode = .left
            textStart = 14 * unit
        }
        text.centerVertically(in: CGRect(
            x: textStart, y: 0, width: detail == nil ? layer.bounds.width - textStart : text.naturalWidth,
            height: layer.bounds.height
        ))
        layer.addSublayer(text)
        guard let detail else { return }
        detail.setFont(.systemFont(ofSize: key.metrics.titleFontSize * 0.94, weight: .medium))
        detail.string = item.detail
        detail.contentsScale = key.contentsScale
        let start = text.frame.maxX + 9 * unit
        detail.centerVertically(in: CGRect(
            x: start, y: 0, width: max(0, layer.bounds.width - start), height: layer.bounds.height
        ))
        layer.addSublayer(detail)
    }
}
