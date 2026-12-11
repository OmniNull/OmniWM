// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellStatsReaders: Sendable {
    var uptime: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var network: @Sendable () -> (received: UInt64, sent: UInt64)? = { SystemStatsSampler.networkBytes() }
}
