// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class OverviewBlockLayer {
    struct Look: Equatable {
        let style: OverviewRenderStyle
        let metrics: OverviewMetrics
        let contentsScale: CGFloat
    }

    let root = CALayer()
    let header = CALayer()
    private let fill = CAGradientLayer()
    private let bracket = CAShapeLayer()
    private let badge = CALayer()
    private let number = OverviewRenderer.textLayer(
        size: 15, color: CGColor(gray: 0, alpha: 1), alignment: .center, truncation: .none
    )
    private let name = OverviewRenderer.textLayer(size: 17, color: CGColor(gray: 1, alpha: 1))
    private let detail = OverviewRenderer.textLayer(size: 13, color: CGColor(gray: 1, alpha: 1))
    private let here = CALayer()
    private let hereSign = CALayer()
    private let hereText = OverviewRenderer.textLayer(
        size: 13, color: CGColor(gray: 1, alpha: 1), truncation: .none
    )
    private var numberText = ""
    private var nameText = ""
    private var detailCount: Int?
    private var nameWidth: CGFloat = 0
    private var detailWidth: CGFloat = 0
    private var look: Look?
    private var tint: Int?
    private var isActive = false
    private var headerWidth: CGFloat = 0
    private var clipped = false

    private static let hereLabel = "You’re here"
    private static let emptyLabel = "Empty"
    private static let quietOpacity: Float = 0.5

    init() {
        fill.startPoint = CGPoint(x: 0, y: 1)
        fill.endPoint = CGPoint(x: 1, y: 0)
        fill.locations = OverviewRenderStyle.fillStops
        fill.masksToBounds = true
        for layer in [fill, bracket, here] { root.addSublayer(layer) }
        for layer in [badge, name, detail] { header.addSublayer(layer) }
        badge.addSublayer(number)
        for layer in [hereSign, hereText] { here.addSublayer(layer) }
        hereSign.contentsGravity = .center
        hereText.string = Self.hereLabel
        bracket.fillColor = nil
        bracket.lineCap = .round
        bracket.lineJoin = .round
    }

    var motionLayers: [CALayer] {
        [root, fill, bracket, here, header]
    }

    func update(_ section: OverviewWorkspaceSection, look: Look, isQuiet: Bool, showsCount: Bool) {
        let isNew = self.look != look || tint != section.tint
        if isNew { dress(look, tint: section.tint) }
        self.look = look
        tint = section.tint
        isActive = section.isActive
        let isResized = root.bounds.width != section.sectionFrame.width
        root.frame = section.sectionFrame
        if relabel(section, metrics: look.metrics, showsCount: showsCount, force: isNew)
            || isResized && (clipped || headerWidth > root.bounds.width)
        {
            placeLabels(look.metrics)
        }
        root.backgroundColor = section.isEmpty ? look.style.emptyFill : nil
        root.opacity = isQuiet ? Self.quietOpacity : 1
        header.opacity = root.opacity
        fill.isHidden = section.isEmpty
        fill.frame = root.bounds
        placeHere(section, look: look)
    }

    func setTarget(_ isTarget: Bool, palette: borrowing OverviewRenderPalette) {
        root.borderWidth = (isTarget ? 3 : isActive ? 1.5 : 1) * (look?.metrics.unit ?? 1)
        root.borderColor = isTarget ? palette.selectedBorder
            : isActive ? palette.style.activeBlockBorder : palette.style.blockBorder
    }

    private func dress(_ look: Look, tint: Int) {
        let metrics = look.metrics, style = look.style
        let colors = style.block(tint: tint)
        root.cornerRadius = metrics.blockCornerRadius
        fill.cornerRadius = metrics.blockCornerRadius
        fill.colors = colors.fill
        badge.cornerRadius = 7 * metrics.unit
        badge.backgroundColor = colors.badge
        number.foregroundColor = style.badgeText
        name.foregroundColor = style.text
        detail.foregroundColor = style.secondaryText
        hereText.foregroundColor = style.text
        number.setFont(.rounded(metrics.numberFontSize, .bold))
        name.setFont(.rounded(metrics.nameFontSize, .semibold))
        detail.setFont(.systemFont(ofSize: metrics.titleFontSize))
        hereText.setFont(.systemFont(ofSize: metrics.titleFontSize, weight: .semibold))
        for layer in [number, name, detail, hereText, hereSign] { layer.contentsScale = look.contentsScale }
        hereSign.contents = OverviewSymbol.image(
            "display", size: metrics.titleFontSize, color: style.text, scale: look.contentsScale
        )
        bracket.strokeColor = style.bracket
        bracket.lineWidth = 1.5 * metrics.unit
    }

    private func relabel(
        _ section: OverviewWorkspaceSection, metrics: OverviewMetrics, showsCount: Bool, force: Bool
    ) -> Bool {
        let count: Int? = section.isEmpty ? (section.isActive ? nil : 0) : (showsCount ? section.windows.count : nil)
        guard force || numberText != section.number || nameText != section.name || count != detailCount
        else { return false }
        numberText = section.number
        nameText = section.name
        detailCount = count
        number.string = numberText
        name.string = nameText
        detail.string = switch count {
        case nil: ""
        case 0: Self.emptyLabel
        case 1: "1 window"
        case let count?: "\(count) windows"
        }
        nameWidth = name.naturalWidth
        detailWidth = detail.naturalWidth
        let unit = metrics.unit
        let height = metrics.header
        let badgeWidth = max(metrics.badgeSize, number.naturalWidth + 12 * unit)
        badge.frame = CGRect(
            x: 12 * unit, y: (height - metrics.badgeSize) / 2, width: badgeWidth, height: metrics.badgeSize
        )
        number.centerVertically(in: badge.bounds)
        let sign = 20 * unit
        here.bounds.size = CGSize(width: sign + 6 * unit + hereText.naturalWidth, height: height)
        hereSign.frame = CGRect(x: 0, y: (height - sign) / 2, width: sign, height: sign)
        hereText.centerVertically(in: CGRect(
            x: sign + 6 * unit, y: 0, width: hereText.naturalWidth, height: height
        ))
        return true
    }

    private func placeLabels(_ metrics: OverviewMetrics) {
        let padding = 12 * metrics.unit
        let gap = 9 * metrics.unit
        let end = root.bounds.maxX - padding
        var x = badge.frame.maxX
        let width = min(nameWidth, max(0, end - x - gap))
        name.isHidden = width == 0
        if width > 0 {
            name.centerVertically(in: CGRect(x: x + gap, y: 0, width: width, height: metrics.header))
            x = name.frame.maxX
        }
        detail.isHidden = detailWidth == 0 || x + gap + detailWidth > end
        if !detail.isHidden {
            detail.centerVertically(in: CGRect(x: x + gap, y: 0, width: detailWidth, height: metrics.header))
            x = detail.frame.maxX
        }
        clipped = width < nameWidth || detailWidth > 0 && detail.isHidden
        headerWidth = x + padding
    }

    func placeHeader(
        _ section: OverviewWorkspaceSection, visible: CGRect, metrics: OverviewMetrics, isPointed: Bool
    ) -> Bool {
        let frame = section.sectionFrame
        let width = min(headerWidth, frame.width)
        let x = max(frame.minX, min(frame.maxX - width, visible.minX))
        let top = min(frame.maxY, max(frame.minY + metrics.header, visible.maxY))
        header.frame = CGRect(x: x, y: top - metrics.header, width: width, height: metrics.header)
        let floats = top < frame.maxY - 1
        let isMoved = floats || x > frame.minX + 1
        header.backgroundColor = isMoved
            ? look?.style.plate : isPointed ? look?.style.pointedFill : nil
        header.cornerRadius = isMoved || isPointed ? metrics.blockCornerRadius * 0.7 : 0
        guard isActive else { return floats }
        let passes = isMoved && here.frame.offsetBy(dx: frame.minX, dy: frame.minY)
            .intersects(header.frame.insetBy(dx: -metrics.padding, dy: 0))
        here.opacity = passes ? 0 : 1
        return floats
    }

    private func placeHere(_ section: OverviewWorkspaceSection, look: Look) {
        let metrics = look.metrics
        let size = here.bounds.size
        let line = root.bounds.maxY - metrics.header / 2
        let beside = headerWidth
        here.isHidden = !section.isActive || root.bounds.maxX < beside + size.width + metrics.padding
        here.position = CGPoint(x: beside + size.width / 2, y: line)
        bracket.isHidden = !section.isActive || !section.extendsBeyondDisplay
        guard !bracket.isHidden else { return }
        let edge = (bracket.lineWidth + metrics.spacing) / 2
        let part = section.visibleFrame.offsetBy(dx: -section.sectionFrame.minX, dy: -section.sectionFrame.minY)
            .insetBy(dx: edge, dy: edge)
        guard section.orientation == .horizontal else {
            bracket.path = Self.sideBracket(from: part.minY, to: part.maxY, at: metrics.padding / 2, hook: edge)
            return
        }
        let hooksBack = part.minX > beside
        let start = max(beside, part.minX)
        guard start < part.maxX else {
            bracket.isHidden = true
            return
        }
        let room = size.width + 60 * metrics.unit
        let gap = part.maxX - start > room ? size.width + 18 * metrics.unit : 0
        if gap > 0 {
            here.position.x = (start + part.maxX) / 2
            here.isHidden = false
        } else if part.minX < beside + size.width + metrics.padding {
            let after = part.maxX + metrics.padding
            here.isHidden = after + size.width + metrics.padding > root.bounds.maxX
            here.position.x = after + size.width / 2
        }
        bracket.path = Self.topBracket(
            over: start ... part.maxX, at: line, hook: 6 * metrics.unit, hooksBack: hooksBack, gap: gap
        )
    }

    private static func topBracket(
        over span: ClosedRange<CGFloat>, at line: CGFloat, hook: CGFloat, hooksBack: Bool, gap: CGFloat
    ) -> CGPath {
        let path = CGMutablePath()
        let start = span.lowerBound, end = span.upperBound
        path.move(to: CGPoint(x: start, y: hooksBack ? line - hook : line))
        path.addLine(to: CGPoint(x: start, y: line))
        if gap > 0 {
            path.addLine(to: CGPoint(x: (start + end - gap) / 2, y: line))
            path.move(to: CGPoint(x: (start + end + gap) / 2, y: line))
        }
        path.addLine(to: CGPoint(x: end, y: line))
        path.addLine(to: CGPoint(x: end, y: line - hook))
        return path
    }

    private static func sideBracket(
        from start: CGFloat, to end: CGFloat, at line: CGFloat, hook: CGFloat
    ) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: line + hook, y: start))
        path.addLine(to: CGPoint(x: line, y: start))
        path.addLine(to: CGPoint(x: line, y: end))
        path.addLine(to: CGPoint(x: line + hook, y: end))
        return path
    }
}

extension NSFont {
    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }
}

extension CATextLayer {
    func setFont(_ font: NSFont) {
        self.font = font
        fontSize = font.pointSize
    }

    private var drawnFont: NSFont {
        (font as? NSFont) ?? NSFont.systemFont(ofSize: fontSize)
    }

    var naturalWidth: CGFloat {
        if let text = string as? NSAttributedString { return ceil(text.size().width) }
        guard let text = string as? String, !text.isEmpty else { return 0 }
        return ceil((text as NSString).size(withAttributes: [.font: drawnFont]).width)
    }

    func centerVertically(in bounds: CGRect) {
        let font = drawnFont
        let height = ceil(font.ascender - font.descender + font.leading)
        frame = CGRect(x: bounds.minX, y: bounds.midY - height / 2, width: bounds.width, height: height)
    }
}
