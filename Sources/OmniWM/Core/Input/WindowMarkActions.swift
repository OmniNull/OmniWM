// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension WindowMarkHotkeyAction {
    func actionDisplayName() -> String {
        switch self {
        case .set: "Set Mark on Focused Window"
        case .remove: "Remove Mark from Focused Window"
        }
    }
}
