// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct DisplayPosition: Equatable, Sendable {
    let displayUUID: String
    var origin: CGPoint
    let size: CGSize

    var frame: CGRect {
        CGRect(origin: origin, size: size)
    }
}

enum DisplayStaircase {
    static func positions(
        for desk: [DisplayPosition],
        main mainUUID: String,
        scrollingVertically: Set<String>
    ) -> [DisplayPosition]? {
        guard letsWindowsCross(desk, scrollingVertically: scrollingVertically) else { return nil }
        var corner: CGPoint?
        var steps = desk.sorted(by: standsBefore)
        for index in steps.indices {
            steps[index].origin = corner.map { CGPoint(x: $0.x, y: $0.y - steps[index].size.height) } ?? .zero
            corner = CGPoint(x: steps[index].frame.maxX, y: steps[index].frame.minY)
        }
        guard let main = steps.first(where: { $0.displayUUID == mainUUID }) else { return nil }
        for index in steps.indices {
            steps[index].origin.x -= main.origin.x
            steps[index].origin.y -= main.origin.y
        }
        return steps
    }

    private static func letsWindowsCross(_ desk: [DisplayPosition], scrollingVertically: Set<String>) -> Bool {
        for (index, display) in desk.enumerated() {
            for other in desk[(index + 1)...] {
                let upright = [display, other].count { scrollingVertically.contains($0.displayUUID) }
                if upright < 2, sharesRows(display.frame, other.frame) { return true }
                if upright > 0, sharesColumns(display.frame, other.frame) { return true }
            }
        }
        return false
    }

    private static func sharesRows(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        lhs.minY < rhs.maxY && rhs.minY < lhs.maxY
    }

    private static func sharesColumns(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        lhs.minX < rhs.maxX && rhs.minX < lhs.maxX
    }

    private static func standsBefore(_ lhs: DisplayPosition, _ rhs: DisplayPosition) -> Bool {
        if lhs.size.width != rhs.size.width { return lhs.size.width > rhs.size.width }
        if lhs.origin.x != rhs.origin.x { return lhs.origin.x < rhs.origin.x }
        if lhs.origin.y != rhs.origin.y { return lhs.origin.y < rhs.origin.y }
        return lhs.displayUUID < rhs.displayUUID
    }
}
