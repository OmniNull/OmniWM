// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct StatusBarWorkspacePill: Equatable {
    enum Badge: Equatable {
        case fullscreen
        case before(Int, vertical: Bool)
        case after(Int, vertical: Bool)
        case tabbed
        case dwindle
        case floating

        var symbol: String {
            switch self {
            case .fullscreen: "arrow.down.left.and.arrow.up.right"
            case let .before(_, vertical): vertical ? "chevron.up" : "chevron.left"
            case let .after(_, vertical): vertical ? "chevron.down" : "chevron.right"
            case .tabbed: "rectangle.stack"
            case .dwindle: "square.grid.2x2"
            case .floating: "square.on.square"
            }
        }

        var accessibilityText: String {
            switch self {
            case .fullscreen: "Fullscreen"
            case let .before(count, vertical):
                "\(columnCount(count)) \(vertical ? "above" : "to the left")"
            case let .after(count, vertical):
                "\(columnCount(count)) \(vertical ? "below" : "to the right")"
            case .tabbed: "Tabbed column"
            case .dwindle: "Dwindle"
            case .floating: "Floating window"
            }
        }

        private func columnCount(_ count: Int) -> String {
            count == 1 ? "1 column" : "\(count) columns"
        }
    }

    let label: String
    let isFocused: Bool
    let badges: [Badge]

    var accessibilityText: String {
        let header = isFocused ? "Focused workspace \(label)" : "Workspace \(label)"
        return ([header] + badges.map(\.accessibilityText)).joined(separator: ", ")
    }

    @MainActor
    static func image(pills: [Self], leadingImage: NSImage?, appearance: NSAppearance) -> NSImage {
        let drawings = pills.map(PillDrawing.init)
        let height = max(PillDrawing.height, leadingImage?.size.height ?? 0)
        let leadingWidth = leadingImage.map { $0.size.width + 4 } ?? 0
        let spacing: CGFloat = 4
        let gapsWidth = CGFloat(max(0, drawings.count - 1)) * spacing
        let width = drawings.reduce(leadingWidth) { $0 + $1.width } + gapsWidth
        return NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                if let leadingImage {
                    let rect = NSRect(
                        x: 0,
                        y: (height - leadingImage.size.height) / 2,
                        width: leadingImage.size.width,
                        height: leadingImage.size.height
                    )
                    leadingImage.draw(in: rect)
                    if leadingImage.isTemplate {
                        NSColor.labelColor.setFill()
                        rect.fill(using: .sourceAtop)
                    }
                }
                var x = leadingWidth
                for drawing in drawings {
                    drawing.draw(x: x, y: (height - PillDrawing.height) / 2)
                    x += drawing.width + spacing
                }
            }
            return true
        }
    }
}

@MainActor
private struct PillDrawing {
    static let height: CGFloat = 19
    private static let cornerRadius: CGFloat = 5.5
    private static let tipDepth: CGFloat = 4.5
    private static let seamWidth: CGFloat = 1.0
    private static let padX: CGFloat = 7.0
    private static let trailingChipPadX: CGFloat = 4.5
    private static let outerWingPadX: CGFloat = 2.5
    private static let innerWingPadX: CGFloat = 4.5
    private static let verticalWingPadX: CGFloat = 4.5
    private static let verticalChevronGap: CGFloat = 1.5
    private static let labelChipGap: CGFloat = 5.0
    private static let chipSize: CGFloat = 14.0
    private static let chipCornerRadius: CGFloat = 3.5
    private static let chipGap: CGFloat = 3.0

