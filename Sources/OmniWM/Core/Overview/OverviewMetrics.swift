// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct OverviewMetrics: Equatable {
    private static let referenceHeight: CGFloat = 1_108
    private static let largestUnit: CGFloat = 1.3
    private static let smallestDisplayWidth: CGFloat = 120

    let unit: CGFloat

    init(displaySize: CGSize = .zero) {
        unit = (min(displaySize.width, displaySize.height) / Self.referenceHeight).clamped(to: 1 ... Self.largestUnit)
    }

    var edge: CGFloat {
        23 * unit
    }

    var bottomEdge: CGFloat {
        22 * unit
    }

    var gap: CGFloat {
        15 * unit
    }

    var padding: CGFloat {
        10 * unit
    }

    var spacing: CGFloat {
        8 * unit
    }

    var header: CGFloat {
        42 * unit
    }

    var topBar: CGFloat {
        77 * unit
    }

    var caption: CGFloat {
        28 * unit
    }

    var emptyLength: CGFloat {
        112 * unit
    }

    var smallestEmptyBreadth: CGFloat {
        52 * unit
    }

    var compactSize: CGFloat {
        90 * unit
    }

    var barItemHeight: CGFloat {
        43 * unit
    }

    var barItemTop: CGFloat {
        17 * unit
    }

    var searchWidth: CGFloat {
        446 * unit
    }

    private var smallestSearchWidth: CGFloat {
        240 * unit
    }

    private var controlsWidth: CGFloat {
        340 * unit
    }

    var blockCornerRadius: CGFloat {
        22 * unit
    }

    var windowCornerRadius: CGFloat {
        8.5 * unit
    }

    var titleFontSize: CGFloat {
        13 * unit
    }

    var nameFontSize: CGFloat {
        17 * unit
    }

    var numberFontSize: CGFloat {
        15 * unit
    }

    var badgeSize: CGFloat {
        25 * unit
    }

    var iconSize: CGFloat {
        20 * unit
    }

    func area(in screenFrame: CGRect, topInset: CGFloat) -> CGRect {
        CGRect(
            x: screenFrame.minX + edge,
            y: screenFrame.minY + bottomEdge,
            width: max(1, screenFrame.width - edge * 2),
            height: max(1, screenFrame.height - topBar - max(0, topInset) - bottomEdge)
        )
    }

    func searchBarFrame(in screenFrame: CGRect, topInset: CGFloat) -> CGRect {
        let beside = max(smallestSearchWidth, screenFrame.width - controlsWidth * 2)
        let width = min(searchWidth, beside, max(0, screenFrame.width - edge * 2))
        return CGRect(
            x: max(
                screenFrame.minX + edge,
                min(screenFrame.midX - width / 2, screenFrame.maxX - controlsWidth - width)
            ),
            y: screenFrame.maxY - max(0, topInset) - barItemTop - barItemHeight,
            width: width,
            height: barItemHeight
        )
    }

    func space(
        in area: CGRect, orientation: Monitor.Orientation, unitBreadth: CGFloat,
        emptyRows: Int = OverviewArrangement.Space.maximumEmptyRows
    ) -> OverviewArrangement.Space {
        let horizontal = orientation == .horizontal
        let length = horizontal ? area.width : area.height
        return OverviewArrangement.Space(
            length: length,
            breadth: horizontal ? area.height : area.width,
            unitBreadth: max(1, unitBreadth),
            occupiedPadding: horizontal ? padding * 2 : header + padding,
            linePadding: horizontal ? header + padding : padding * 2,
            emptyLength: horizontal ? emptyLength : header + padding,
            gap: gap,
            smallestScale: Self.smallestDisplayWidth / max(1, length),
            emptyRows: emptyRows
        )
    }
}
