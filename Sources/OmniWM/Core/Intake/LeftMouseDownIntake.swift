// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct LeftMouseDownIntake: Sendable {
    let location: CGPoint
    let modifiers: CGEventFlags
    let timestamp: CGEventTimestamp
    let windowServerFrames: [WindowToken: CGRect]
    var dragTarget: (location: CGPoint, windowId: Int)?
    var clickCount: Int64 = 1
    var scriptGeometryGeneration: UInt64 = 0
    var scriptGeometryWindowID: UInt32 = 0
    var picturedWindowId: Int?
}
