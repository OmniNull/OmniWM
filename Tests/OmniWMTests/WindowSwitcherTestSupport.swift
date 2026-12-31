// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM

@MainActor
extension WindowSwitcherMarker {
    static func unseen(
        windowRanks: @escaping () -> [UInt32: Int] = { [:] },
        makeShade: @escaping (CGRect) -> WindowSwitcherShade? = { _ in nil }
    ) -> WindowSwitcherMarker {
        var operations = BorderWindow.Operations.live
        operations.createLayerPanel = { _ in nil }
        operations.queryWindowInfoDeferred = { _ in nil }
        return WindowSwitcherMarker(
            ring: WindowSwitcherRing(operations: operations), spotlight: WindowSwitcherSpotlight(makeShade: makeShade),
            windowRanks: windowRanks
        )
    }
}
