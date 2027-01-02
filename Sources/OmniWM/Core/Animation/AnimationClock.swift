// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import QuartzCore

final class AnimationClock {
    private let heldTime: TimeInterval?

    init(heldAt time: TimeInterval? = nil) {
        heldTime = time
    }

    func now() -> TimeInterval {
        heldTime ?? CACurrentMediaTime()
    }
}
