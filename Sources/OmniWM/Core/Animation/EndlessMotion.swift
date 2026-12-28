// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import QuartzCore

extension CAAnimation {
    static let endlessFrameRates = CAFrameRateRange(minimum: 60, maximum: 72, preferred: 60)

    func repeatForever() {
        repeatCount = .infinity
        preferredFrameRateRange = Self.endlessFrameRates
    }
}
