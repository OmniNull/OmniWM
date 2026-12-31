// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Synchronization

enum DisplayDesk {
    private static let origins = Mutex<[CGDirectDisplayID: CGPoint]>([:])

    static func publish(_ desk: [CGDirectDisplayID: CGPoint]) {
        origins.withLock { $0 = desk }
    }

    static func frame(of displayId: CGDirectDisplayID, actual: CGRect, mainHeight: CGFloat) -> CGRect {
        guard let origin = origins.withLock({ $0[displayId] }) else { return actual }
        return CGRect(
            origin: CGPoint(x: origin.x, y: mainHeight - origin.y - actual.height),
            size: actual.size
        )
    }
}
