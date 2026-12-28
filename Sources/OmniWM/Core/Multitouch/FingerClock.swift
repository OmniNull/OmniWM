// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct FingerClock {
    static let driftAllowance = 0.001
    static let restartGap: TimeInterval = 0.1

    private(set) var offset: TimeInterval?
    private var noted: TimeInterval = 0

    mutating func note(report: TimeInterval, arrivingAt now: TimeInterval) {
        guard report.isFinite, now.isFinite else { return }
        let measured = report - now
        let expected = offset.map { $0 - (now - noted) * Self.driftAllowance }
        if let expected, abs(measured - expected) < Self.restartGap {
            offset = max(measured, expected)
        } else {
            offset = measured
        }
        noted = now
    }
}
