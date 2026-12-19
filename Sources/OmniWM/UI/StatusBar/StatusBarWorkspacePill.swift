// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct StatusBarWorkspacePill: Equatable {
    static let tipDepth: CGFloat = 4.5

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
        ([isFocused ? "Focused workspace \(label)" : "Workspace \(label)"] + badges.map(\.accessibilityText))
            .joined(separator: ", ")
    }

    @MainActor
    static func image(pills: [Self], leadingImage: NSImage?) -> NSImage {
        let drawings = pills.map(PillDrawing.init)
        let height = max(PillDrawing.height, leadingImage?.size.height ?? 0)
        let leadingWidth = leadingImage.map { $0.size.width + 4 } ?? 0
        let spacing: CGFloat = 4
        let width = drawings.reduce(leadingWidth) { $0 + $1.width } + CGFloat(max(0, drawings.count - 1)) * spacing
        return NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            if let leadingImage {
                let rect = NSRect(
                    x: 0, y: (height - leadingImage.size.height) / 2,
                    width: leadingImage.size.width, height: leadingImage.size.height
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
            return true
        }
    }
}

@MainActor
private struct PillDrawing {
    static let height: CGFloat = 19
    private static let cornerRadius: CGFloat = 5.5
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
    private static let fullscreen = chip(.fullscreen)
    private static let tabbed = chip(.tabbed)
    private static let dwindle = chip(.dwindle)
    private static let floating = chip(.floating)
    private static let up = chevron("chevron.up")
    private static let down = chevron("chevron.down")

    private static func chip(_ badge: StatusBarWorkspacePill.Badge) -> NSImage? {
        NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
    }

