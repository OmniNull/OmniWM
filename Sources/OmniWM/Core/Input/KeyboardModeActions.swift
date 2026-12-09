// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

extension IPCKeyboardModeCommand {
    func actionDisplayName() -> String {
        switch self {
        case .togglePause: "Pause or Resume Shortcuts"
        case .beginPrefix: "Begin Prefix"
        case .toggleWindowMode: "Enter or Leave Window Mode"
        case .exit: "Leave Keyboard Mode"
        }
    }

    func actionSpec() -> ActionSpec {
        let id: String
        let keywords: [String]
        switch self {
        case .togglePause:
            id = "toggleShortcutPause"
            keywords = ["pause", "resume", "shortcuts", "hotkeys", "passthrough", "disable"]
        case .beginPrefix:
            id = "beginPrefix"
            keywords = ["prefix", "leader", "tmux", "mode", "keys"]
        case .toggleWindowMode:
            id = "toggleWindowMode"
            keywords = ["window mode", "mode", "layer", "keys"]
        case .exit:
            id = "exitKeyboardMode"
            keywords = ["exit", "leave", "mode", "resume"]
        }
        return ActionCatalog.action(
            id: id,
            command: .keyboardMode(self),
            category: .focus,
            binding: .unassigned,
            keywords: keywords
        )
    }
}
