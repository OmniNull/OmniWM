// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct TabBarLayout: Equatable {
    let tabCount: Int
    let width: CGFloat
    let height: CGFloat

    init(tabCount: Int, width: CGFloat, height: CGFloat) {
        self.tabCount = max(0, tabCount)
        self.width = max(0, width)
        self.height = height
    }

    var tabWidth: CGFloat {
        tabCount > 0 ? width / CGFloat(tabCount) : width
    }

    var showsTitles: Bool {
        tabWidth >= TabBarMetrics.minimumTitledTabWidth
    }

    func tabRect(at index: Int) -> CGRect? {
        guard index >= 0, index < tabCount else { return nil }
        return CGRect(x: CGFloat(index) * tabWidth, y: 0, width: tabWidth, height: height)
    }

    func index(at point: CGPoint) -> Int? {
        guard tabCount > 0, tabWidth > 0, point.x >= 0, point.x < width, point.y >= 0, point.y < height
        else { return nil }
        return min(Int(point.x / tabWidth), tabCount - 1)
    }
}
