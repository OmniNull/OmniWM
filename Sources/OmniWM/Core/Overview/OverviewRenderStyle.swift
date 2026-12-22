// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
import CoreText
import Foundation

enum OverviewRenderStyle {
    enum Colors {
        static let windowBackground = CGColor(red: 0.15, green: 0.15, blue: 0.18, alpha: 1.0)
        static let windowDimmed = CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 0.7)
        static let closeButtonBackground = CGColor(red: 0.9, green: 0.3, blue: 0.3, alpha: 0.9)
        static let closeButtonHover = CGColor(red: 1.0, green: 0.4, blue: 0.4, alpha: 1.0)
        static let closeButtonX = CGColor(gray: 1.0, alpha: 1.0)
        static let searchBarBackground = CGColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 0.96)
        static let searchBarBorder = CGColor(gray: 1, alpha: 0.14)
        static let searchSelectionAlpha: CGFloat = 0.4
        static let searchPlaceholder = CGColor(gray: 0.60, alpha: 1)
        static let searchCount = CGColor(gray: 0.68, alpha: 1)
        static let searchClearBackground = CGColor(gray: 1, alpha: 0.10)
        static let searchClearMark = CGColor(gray: 0.85, alpha: 1)
        static let textWhite = CGColor(gray: 1.0, alpha: 1.0)
        static let textGray = CGColor(gray: 0.7, alpha: 1.0)
        static let workspaceLabelActive = CGColor(red: 0.3, green: 0.7, blue: 1.0, alpha: 1.0)
        static let workspaceLabelInactive = CGColor(gray: 0.6, alpha: 1.0)
        static let dropTarget = CGColor(red: 0.2, green: 0.8, blue: 1.0, alpha: 1.0)
        static let columnBackground = CGColor(red: 0.12, green: 0.12, blue: 0.16, alpha: 0.6)
        static let columnBorder = CGColor(red: 0.25, green: 0.25, blue: 0.3, alpha: 1.0)
        static let columnDivider = CGColor(red: 0.2, green: 0.2, blue: 0.25, alpha: 0.8)
        static let ribbonFallback = CGColor(red: 0.12, green: 0.12, blue: 0.16, alpha: 1.0)
        static let ribbonShadeActive = CGColor(gray: 0, alpha: 0.12)
        static let ribbonShadeInactive = CGColor(gray: 0, alpha: 0.12)
        static let overflowPillBackground = CGColor(gray: 0.05, alpha: 0.82)
    }

    enum Metrics {
        static let windowCornerRadius: CGFloat = 8
        static let windowBorderWidth: CGFloat = 2
        static let selectedBorderWidth: CGFloat = 3
        static let closeButtonSize: CGFloat = 20
        static let closeButtonPadding: CGFloat = 6
        static let thumbnailInset: CGFloat = 1
        static let searchBarCornerRadius: CGFloat = 10
        static let searchBarBorderWidth: CGFloat = 1
        static let dropLineHeight: CGFloat = 4
        static let dropOutlineWidth: CGFloat = 3
        static let dropLineWidth: CGFloat = 4
        static let columnCornerRadius: CGFloat = 10
        static let dividerHeight: CGFloat = 2
        static let ribbonCornerRadius: CGFloat = 12
    }
}
