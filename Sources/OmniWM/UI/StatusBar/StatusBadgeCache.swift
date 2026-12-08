// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct StatusBadgeCache<Key: Equatable> {
    static var dotFraction: CGFloat {
        1.0 / 3.0
    }

    private var key: Key?
    private var image: NSImage?
    private(set) var renders = 0

    mutating func badged(key: Key, base: () -> NSImage?) -> NSImage? {
        if self.key == key, let image { return image }
        guard let base = base() else { return nil }
        let badged = Self.render(base)
        self.key = key
        image = badged
        renders += 1
        return badged
    }

    private static func render(_ base: NSImage) -> NSImage {
        let image = NSImage(size: base.size, flipped: false) { rect in
            if base.isTemplate {
                NSColor.labelColor.set()
                base.draw(in: rect)
                rect.fill(using: .sourceAtop)
            } else {
                base.draw(in: rect)
            }
            let diameter = (min(rect.width, rect.height) * dotFraction).rounded(.down)
            let dot = NSRect(x: rect.maxX - diameter, y: rect.maxY - diameter, width: diameter, height: diameter)
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.accessibilityDescription = base.accessibilityDescription
        return image
    }
}
