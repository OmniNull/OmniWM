// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

final class TabBarTabsView: NSView {
    weak var bar: TabBarView?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draw(_: NSRect) {
        bar?.drawTabs()
    }
}

struct TabBarTitle: Hashable {
    let text: String
    let active: Bool
}

struct TabBarDrawingStyle {
    var titleFont = NSFont.systemFont(ofSize: 12)
    var activeTitleFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    var activeTitleAttributes: [NSAttributedString.Key: Any] = [:]
    var inactiveTitleAttributes: [NSAttributedString.Key: Any] = [:]
    var titleLineHeight: CGFloat = 0
    var activeFill = NSColor.clear
    var activeOutline = NSColor.clear
    var wash = NSColor.clear
    var hoverFill = NSColor.clear
    var separatorFill = NSColor.clear
    var fallbackIcon: NSImage?

    static func resolved(for appearance: NSAppearance) -> TabBarDrawingStyle {
        var style = TabBarDrawingStyle()
        appearance.performAsCurrentDrawingAppearance {
            let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            let font = style.titleFont
            let activeFont = style.activeTitleFont
            let inactiveTitle = isDark ? NSColor.secondaryLabelColor : NSColor.labelColor.withAlphaComponent(0.75)
            style.activeTitleAttributes = [
                .font: activeFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
            ]
            style.inactiveTitleAttributes = [
                .font: font, .foregroundColor: inactiveTitle, .paragraphStyle: paragraph
            ]
            style.titleLineHeight = ceil(max(
                font.ascender - font.descender,
                activeFont.ascender - activeFont.descender
            ))
            let accent = NSColor.controlAccentColor
            style.activeFill = accent.withAlphaComponent(increaseContrast ? 0.45 : 0.3)
            style.activeOutline = accent.withAlphaComponent(increaseContrast ? 0.6 : (isDark ? 0.35 : 0.5))
            style.wash = isDark ? .clear : NSColor.windowBackgroundColor.withAlphaComponent(0.6)
            style.hoverFill = NSColor.labelColor.withAlphaComponent(increaseContrast ? 0.14 : (isDark ? 0.06 : 0.08))
            style.separatorFill = isDark || increaseContrast
                ? TabRailMetrics.trackBorderColor
                : NSColor.labelColor.withAlphaComponent(0.24)
            style.fallbackIcon = NSImage(systemSymbolName: "interface.window", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.labelColor]))
        }
        return style
    }
}

extension TabBarView {
    private enum Drawing {
        static let horizontalPadding: CGFloat = 10
        static let iconSpacing: CGFloat = 6
        static let fillInset: CGFloat = 3
        static let fillCornerRadius: CGFloat = TabBarMetrics.cornerRadius - fillInset
        static let separatorInset: CGFloat = 7
        static let inactiveIconFraction: CGFloat = 0.85
    }

