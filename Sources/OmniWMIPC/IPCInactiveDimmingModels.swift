// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation

public struct IPCInactiveDimmingQueryResult: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let direction: IPCInactiveDimmingDirection
    public let strength: Double

    public init(enabled: Bool, direction: IPCInactiveDimmingDirection, strength: Double) {
        self.enabled = enabled
        self.direction = direction
        self.strength = strength
    }
}