    private static let activeLabelFont = NSFont.systemFont(ofSize: 12, weight: .bold)
    private static let inactiveLabelFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
    private static let chipSymbolConfig = NSImage.SymbolConfiguration(pointSize: 8.0, weight: .bold)
    private static let verticalChevronConfig = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)

    private struct SideWing {
        let countText: String
        let textSize: NSSize
        let chevronImage: NSImage?
        let isPointed: Bool
        let width: CGFloat
    }

    private let label: String
    private let labelSize: NSSize
    private let isFocused: Bool
    private let stateIcons: [NSImage]
    private let leftWing: SideWing?
    private let rightWing: SideWing?
    private let centerWidth: CGFloat
    let width: CGFloat

    init(_ pill: StatusBarWorkspacePill) {
        label = pill.label
        isFocused = pill.isFocused
        let labelFont = pill.isFocused ? Self.activeLabelFont : Self.inactiveLabelFont
        labelSize = (pill.label as NSString).size(withAttributes: [.font: labelFont])

        var icons: [NSImage] = []
        var beforeBadge: (count: Int, vertical: Bool)?
        var afterBadge: (count: Int, vertical: Bool)?

        for badge in pill.badges {
            switch badge {
            case let .before(count, vertical):
                beforeBadge = (count, vertical)
            case let .after(count, vertical):
                afterBadge = (count, vertical)
            case .fullscreen, .tabbed, .dwindle, .floating:
                if let image = NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(Self.chipSymbolConfig)
                {
                    icons.append(image)
                }
            }
        }

        stateIcons = icons
        leftWing = beforeBadge.map { Self.makeWing(count: $0.count, vertical: $0.vertical, isBefore: true) }
        rightWing = afterBadge.map { Self.makeWing(count: $0.count, vertical: $0.vertical, isBefore: false) }

        var chipsWidth: CGFloat = 0
        if !icons.isEmpty {
            let count = CGFloat(icons.count)
            chipsWidth = Self.labelChipGap + count * Self.chipSize + max(0, count - 1) * Self.chipGap
        }
        let trailingPad = icons.isEmpty ? Self.padX : Self.trailingChipPadX
        centerWidth = ceil(Self.padX + labelSize.width + chipsWidth + trailingPad)

        var totalWidth = centerWidth
        if let leftWing { totalWidth += leftWing.width + Self.seamWidth }
        if let rightWing { totalWidth += Self.seamWidth + rightWing.width }
        width = totalWidth
    }

    private static func makeWing(count: Int, vertical: Bool, isBefore: Bool) -> SideWing {
        let text = "\(count)"
        let textSize = (text as NSString).size(withAttributes: [.font: countFont])
        if vertical {
            let symbolName = isBefore ? "chevron.up" : "chevron.down"
            let chevron = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(verticalChevronConfig)
            let chevronWidth = chevron.map { $0.size.width + verticalChevronGap } ?? 0
            let width = ceil(verticalWingPadX + chevronWidth + textSize.width + verticalWingPadX)
            return SideWing(
                countText: text,
                textSize: textSize,
                chevronImage: chevron,
                isPointed: false,
                width: width
            )
        }
        let width = ceil(tipDepth + outerWingPadX + textSize.width + innerWingPadX)
        return SideWing(
            countText: text,
            textSize: textSize,
            chevronImage: nil,
            isPointed: true,
            width: width
        )
    }

    func draw(x: CGFloat, y: CGFloat) {
        let fullRect = NSRect(x: x, y: y, width: width, height: Self.height)
        let strokeRect = fullRect.insetBy(dx: 0.5, dy: 0.5)
        let clipPath = shapedPath(
            rect: fullRect,
            leftPointed: leftWing?.isPointed == true,
            rightPointed: rightWing?.isPointed == true
        )
        let accent = NSColor.controlAccentColor

        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()

        accent.withAlphaComponent(isFocused ? 1.0 : 0.14).setFill()
        fullRect.fill()

        let wingFill = isFocused
            ? (accent.blended(withFraction: 0.22, of: .white) ?? accent)
            : accent.withAlphaComponent(0.24)
        let seamColor = isFocused
            ? NSColor.white.withAlphaComponent(0.30)
            : accent.withAlphaComponent(0.35)

        var cursorX = x
        if let leftWing {
            wingFill.setFill()
            NSRect(x: cursorX, y: y, width: leftWing.width, height: Self.height).fill()
            seamColor.setFill()
            NSRect(x: cursorX + leftWing.width, y: y, width: Self.seamWidth, height: Self.height).fill()
            cursorX += leftWing.width + Self.seamWidth
        }

        let centerStartX = cursorX
        cursorX += centerWidth

        if let rightWing {
            seamColor.setFill()
            NSRect(x: cursorX, y: y, width: Self.seamWidth, height: Self.height).fill()
            wingFill.setFill()
            NSRect(x: cursorX + Self.seamWidth, y: y, width: rightWing.width, height: Self.height).fill()
        }

        NSGraphicsContext.restoreGraphicsState()

        if !isFocused {
            let strokePath = shapedPath(
                rect: strokeRect,
                leftPointed: leftWing?.isPointed == true,
                rightPointed: rightWing?.isPointed == true
            )
            accent.withAlphaComponent(0.55).setStroke()
            strokePath.lineWidth = 1.0
            strokePath.stroke()
        }

        let sideTextColor = isFocused
            ? NSColor.white.withAlphaComponent(0.95)
            : NSColor.labelColor.withAlphaComponent(0.88)
        let sideAttrs: [NSAttributedString.Key: Any] = [
            .font: Self.countFont,
            .foregroundColor: sideTextColor
        ]

        if let leftWing {
            drawWing(leftWing, atX: x, y: y, isLeft: true, attrs: sideAttrs, color: sideTextColor)
        }

        let labelFont = isFocused ? Self.activeLabelFont : Self.inactiveLabelFont
        let labelColor = isFocused ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.88)
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: labelFont,
            .foregroundColor: labelColor
        ]
        let labelRect = NSRect(
            x: centerStartX + Self.padX,
            y: y + (Self.height - labelSize.height) / 2 - 0.5,
            width: labelSize.width,
            height: labelSize.height
        )
        (label as NSString).draw(in: labelRect, withAttributes: labelAttrs)

        if !stateIcons.isEmpty {
            let chipFill = isFocused
                ? NSColor.black.withAlphaComponent(0.16)
                : NSColor.labelColor.withAlphaComponent(0.08)
            let iconColor = isFocused
                ? NSColor.white.withAlphaComponent(0.92)
                : NSColor.labelColor.withAlphaComponent(0.78)
            var chipX = centerStartX + Self.padX + labelSize.width + Self.labelChipGap
            for icon in stateIcons {
                let chipRect = NSRect(
                    x: chipX,
                    y: y + (Self.height - Self.chipSize) / 2,
                    width: Self.chipSize,
                    height: Self.chipSize
                )
                chipFill.setFill()
                NSBezierPath(
                    roundedRect: chipRect,
                    xRadius: Self.chipCornerRadius,
                    yRadius: Self.chipCornerRadius
                ).fill()
                let iconSize = icon.size
                let iconRect = NSRect(
                    x: chipRect.minX + (Self.chipSize - iconSize.width) / 2,
                    y: chipRect.minY + (Self.chipSize - iconSize.height) / 2,
                    width: iconSize.width,
                    height: iconSize.height
                )
                icon.withSymbolConfiguration(.init(paletteColors: [iconColor]))?.draw(in: iconRect)
                chipX += Self.chipSize + Self.chipGap
            }
        }

        if let rightWing {
            let rightStartX = centerStartX + centerWidth + Self.seamWidth
            drawWing(rightWing, atX: rightStartX, y: y, isLeft: false, attrs: sideAttrs, color: sideTextColor)
        }
    }

    private func drawWing(
        _ wing: SideWing,
        atX wingX: CGFloat,
        y: CGFloat,
        isLeft: Bool,
        attrs: [NSAttributedString.Key: Any],
        color: NSColor
    ) {
        if let chevron = wing.chevronImage {
            let cSize = chevron.size
            var cx = wingX + Self.verticalWingPadX
            if isLeft {
                let cRect = NSRect(x: cx, y: y + (Self.height - cSize.height) / 2, width: cSize.width, height: cSize.height)
                chevron.withSymbolConfiguration(.init(paletteColors: [color]))?.draw(in: cRect)
                cx += cSize.width + Self.verticalChevronGap
                let tRect = NSRect(
                    x: cx,
                    y: y + (Self.height - wing.textSize.height) / 2 - 0.5,
                    width: wing.textSize.width,
                    height: wing.textSize.height
                )
                (wing.countText as NSString).draw(in: tRect, withAttributes: attrs)
            } else {
                let tRect = NSRect(
                    x: cx,
                    y: y + (Self.height - wing.textSize.height) / 2 - 0.5,
                    width: wing.textSize.width,
                    height: wing.textSize.height
                )
                (wing.countText as NSString).draw(in: tRect, withAttributes: attrs)
                cx += wing.textSize.width + Self.verticalChevronGap
                let cRect = NSRect(x: cx, y: y + (Self.height - cSize.height) / 2, width: cSize.width, height: cSize.height)
                chevron.withSymbolConfiguration(.init(paletteColors: [color]))?.draw(in: cRect)
            }
            return
        }

        let textX = isLeft
            ? wingX + Self.tipDepth + Self.outerWingPadX
            : wingX + Self.innerWingPadX
        let textRect = NSRect(
            x: textX,
            y: y + (Self.height - wing.textSize.height) / 2 - 0.5,
            width: wing.textSize.width,
            height: wing.textSize.height
        )
        (wing.countText as NSString).draw(in: textRect, withAttributes: attrs)
    }

    private func shapedPath(rect: NSRect, leftPointed: Bool, rightPointed: Bool) -> NSBezierPath {
        let path = NSBezierPath()
        let radius = Self.cornerRadius
        let tip = Self.tipDepth
        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY
        let midY = rect.midY

        path.move(to: NSPoint(x: leftPointed ? minX + tip : minX + radius, y: maxY))
        if rightPointed {
            path.line(to: NSPoint(x: maxX - tip, y: maxY))
            path.line(to: NSPoint(x: maxX, y: midY))
            path.line(to: NSPoint(x: maxX - tip, y: minY))
        } else {
            path.line(to: NSPoint(x: maxX - radius, y: maxY))
            path.appendArc(
                withCenter: NSPoint(x: maxX - radius, y: maxY - radius),
                radius: radius,
                startAngle: 90,
                endAngle: 0,
                clockwise: true
            )
            path.line(to: NSPoint(x: maxX, y: minY + radius))
            path.appendArc(
                withCenter: NSPoint(x: maxX - radius, y: minY + radius),
                radius: radius,
                startAngle: 0,
                endAngle: -90,
                clockwise: true
            )
        }

        if leftPointed {
            path.line(to: NSPoint(x: minX + tip, y: minY))
            path.line(to: NSPoint(x: minX, y: midY))
            path.close()
        } else {
            path.line(to: NSPoint(x: minX + radius, y: minY))
            path.appendArc(
                withCenter: NSPoint(x: minX + radius, y: minY + radius),
                radius: radius,
                startAngle: -90,
                endAngle: 180,
                clockwise: true
            )
            path.line(to: NSPoint(x: minX, y: maxY - radius))
            path.appendArc(
                withCenter: NSPoint(x: minX + radius, y: maxY - radius),
                radius: radius,
                startAngle: 180,
                endAngle: 90,
                clockwise: true
            )
            path.close()
        }
        return path
    }
}
