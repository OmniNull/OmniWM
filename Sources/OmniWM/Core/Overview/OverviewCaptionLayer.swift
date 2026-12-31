// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class OverviewCaptionLayer {
    let root = CALayer()
    private let icon = CALayer()
    private let title = OverviewRenderer.textLayer(size: 13, color: CGColor(gray: 1, alpha: 1))
    private let match = CALayer()
    private var metrics = OverviewMetrics()
    private var style = OverviewRenderStyle.dark
    private struct Label {
        let text: String
        let width: CGFloat
        var range: ClosedRange<CGFloat>?
        var marked: NSAttributedString?
    }

    private var full = Label(text: "", width: 0)
    private var query = ""
    private var accent: CGColor?
    private var ink: CGColor?
    private var short: Label?
    private var isShortened = false
    private var mayBeCut = true
    private var dressed: Emphasis?
    private var matchedRange: ClosedRange<CGFloat>?
    private static let fullScreenLabel = "Full Screen"
    private static let stackedFontShare: CGFloat = 0.88

    init() {
        root.addSublayer(icon)
        root.addSublayer(match)
        root.addSublayer(title)
        icon.contentsGravity = .resizeAspect
    }

    var motionLayers: [CALayer] {
        [root, icon, title, match]
    }

    var string: String {
        full.text
    }

    func updateContent(_ window: OverviewWindowItem, state: OverviewRenderState, contentsScale: CGFloat) {
        if (icon.contents as AnyObject?) !== window.appIcon { icon.contents = window.appIcon }
        let next = window.isNativeFullscreen ? "\(window.title) · \(Self.fullScreenLabel)" : window.title
        let nextQuery = window.matchesSearch ? state.searchQuery : ""
        guard full.text != next || query != nextQuery || metrics != state.metrics || style != state.palette.style
            || accent != state.palette.selectedLabel || title.contentsScale != contentsScale
        else { return }
        isShortened = false
        dressed = nil
        query = nextQuery
        metrics = state.metrics
        style = state.palette.style
        accent = state.palette.selectedLabel
        ink = state.palette.selectedInk
        title.contentsScale = contentsScale
        let font = NSFont.systemFont(ofSize: metrics.titleFontSize, weight: .semibold)
        title.setFont(font)
        title.foregroundColor = style.text
        full = label(next, font: font)
        short = Self.shortPath(next).map { label($0, font: font) }
        if full.range != nil && short?.range == nil { short = nil }
        show(full)
        match.backgroundColor = accent
        match.cornerRadius = 3 * metrics.unit
    }

    private func show(_ label: borrowing Label) {
        if let marked = label.marked { title.string = marked } else { title.string = label.text }
        matchedRange = label.range
    }

    private func label(_ text: String, font: NSFont) -> Label {
        let whole = text as NSString
        var result = Label(text: text, width: ceil(whole.size(withAttributes: [.font: font]).width))
        let range = query.isEmpty ? NSRange(location: NSNotFound, length: 0)
            : whole.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
        guard range.location != NSNotFound, let ink else { return result }
        let start = whole.substring(to: range.location).size(withAttributes: [.font: font]).width
        let end = whole.substring(to: NSMaxRange(range)).size(withAttributes: [.font: font]).width
        result.range = start ... max(start, end)
        let marked = NSMutableAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(cgColor: style.text) ?? .labelColor
        ])
        marked.addAttribute(
            .foregroundColor, value: NSColor(cgColor: ink) ?? .black, range: range
        )
        result.marked = marked
        return result
    }

    enum Emphasis {
        case none, pointed, chosen
    }

    func updateGeometry(in bounds: CGRect, compact: Bool, emphasis: Emphasis, limits: ClosedRange<CGFloat>) {
        let needed = textStart(compact) + full.width + 10 * metrics.unit
        let spills = emphasis != .none && textStart(compact) + full.width + 4 * metrics.unit > bounds.width
        dress(spills ? emphasis : .none)
        let stacked = compact && !spills && full.range == nil
            && bounds.width < 115 * metrics.unit && bounds.height > 60 * metrics.unit
        title.isWrapped = stacked
        title.alignmentMode = stacked ? .center : .left
        title.fontSize = metrics.titleFontSize * (stacked ? Self.stackedFontShare : 1)
        if stacked {
            placeStacked(in: bounds)
        } else if spills {
            let width = min(needed, limits.upperBound - limits.lowerBound)
            let height = min(bounds.height, metrics.caption)
            placeInLine(compact: compact, in: CGRect(
                x: max(limits.lowerBound, min(bounds.minX, limits.upperBound - width)),
                y: compact ? bounds.midY - height / 2 : bounds.minY, width: width, height: height
            ))
        } else {
            placeInLine(compact: compact, in: CGRect(
                x: bounds.minX, y: bounds.minY, width: bounds.width,
                height: compact ? bounds.height : metrics.caption
            ))
        }
        placeMatch(hidden: stacked)
    }

    private func dress(_ emphasis: Emphasis) {
        guard emphasis != dressed else { return }
        dressed = emphasis
        root.cornerRadius = emphasis == .none ? 0 : metrics.windowCornerRadius
        let tag = emphasis == .chosen && query.isEmpty ? accent : nil
        root.backgroundColor = emphasis == .none ? nil : tag ?? style.plate
        title.foregroundColor = tag == nil ? style.text : ink
    }

    static func shortPath(_ text: String) -> String? {
        let folders = text.split(separator: "/", omittingEmptySubsequences: false)
        guard folders.count > 3, let first = folders.first, let last = folders.last(where: { !$0.isEmpty }) else {
            return nil
        }
        return "\(first)/…/\(last)"
    }

    private func fit(_ width: CGFloat, wraps: Bool = false) -> CGFloat {
        let shortWidth = short?.width ?? full.width
        let shortens = full.width > width && shortWidth < full.width
        if shortens != isShortened {
            isShortened = shortens
            if shortens, let short { show(short) } else { show(full) }
        }
        let shown = shortens ? shortWidth : full.width
        if mayBeCut != (wraps || shown > width) {
            mayBeCut.toggle()
            title.truncationMode = mayBeCut ? .end : .none
        }
        return min(shown, width)
    }

    private func textStart(_ compact: Bool) -> CGFloat {
        (compact ? 8 : 4) * metrics.unit + metrics.iconSize + 6 * metrics.unit
    }

    private func placeInLine(compact: Bool, in frame: CGRect) {
        let unit = metrics.unit
        let iconSize = min(metrics.iconSize, frame.height, frame.width)
        let start = textStart(compact)
        root.frame = frame
        icon.frame = CGRect(
            x: min((compact ? 8 : 4) * unit, (frame.width - iconSize) / 2), y: (frame.height - iconSize) / 2,
            width: iconSize, height: iconSize
        )
        title.centerVertically(in: CGRect(
            x: start, y: 0, width: fit(max(0, frame.width - start - 4 * unit)), height: frame.height
        ))
    }

    private func placeStacked(in bounds: CGRect) {
        let unit = metrics.unit
        root.frame = bounds
        let lineHeight = ceil(title.fontSize * 1.22)
        let width = max(0, bounds.width - 10 * unit)
        let lines: CGFloat = full.width * Self.stackedFontShare > width ? 2 : 1
        _ = fit(width * lines / Self.stackedFontShare, wraps: lines > 1)
        let iconSize = min(bounds.width, metrics.iconSize)
        let height = iconSize + 5 * unit + lineHeight * lines
        let top = bounds.midY + height / 2
        icon.frame = CGRect(x: bounds.midX - iconSize / 2, y: top - iconSize, width: iconSize, height: iconSize)
        title.frame = CGRect(
            x: 5 * unit, y: top - height, width: width, height: lineHeight * lines
        )
    }

    private func placeMatch(hidden: Bool) {
        guard let matchedRange, !hidden, matchedRange.lowerBound < title.bounds.width else {
            match.isHidden = true
            return
        }
        match.isHidden = false
        match.frame = CGRect(
            x: title.frame.minX + matchedRange.lowerBound - 1, y: title.frame.minY,
            width: min(matchedRange.upperBound, title.bounds.width) - matchedRange.lowerBound + 2,
            height: title.frame.height
        )
    }
}

extension String {
    fileprivate func size(withAttributes attributes: [NSAttributedString.Key: Any]) -> CGSize {
        (self as NSString).size(withAttributes: attributes)
    }
}
