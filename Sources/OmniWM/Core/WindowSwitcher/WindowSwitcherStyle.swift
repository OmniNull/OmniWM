// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
struct WindowSwitcherStyle {
    private static let workspaceColors = [
        NSColor(srgbRed: 0.46, green: 0.91, blue: 0.82, alpha: 1), NSColor(
            srgbRed: 1,
            green: 0.76,
            blue: 0.44,
            alpha: 1
        ),
        NSColor(srgbRed: 0.91, green: 0.64, blue: 1, alpha: 1), NSColor(srgbRed: 0.55, green: 0.78, blue: 1, alpha: 1),
        NSColor(srgbRed: 1, green: 0.62, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.72, green: 0.89, blue: 0.5, alpha: 1)
    ]

    let scale: CGFloat
    let text: NSColor
    let difference: NSColor
    let secondary: NSColor
    let well: CGColor
    let edge: CGColor
    let solid: CGColor
    let darkness = CGColor(gray: 0, alpha: 0.56)
    let selection: CGColor
    let accent: CGColor

    init(appearance: NSAppearance, scale: CGFloat) {
        self.scale = scale
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        var system: [NSColor] = []
        appearance.performAsCurrentDrawingAppearance {
            system = [.labelColor, .secondaryLabelColor, .controlAccentColor].map { NSColor(cgColor: $0.cgColor) ?? $0 }
        }
        text = system[0]
        secondary = system[1]
        let accent = system[2]
        self.accent = accent.cgColor
        difference = accent.blended(withFraction: isDark ? 0.45 : 0.15, of: isDark ? .white : .black) ?? accent
        selection = accent.withAlphaComponent(isDark ? 0.32 : 0.18).cgColor
        well = NSColor(white: isDark ? 1 : 0, alpha: 0.08).cgColor
        solid = NSColor(white: isDark ? 0.13 : 0.97, alpha: 1).cgColor
        edge = NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.16 : 0.12).cgColor
    }

    func attributed(
        _ name: WindowSwitcherName, size: CGFloat, weight: NSFont.Weight, isOnAccent: Bool = false
    ) -> NSAttributedString {
        let result = NSMutableAttributedString(string: name.text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: isOnAccent ? .white : text
        ])
        if let range = name.difference {
            result.addAttributes(
                [
                    .font: NSFont.systemFont(ofSize: size, weight: .bold),
                    .foregroundColor: isOnAccent ? .white : difference
                ],
                range: NSRange(range, in: name.text)
            )
        }
        return result
    }

    func label(
        _ text: String, size: CGFloat, weight: NSFont.Weight = .medium, isOnAccent: Bool = false
    ) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: isOnAccent ? NSColor.white.withAlphaComponent(0.85) : secondary
        ])
    }

    func textLayer(lines: Int = 1) -> CATextLayer {
        let layer = CATextLayer()
        layer.contentsScale = scale
        layer.isWrapped = lines > 1
        layer.truncationMode = lines > 1 ? .end : .middle
        layer.actions = Self.still
        return layer
    }

    static let still: [String: any CAAction] = Dictionary(
        uniqueKeysWithValues: [
            "contents",
            "bounds",
            "position",
            "hidden",
            "string",
            "opacity",
            "backgroundColor",
            "borderColor",
            "borderWidth",
            "sublayers"
        ].map { ($0, NSNull()) }
    )

    static func layer(cornerRadius: CGFloat = 0) -> CALayer {
        let layer = CALayer()
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.actions = still
        return layer
    }

    func keyCap(_ key: String) -> NSImage {
        let text = label(key, size: 12, weight: .semibold)
        let textSize = text.size(), edge = edge, well = well, scale = scale
        let size = NSSize(width: 26, height: 21)
        return NSImage(size: size, flipped: false) { bounds in
            let cap = NSRect(x: 0, y: 0, width: 21, height: 21).insetBy(dx: 0.5 / scale, dy: 0.5 / scale)
            let path = NSBezierPath(roundedRect: cap, xRadius: 6, yRadius: 6)
            NSColor(cgColor: well)?.setFill()
            path.fill()
            NSColor(cgColor: edge)?.setStroke()
            path.lineWidth = 1 / scale
            path.stroke()
            text.draw(at: NSPoint(x: cap.midX - textSize.width / 2, y: bounds.midY - textSize.height / 2))
            return true
        }
    }

    func badge(_ workspace: WindowSwitcherWorkspace, height: CGFloat) -> NSImage {
        let text = NSAttributedString(string: workspace.tag, attributes: [
            .font: NSFont.systemFont(ofSize: (height * 0.62).rounded(), weight: .bold).rounded,
            .foregroundColor: NSColor(srgbRed: 0.08, green: 0.1, blue: 0.16, alpha: 1)
        ])
        let textSize = text.size()
        let size = NSSize(width: max(height, (textSize.width + height * 0.5).rounded(.up)), height: height)
        let color = Self.workspaceColors[workspace.index % Self.workspaceColors.count]
        return NSImage(size: size, flipped: false) { bounds in
            color.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: height * 0.34, yRadius: height * 0.34).fill()
            text.draw(at: NSPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2))
            return true
        }
    }
}

extension CATextLayer {
    func show(_ text: NSAttributedString) {
        guard text.length > 0 else { return string = text }
        let first = text.attributes(at: 0, effectiveRange: nil)
        if let font = first[.font] as? NSFont, fontSize != font.pointSize {
            self.font = font
            fontSize = font.pointSize
        }
        foregroundColor = (first[.foregroundColor] as? NSColor)?.cgColor
        string = text
    }
}

extension NSFont {
    fileprivate var rounded: NSFont {
        fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: pointSize) } ?? self
    }
}

struct WindowSwitcherWorkspace: Hashable {
    private static let longestTag = 3

    var tag = ""
    var name = ""
    var index = 0
}

extension WindowSwitcherWorkspace {
    init(rawName: String, name: String, index: Int) {
        self.init(
            tag: rawName.count > Self.longestTag ? rawName.prefix(1).uppercased() : rawName, name: name, index: index
        )
    }

    var title: String {
        name == tag ? "Workspace \(name)" : name
    }
}
