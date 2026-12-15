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
            case .fullscreen: "arrow.up.left.and.arrow.down.right"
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
    static func image(pills: [Self], leadingImage: NSImage?, appearance: NSAppearance) -> NSImage {
        let drawings = pills.map(PillDrawing.init)
        let height = max(PillDrawing.height, leadingImage?.size.height ?? 0)
        let leadingWidth = leadingImage.map { $0.size.width + 4 } ?? 0
        let spacing: CGFloat = 3
        let width = drawings.reduce(leadingWidth) { $0 + $1.width } + CGFloat(max(0, drawings.count - 1)) * spacing
        return NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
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
            }
            return true
        }
    }
}

@MainActor
private struct PillDrawing {
    static let height: CGFloat = 19
    private static let inset: CGFloat = 6
    private static let gap: CGFloat = 4
    private static let labelFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private static let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)

    private enum Element {
        case text(String, NSFont)
        case symbol(NSImage)
        case divider

        var size: NSSize {
            switch self {
            case let .text(text, font):
                (text as NSString).size(withAttributes: [.font: font])
            case let .symbol(image):
                image.size
            case .divider:
                NSSize(width: 1, height: 11)
            }
        }

        func draw(at point: NSPoint, with color: NSColor) {
            switch self {
            case let .text(text, font):
                (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
            case .divider:
                color.withAlphaComponent(0.4).setFill()
                NSRect(x: point.x.rounded(), y: point.y, width: size.width, height: size.height).fill()
            case let .symbol(image):
                image.withSymbolConfiguration(.init(paletteColors: [color]))?.draw(in: NSRect(
                    origin: point,
                    size: image.size
                ))
            }
        }
    }

    private let isFocused: Bool
    private let groups: [[Element]]
    let width: CGFloat

    init(_ pill: StatusBarWorkspacePill) {
        isFocused = pill.isFocused
        let badges = pill.badges.compactMap { badge -> [Element]? in
            guard let image = NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(Self.symbolConfiguration) else { return nil }
            switch badge {
            case let .before(count, _): return [.symbol(image), .text("\(count)", Self.countFont)]
            case let .after(count, _): return [.text("\(count)", Self.countFont), .symbol(image)]
            default: return [.symbol(image)]
            }
        }
        let divider: [[Element]] = badges.isEmpty ? [] : [[.divider]]
        groups = [[.text(pill.label, Self.labelFont)]] + divider + badges
        width = (2 * Self.inset + groups.reduce(0) { total, group in
            total + group.reduce(0) { $0 + $1.size.width } + CGFloat(group.count - 1) * 2
        } + CGFloat(groups.count - 1) * Self.gap).rounded(.up)
    }

    func draw(x: CGFloat, y: CGFloat) {
        let rect = NSRect(x: x, y: y, width: width, height: Self.height).insetBy(dx: 0.5, dy: 0.5)
        let accent = NSColor.controlAccentColor
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        accent.withAlphaComponent(isFocused ? 1 : 0.16).setFill()
        path.fill()
        if !isFocused {
            accent.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        let foreground = isFocused ? NSColor.white : .labelColor
        var leading = x + Self.inset
        for group in groups {
            for element in group {
                let size = element.size
                element.draw(at: NSPoint(x: leading, y: y + (Self.height - size.height) / 2), with: foreground)
                leading += size.width + 2
            }
            leading += Self.gap - 2
        }
    }
}
