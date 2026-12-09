// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
import OmniWMAutomation
import OmniWMIPC

extension IPCMonitorFocusCommand {
    func actionDisplayName() -> String {
        switch self {
        case .previous: "Focus Previous Monitor in Order"
        case .next: "Focus Next Monitor in Order"
        case .last: "Focus Last Active Monitor"
        }
    }

    func actionSpec() -> ActionSpec {
        let id: String
        let binding: KeyBinding
        switch self {
        case .previous:
            id = "focusMonitorPrevious"
            binding = .unassigned
        case .next:
            id = "focusMonitorNext"
            binding = KeyBinding(keyCode: UInt32(kVK_Tab), modifiers: UInt32(controlKey | cmdKey))
        case .last:
            id = "focusMonitorLast"
            binding = KeyBinding(keyCode: UInt32(kVK_ANSI_Grave), modifiers: UInt32(controlKey | cmdKey))
        }
        return ActionCatalog.action(
            id: id,
            command: .monitorFocus(self),
            category: .monitor,
            binding: binding
        )
    }
}