    func refreshAppearance() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        backgroundView.material = reduceTransparency ? .windowBackground : .hudWindow
        wantsLayer = true
        layer?.cornerRadius = TabBarMetrics.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            ? 1 : TabRailMetrics.trackBorderWidth
        backgroundView.blendingMode = reduceTransparency ? .withinWindow : .behindWindow
        backgroundView.layer?.backgroundColor = reduceTransparency
            ? NSColor.windowBackgroundColor.cgColor
            : NSColor.clear.cgColor
        drawingStyle = .resolved(for: effectiveAppearance)
        tabsView.wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tabsView.layer?.backgroundColor = drawingStyle.wash.cgColor
            layer?.borderColor = TabRailMetrics.trackBorderColor.cgColor
        }
        needsDisplay = true
        tabsView.needsDisplay = true
    }

    func displayTitle(for tab: TabRailTabInfo) -> String {
        tab.title?.nilIfEmpty
            ?? tab.appName?.nilIfEmpty
            ?? tab.token.flatMap { appInfoCache.info(for: $0.pid)?.name }
            ?? ""
    }

    func isTitleCutOff(_ tab: TabRailTabInfo, in rect: CGRect, active: Bool) -> Bool {
        guard barLayout.showsTitles else { return true }
        let contentWidth = TabBarMetrics.iconSize + Drawing.iconSpacing
            + titleWidth(displayTitle(for: tab), active: active)
        guard contentWidth <= rect.width - Drawing.horizontalPadding * 2 else { return true }
        return rect.midX - contentWidth / 2 < bounds.minX || rect.midX + contentWidth / 2 > bounds.maxX
    }

    private func titleWidth(_ title: String, active: Bool) -> CGFloat {
        let key = TabBarTitle(text: title, active: active)
        if let width = titleWidths[key] { return width }
        let font = active ? drawingStyle.activeTitleFont : drawingStyle.titleFont
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        titleWidths[key] = width
        return width
    }

    func drawTabs() {
        let activeIndex = clampedActiveVisualIndex
        let lastVisualIndex = barLayout.tabCount - 1
        let scale = max(1, window?.backingScaleFactor ?? 2)
        for (visualIndex, tab) in tabs.enumerated() {
            guard let rect = tabRect(for: visualIndex), rect.intersects(bounds) else { continue }
            let active = visualIndex == activeIndex
            let fill = rect.insetBy(dx: Drawing.fillInset, dy: Drawing.fillInset)
            if active || hoveredVisualIndex == visualIndex {
                (active ? drawingStyle.activeFill : drawingStyle.hoverFill).setFill()
                NSBezierPath(roundedRect: fill, xRadius: Drawing.fillCornerRadius, yRadius: Drawing.fillCornerRadius)
                    .fill()
            }
            if active {
                drawActiveOutline(around: fill)
            }
            if visualIndex < lastVisualIndex, !touchesHighlightedTab(visualIndex, activeIndex: activeIndex) {
                drawingStyle.separatorFill.setFill()
                CGRect(
                    x: (rect.maxX * scale).rounded() / scale - 1 / scale, y: rect.minY + Drawing.separatorInset,
                    width: 1 / scale, height: max(0, rect.height - Drawing.separatorInset * 2)
                ).fill(using: .sourceOver)
            }
            drawContent(of: tab, in: rect, active: active)
        }
    }

    private func drawActiveOutline(around fill: CGRect) {
        let lineWidth: CGFloat = 0.5
        let radius = Drawing.fillCornerRadius - lineWidth / 2
        let path = NSBezierPath(
            roundedRect: fill.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), xRadius: radius, yRadius: radius
        )
        path.lineWidth = lineWidth
        drawingStyle.activeOutline.setStroke()
        path.stroke()
    }

    private func touchesHighlightedTab(_ visualIndex: Int, activeIndex: Int) -> Bool {
        let nextIndex = visualIndex + 1
        return activeIndex == visualIndex || activeIndex == nextIndex
            || hoveredVisualIndex == visualIndex || hoveredVisualIndex == nextIndex
    }

    static func iconRect(in tabRect: CGRect, contentWidth: CGFloat, showsTitle: Bool) -> CGRect? {
        let iconSize = TabBarMetrics.iconSize
        guard tabRect.width >= iconSize else { return nil }
        let iconX = showsTitle
            ? max(tabRect.minX + Drawing.horizontalPadding, tabRect.midX - contentWidth / 2)
            : tabRect.midX - iconSize / 2
        return CGRect(x: iconX, y: tabRect.midY - iconSize / 2, width: iconSize, height: iconSize)
    }

    private static func aspectFit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(
            x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2,
            width: fitted.width, height: fitted.height
        )
    }

    private func drawContent(of tab: TabRailTabInfo, in rect: CGRect, active: Bool) {
        guard tab.token != nil else { return }
        let iconSize = TabBarMetrics.iconSize
        let title = displayTitle(for: tab)
        let showsTitle = barLayout.showsTitles && !title.isEmpty
        let available = max(0, rect.width - Drawing.horizontalPadding * 2 - iconSize - Drawing.iconSpacing)
        let titleSpan = showsTitle ? min(ceil(titleWidth(title, active: active)), available) : 0
        let contentWidth = showsTitle ? iconSize + Drawing.iconSpacing + titleSpan : iconSize
        guard let iconRect = Self.iconRect(in: rect, contentWidth: contentWidth, showsTitle: showsTitle) else { return }
        if let icon = tab.icon ?? tab.token.flatMap({ appInfoCache.info(for: $0.pid)?.icon })
            ?? drawingStyle.fallbackIcon
        {
            icon.draw(
                in: Self.aspectFit(icon.size, in: iconRect),
                from: .zero,
                operation: .sourceOver,
                fraction: active ? 1 : Drawing.inactiveIconFraction
            )
        }
        guard showsTitle else { return }
        let lineHeight = drawingStyle.titleLineHeight
        let titleRect = CGRect(
            x: iconRect.maxX + Drawing.iconSpacing, y: rect.midY - lineHeight / 2,
            width: titleSpan, height: lineHeight
        )
        (title as NSString).draw(
            in: titleRect,
            withAttributes: active ? drawingStyle.activeTitleAttributes : drawingStyle.inactiveTitleAttributes
        )
    }
}
