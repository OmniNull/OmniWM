// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class OverviewSearchLayer {
    static let placeholder = "Type to find a window"
    private static let selectionAlpha: CGFloat = 0.4

    let root = CALayer()
    let selection = CALayer()
    let text = OverviewRenderer.textLayer(size: 17, color: CGColor(gray: 1, alpha: 1))
    let status = OverviewRenderer.textLayer(size: 13, color: CGColor(gray: 1, alpha: 1), alignment: .right)
    let clear = CAShapeLayer()
    let caret = CALayer()
    private let glass = CAShapeLayer()
    private var drawn: Field?

    private struct Field: Equatable {
        let frame: CGRect
        let clearFrame: CGRect
        let metrics: OverviewMetrics
        let style: OverviewRenderStyle
        let accent: CGColor
        let contentsScale: CGFloat
        let query: String
        let hint: String
        let isMoving: Bool
        let status: String
    }

    init() {
        for layer in [glass, selection, text, caret, status, clear] { root.addSublayer(layer) }
        root.masksToBounds = true
        root.borderWidth = 1
        text.truncationMode = .start
        caret.cornerRadius = 1
        glass.fillColor = nil
        glass.lineCap = .round
        clear.lineCap = .round
    }

    func update(
        _ layout: OverviewLayout, state: OverviewRenderState, caretAnimated: Bool, contentsScale: CGFloat
    ) {
        let field = Field(
            frame: layout.searchBarFrame, clearFrame: layout.searchClearFrame, metrics: layout.metrics,
            style: state.palette.style, accent: state.palette.selectedBorder, contentsScale: contentsScale,
            query: state.moving?.query ?? state.searchQuery,
            hint: state.moving.map { "Move \($0.title) to…" } ?? Self.placeholder, isMoving: state.moving != nil,
            status: state.moving == nil ? layout.searchFeedback(query: state.searchQuery) : ""
        )
        if field != drawn {
            drawn = field
            draw(field)
        }
        let selected = !field.query.isEmpty && state.isSearchTextSelected
        selection.isHidden = !selected
        caret.isHidden = selected || text.frame.width <= 0
        blinkCaret(caretAnimated)
    }

    private func draw(_ field: Field) {
        let unit = field.metrics.unit
        let isEmpty = field.query.isEmpty
        root.frame = field.frame
        root.cornerRadius = field.frame.height / 2
        root.backgroundColor = field.style.bar
        root.borderColor = field.isMoving ? field.accent : field.style.barBorder
        root.borderWidth = field.isMoving ? 2 * unit : 1
        drawGlass(field)
        let font = NSFont.systemFont(ofSize: 17 * unit, weight: isEmpty ? .regular : .medium)
        let statusFont = NSFont.monospacedDigitSystemFont(ofSize: 13 * unit, weight: .regular)
        let clearFrame = field.clearFrame.offsetBy(dx: -field.frame.minX, dy: -field.frame.minY)
        let start = 45 * unit
        let end = max(start, isEmpty ? root.bounds.maxX - 17 * unit : clearFrame.minX)
        status.setFont(statusFont)
        status.string = field.status
        let statusWidth = min(status.naturalWidth, max(0, end - start - 40 * unit))
        status.isHidden = statusWidth == 0
        status.foregroundColor = field.style.secondaryText
        status.centerVertically(in: CGRect(x: end - statusWidth, y: 0, width: statusWidth, height: root.bounds.height))
        text.setFont(font)
        text.string = isEmpty ? field.hint : field.query
        text.truncationMode = isEmpty ? .middle : .start
        text.foregroundColor = isEmpty ? field.style.placeholderText : field.style.text
        let width = max(0, end - statusWidth - (statusWidth > 0 ? 10 * unit : 0) - start)
        text.centerVertically(in: CGRect(x: start, y: 0, width: width, height: root.bounds.height))
        for layer in [text, status] { layer.contentsScale = field.contentsScale }
        for layer in [glass, clear] { layer.contentsScale = field.contentsScale }
        let typed = isEmpty ? 0 : min(text.naturalWidth, width)
        selection.frame = CGRect(x: start, y: text.frame.minY, width: typed, height: text.frame.height)
        selection.backgroundColor = field.accent.copy(alpha: Self.selectionAlpha)
        caret.backgroundColor = field.accent.copy(alpha: 1)
        let height = 19 * unit
        caret.frame = CGRect(
            x: start + (isEmpty ? -4 * unit : typed + 2), y: root.bounds.midY - height / 2, width: 2, height: height
        )
        drawClear(field, frame: clearFrame, hidden: isEmpty || field.isMoving)
    }

    private func drawGlass(_ field: Field) {
        let unit = field.metrics.unit
        glass.frame = CGRect(x: 17 * unit, y: root.bounds.midY - 9 * unit, width: 18 * unit, height: 18 * unit)
        glass.strokeColor = field.style.secondaryText
        glass.lineWidth = 1.8 * unit
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: 1.5 * unit, y: 5 * unit, width: 11 * unit, height: 11 * unit))
        path.move(to: CGPoint(x: 11.2 * unit, y: 6.4 * unit))
        path.addLine(to: CGPoint(x: 15.6 * unit, y: 2 * unit))
        glass.path = path
    }

    private func drawClear(_ field: Field, frame: CGRect, hidden: Bool) {
        let size = 18 * field.metrics.unit
        clear.isHidden = hidden || frame.width < size
        clear.frame = CGRect(x: frame.midX - size / 2, y: frame.midY - size / 2, width: size, height: size)
        clear.cornerRadius = size / 2
        clear.backgroundColor = field.style.displayPart
        clear.strokeColor = field.style.text
        clear.lineWidth = 1.5 * field.metrics.unit
        let inset = size / 3
        let path = CGMutablePath()
        path.move(to: CGPoint(x: inset, y: inset))
        path.addLine(to: CGPoint(x: size - inset, y: size - inset))
        path.move(to: CGPoint(x: size - inset, y: inset))
        path.addLine(to: CGPoint(x: inset, y: size - inset))
        clear.path = path
    }

    func stopCaret() {
        caret.removeAnimation(forKey: "blink")
    }

    private func blinkCaret(_ animated: Bool) {
        guard !caret.isHidden, animated else {
            stopCaret()
            caret.opacity = 1
            return
        }
        guard caret.animation(forKey: "blink") == nil else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0
        animation.duration = .pi / 3
        animation.autoreverses = true
        animation.repeatForever()
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        caret.add(animation, forKey: "blink")
    }
}
