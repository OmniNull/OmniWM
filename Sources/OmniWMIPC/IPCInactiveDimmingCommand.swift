// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation

extension IPCInactiveDimmingCommand {
    func encodeArguments(to writer: inout IPCCommandArgumentWriter) throws {
        switch self {
        case let .set(enabled):
            try writer.encode(enabled: enabled)
        case let .setDirection(direction):
            try writer.encode(dimmingDirection: direction)
        case let .setStrength(strength):
            try writer.encode(strength: strength)
        case .toggle:
            break
        }
    }
}
