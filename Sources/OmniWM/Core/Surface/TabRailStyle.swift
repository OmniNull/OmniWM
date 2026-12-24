// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

enum TabBarMetrics {
    static let height: CGFloat = 28
    static let windowGap: CGFloat = 4
    static let reservedHeight = height + windowGap
    static let iconSize: CGFloat = 16
    static let minimumTitledTabWidth: CGFloat = 120
    static let cornerRadius: CGFloat = 8
}

enum TabRailStyle: Equatable {
    case compact
    case appIcons
    case topBar

    static let iconSize: CGFloat = 20
    static let iconRowHeight: CGFloat = 28

    init(appIcons: Bool) {
        self = appIcons ? .appIcons : .compact
    }

    init(appIcons: Bool, position: TabRailPosition) {
        switch position {
        case .left:
            self.init(appIcons: appIcons)
        case .top:
            self = .topBar
        }
    }

    var edge: TabRailPosition {
        switch self {
        case .compact,
             .appIcons: .left
        case .topBar: .top
        }
    }

    var reservedWidth: CGFloat {
        switch self {
        case .compact: TabRailMetrics.totalWidth
        case .appIcons: 28
        case .topBar: TabBarMetrics.reservedHeight
        }
    }

    var hitWidth: CGFloat {
        max(reservedWidth, TabRailMetrics.hitWidth)
    }

    func fittedHeight(tabCount: Int, availableHeight: CGFloat) -> CGFloat {
        switch self {
        case .compact:
            TabRailLayout.fittedHeight(tabCount: tabCount, availableHeight: availableHeight)
        case .topBar:
            min(max(0, availableHeight), TabBarMetrics.height)
        case .appIcons:
            min(max(0, availableHeight), CGFloat(max(0, tabCount)) * Self.iconRowHeight)
        }
    }
}
