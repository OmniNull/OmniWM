// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

enum WorkspaceSlideDirection: String, CaseIterable, Codable, Identifiable {
    case swipe
    case horizontal
    case vertical

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .swipe: "Match Trackpad Swipe"
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        }
    }

    var fixedAxis: WorkspaceSwipeAxis? {
        switch self {
        case .swipe: nil
        case .horizontal: .horizontal
        case .vertical: .vertical
        }
    }
}