    private static func chevron(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .bold))
    }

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
    let width: CGFloat

    init(_ pill: StatusBarWorkspacePill) {
        label = pill.label
        isFocused = pill.isFocused
        let labelFont = pill.isFocused ? Self.activeLabelFont : Self.inactiveLabelFont
        labelSize = (pill.label as NSString).size(withAttributes: [.font: labelFont])

        var icons: [NSImage] = []
        var before: SideWing?
        var after: SideWing?
        for badge in pill.badges {
            let icon: NSImage?
            switch badge {
            case let .before(count, vertical):
                before = Self.makeWing(count: count, vertical: vertical, isBefore: true)
                continue
            case let .after(count, vertical):
                after = Self.makeWing(count: count, vertical: vertical, isBefore: false)
                continue
            case .fullscreen: icon = Self.fullscreen
            case .tabbed: icon = Self.tabbed
            case .dwindle: icon = Self.dwindle
            case .floating: icon = Self.floating
            }
            if let icon { icons.append(icon) }
        }
        stateIcons = icons
        leftWing = before
        rightWing = after

        var chipsWidth: CGFloat = 0
        if !icons.isEmpty {
            let count = CGFloat(icons.count)
            chipsWidth = Self.labelChipGap + count * Self.chipSize + max(0, count - 1) * Self.chipGap
        }
        let trailingPad = icons.isEmpty ? Self.padX : Self.trailingChipPadX
        let centerWidth = ceil(Self.padX + labelSize.width + chipsWidth + trailingPad)

        var totalWidth = centerWidth
        if let leftWing { totalWidth += leftWing.width + Self.seamWidth }
        if let rightWing { totalWidth += Self.seamWidth + rightWing.width }
        width = totalWidth
    }

    private static func makeWing(count: Int, vertical: Bool, isBefore: Bool) -> SideWing {
        let text = "\(count)"
        let textSize = (text as NSString).size(withAttributes: [.font: countFont])
        if vertical {
            let chevron = isBefore ? up : down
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
        let width = ceil(StatusBarWorkspacePill.tipDepth + outerWingPadX + textSize.width + innerWingPadX)
        return SideWing(
            countText: text,
            textSize: textSize,
            chevronImage: nil,
            isPointed: true,
            width: width
        )
    }

    func draw(x: CGFloat, y: CGFloat) {
        let rect = NSRect(x: x, y: y, width: width, height: Self.height)
        let centerX = x + (leftWing.map { $0.width + Self.seamWidth } ?? 0)
        drawBackground(rect)
        if leftWing != nil || rightWing != nil {
            let color = isFocused ? NSColor.white.withAlphaComponent(0.95) : NSColor.labelColor.withAlphaComponent(0.88)
            let attributes: [NSAttributedString.Key: Any] = [.font: Self.countFont, .foregroundColor: color]
            if let leftWing {
                drawWing(leftWing, at: rect.origin, isLeft: true, attributes: attributes, color: color)
            }
            if let rightWing {
                let origin = NSPoint(x: rect.maxX - rightWing.width, y: y)
                drawWing(rightWing, at: origin, isLeft: false, attributes: attributes, color: color)
            }
        }
        let labelFont = isFocused ? Self.activeLabelFont : Self.inactiveLabelFont
        let labelColor = isFocused ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.88)
        let labelRect = NSRect(
            x: centerX + Self.padX, y: rect.midY - labelSize.height / 2 - 0.5,
            width: labelSize.width, height: labelSize.height
        )
        (label as NSString).draw(in: labelRect, withAttributes: [.font: labelFont, .foregroundColor: labelColor])
        if !stateIcons.isEmpty { drawChips(x: labelRect.maxX + Self.labelChipGap, midY: rect.midY) }
    }

    private func drawBackground(_ rect: NSRect) {
        let accent = NSColor.controlAccentColor
        NSGraphicsContext.saveGraphicsState()
        shapedPath(rect).addClip()
        accent.withAlphaComponent(isFocused ? 1 : 0.14).setFill()
        rect.fill()
        if leftWing != nil || rightWing != nil {
            let fill = isFocused
                ? (accent.blended(withFraction: 0.22, of: .white) ?? accent)
                : accent.withAlphaComponent(0.24)
            let seam = isFocused ? NSColor.white.withAlphaComponent(0.30) : accent.withAlphaComponent(0.35)
            if let leftWing {
                fill.setFill()
                NSRect(x: rect.minX, y: rect.minY, width: leftWing.width, height: rect.height).fill()
                seam.setFill()
                NSRect(x: rect.minX + leftWing.width, y: rect.minY, width: Self.seamWidth, height: rect.height).fill()
            }
            if let rightWing {
                let start = rect.maxX - rightWing.width
                seam.setFill()
                NSRect(x: start - Self.seamWidth, y: rect.minY, width: Self.seamWidth, height: rect.height).fill()
                fill.setFill()
                NSRect(x: start, y: rect.minY, width: rightWing.width, height: rect.height).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        if !isFocused {
            accent.withAlphaComponent(0.55).setStroke()
            let stroke = shapedPath(rect.insetBy(dx: 0.5, dy: 0.5))
            stroke.lineWidth = 1
            stroke.stroke()
        }
    }

    private func drawChips(x: CGFloat, midY: CGFloat) {
        let fill = isFocused ? NSColor.black.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(0.08)
        let color = isFocused ? NSColor.white.withAlphaComponent(0.92) : NSColor.labelColor.withAlphaComponent(0.78)
        let palette = NSImage.SymbolConfiguration(paletteColors: [color])
        var chip = NSRect(x: x, y: midY - Self.chipSize / 2, width: Self.chipSize, height: Self.chipSize)
        for icon in stateIcons {
            fill.setFill()
            NSBezierPath(roundedRect: chip, xRadius: Self.chipCornerRadius, yRadius: Self.chipCornerRadius).fill()
            let size = icon.size
            let origin = NSPoint(x: chip.midX - size.width / 2, y: midY - size.height / 2)
            icon.withSymbolConfiguration(palette)?.draw(in: NSRect(origin: origin, size: size))
            chip.origin.x += Self.chipSize + Self.chipGap
        }
    }

    private func drawWing(
        _ wing: SideWing, at origin: NSPoint, isLeft: Bool,
        attributes: [NSAttributedString.Key: Any], color: NSColor
    ) {
        var textX = origin.x
        if wing.isPointed {
            textX += isLeft ? StatusBarWorkspacePill.tipDepth + Self.outerWingPadX : Self.innerWingPadX
        } else {
            textX += Self.verticalWingPadX
            if let chevron = wing.chevronImage {
                let size = chevron.size
                let x = isLeft ? textX : textX + wing.textSize.width + Self.verticalChevronGap
                let point = NSPoint(x: x, y: origin.y + (Self.height - size.height) / 2)
                chevron.withSymbolConfiguration(.init(paletteColors: [color]))?.draw(in: NSRect(
                    origin: point,
                    size: size
                ))
                if isLeft { textX += size.width + Self.verticalChevronGap }
            }
        }
        let textOrigin = NSPoint(x: textX, y: origin.y + (Self.height - wing.textSize.height) / 2 - 0.5)
        (wing.countText as NSString).draw(
            in: NSRect(origin: textOrigin, size: wing.textSize),
            withAttributes: attributes
        )
    }

    private func shapedPath(_ rect: NSRect) -> NSBezierPath {
        let leftPointed = leftWing?.isPointed == true
        let rightPointed = rightWing?.isPointed == true
        let path = NSBezierPath()
        let radius = Self.cornerRadius
        let tip = StatusBarWorkspacePill.tipDepth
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
                withCenter: NSPoint(x: maxX - radius, y: maxY - radius), radius: radius,
                startAngle: 90, endAngle: 0, clockwise: true
            )
            path.line(to: NSPoint(x: maxX, y: minY + radius))
            path.appendArc(
                withCenter: NSPoint(x: maxX - radius, y: minY + radius), radius: radius,
                startAngle: 0, endAngle: -90, clockwise: true
            )
        }

        if leftPointed {
            path.line(to: NSPoint(x: minX + tip, y: minY))
            path.line(to: NSPoint(x: minX, y: midY))
        } else {
            path.line(to: NSPoint(x: minX + radius, y: minY))
            path.appendArc(
                withCenter: NSPoint(x: minX + radius, y: minY + radius), radius: radius,
                startAngle: -90, endAngle: 180, clockwise: true
            )
            path.line(to: NSPoint(x: minX, y: maxY - radius))
            path.appendArc(
                withCenter: NSPoint(x: minX + radius, y: maxY - radius), radius: radius,
                startAngle: 180, endAngle: 90, clockwise: true
            )
        }
        path.close()
        return path
    }
}
