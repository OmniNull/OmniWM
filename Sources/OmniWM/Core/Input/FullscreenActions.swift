// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
import OmniWMAutomation
import OmniWMIPC

extension IPCFullscreenCommand {
    func actionDisplayName() -> String {
        switch self {
        case .managed: "Toggle OmniWM Fullscreen"
        case .native: "Toggle Native Fullscreen"
        }
    }

    func actionSpec() -> ActionSpec {
        let id: String
        let binding: KeyBinding
        switch self {
        case .managed:
            id = "toggleFullscreen"
            binding = KeyBinding(keyCode: UInt32(kVK_Return), modifiers: UInt32(optionKey))
        case .native:
            id = "toggleNativeFullscreen"
            binding = .unassigned
        }
        return ActionCatalog.action(
            id: id,
            command: .fullscreen(self),
            category: .layout,
            binding: binding
        )
    }
}
