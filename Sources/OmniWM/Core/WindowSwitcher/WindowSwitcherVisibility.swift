// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct WindowSwitcherVisibility {
    private let needed: CGFloat
    private var parts: [CGRect]

    init(of window: CGRect, on display: CGRect) {
        let seen = window.intersection(display)
        parts = seen.isEmpty ? [] : [seen]
        needed = min(window.width * window.height, display.width * display.height) / 2
    }

    var isEnough: Bool {
        !parts.isEmpty && parts.reduce(0) { $0 + $1.width * $1.height } >= needed
    }

    mutating func cover(with other: CGRect) {
        guard parts.contains(where: { $0.intersects(other) }) else { return }
        parts = parts.flatMap { part -> [CGRect] in
            let hidden = part.intersection(other)
            guard !hidden.isEmpty else { return [part] }
            return [
                CGRect(x: part.minX, y: part.minY, width: part.width, height: hidden.minY - part.minY),
                CGRect(x: part.minX, y: hidden.maxY, width: part.width, height: part.maxY - hidden.maxY),
                CGRect(x: part.minX, y: hidden.minY, width: hidden.minX - part.minX, height: hidden.height),
                CGRect(x: hidden.maxX, y: hidden.minY, width: part.maxX - hidden.maxX, height: hidden.height)
            ].filter { !$0.isEmpty }
        }
    }
}
