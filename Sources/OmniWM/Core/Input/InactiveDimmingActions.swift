// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation

extension IPCInactiveDimmingCommand {
    func actionDisplayName() -> String {
        switch self {
        case .toggle: "Toggle Dim Inactive Windows"
        case let .set(enabled): enabled ? "Turn On Dim Inactive Windows" : "Turn Off Dim Inactive Windows"
        case .setDirection: "Set Dim Inactive Windows Direction"
        case .setStrength: "Set Dim Inactive Windows Strength"
        }
    }
}
