// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct DragLanding: Equatable {
    enum Place: Equatable {
        case home
        case beside(WindowToken, Direction)
        case between(WindowToken, WindowToken)
        case swap(WindowToken)
        case tab(WindowToken)
        case side(Direction)
        case last(Monitor.Orientation)
        case workspace
    }

    enum Refusal: Equatable {
        case stackIsFull
        case cannotSwap
    }

    let token: WindowToken
    let workspaceId: WorkspaceDescriptor.ID
    let place: Place
    let frame: CGRect
    var refusal: Refusal?
}
