// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct SettingsDisplayScene: Equatable {
    enum Windows: Equatable {
        case columns(visible: Int?, span: Double)
        case splits(ratio: Double)
        case single(SingleWindowFit, columnSpan: Double)
    }

    var displaySize: CGSize
    var workingFrame: CGRect
    var menuBarHeight: CGFloat
    var isLaptop: Bool
    var hasNotch: Bool
    var orientation: Monitor.Orientation
    var windows: Windows
    var gap: CGFloat
    var border: BorderConfig
    var bar: CGRect?
}
