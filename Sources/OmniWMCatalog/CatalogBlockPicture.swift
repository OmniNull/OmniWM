// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

package enum CatalogBlockPicture: String, CaseIterable, Sendable {
    case small = "block-small.png"
    case medium = "block-medium.png"
    case large = "block-large.png"

    package var pixels: (width: Int, height: Int) {
        switch self {
        case .small: (360, 180)
        case .medium: (760, 180)
        case .large: (760, 500)
        }
    }
}
