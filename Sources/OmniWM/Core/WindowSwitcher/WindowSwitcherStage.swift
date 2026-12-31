// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct WindowSwitcherStage: Equatable {
    static let largestShare = CGSize(width: 0.58, height: 0.75)
    static let pictureRadii = WindowCornerRadii(uniform: 20)
    static let tagHeight: CGFloat = 54
    static let tagMargin: CGFloat = 22
    static let stripGap: CGFloat = 14

    let lit: CGRect
    let radii: WindowCornerRadii
    let isPicture: Bool
    let tag: CGRect

    static func area(of display: CGRect, above strip: CGRect) -> CGRect {
        guard display.intersects(strip) else { return display }
        return display.divided(atDistance: strip.maxY + stripGap - display.minY, from: .minYEdge).remainder
    }

    static func pictureSize(for window: CGSize?, in area: CGRect) -> CGSize {
        let most = CGSize(width: area.width * largestShare.width, height: area.height * largestShare.height)
        guard let window, window.width > 0, window.height > 0 else { return most.rounded }
        let scale = min(1, most.width / window.width, most.height / window.height)
        return CGSize(width: window.width * scale, height: window.height * scale).rounded
    }

    init(place: CGRect?, radii: WindowCornerRadii, window: CGSize?, tagWidth: CGFloat, area: CGRect) {
        isPicture = place == nil
        self.radii = place == nil ? Self.pictureRadii : radii
        let size = Self.pictureSize(for: window, in: area)
        let lit = place ?? CGRect(
            x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
            width: size.width, height: size.height
        )
        self.lit = lit
        let width = min(tagWidth, area.width - 2 * Self.tagMargin).rounded(.up)
        let farthest = area.maxX - Self.tagMargin - width
        tag = CGRect(
            x: max(area.minX + Self.tagMargin, min(farthest, (lit.midX - width / 2).rounded())),
            y: max(area.minY, min(area.maxY - Self.tagHeight, lit.minY + Self.tagMargin)),
            width: width, height: Self.tagHeight
        )
    }
}

extension CGSize {
    fileprivate var rounded: CGSize {
        CGSize(width: width.rounded(), height: height.rounded())
    }
}
