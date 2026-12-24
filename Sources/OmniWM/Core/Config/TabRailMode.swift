// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

enum TabRailMode: String, Codable, CaseIterable, Equatable, Sendable {
    case reserved
    case overlay
    case hidden

    func effective(at position: TabRailPosition) -> TabRailMode {
        self == .overlay && position == .top ? .reserved : self
    }

    func reservedWidth(for style: TabRailStyle) -> CGFloat {
        self == .reserved ? style.reservedWidth : 0
    }
}
