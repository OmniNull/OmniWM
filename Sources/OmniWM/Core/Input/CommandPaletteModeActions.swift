// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
import OmniWMAutomation
import OmniWMIPC

extension IPCCommandPaletteMode {
    func actionDisplayName() -> String {
        switch self {
        case .windows: "Command Palette: Windows"
        case .menu: "Command Palette: Menu"
        case .clipboard: "Command Palette: Clipboard"
        case .commands: "Command Palette: Commands"
        case .applications: "Command Palette: Launcher"
        case .files: "Command Palette: Files"
        case .themes: "Switch Desktop Theme"
        }
    }

    func actionSpec() -> ActionSpec {
        let keywords: [String] = switch self {
        case .windows: ["palette", "windows", "switch"]
        case .menu: ["palette", "menu"]
        case .clipboard: ["palette", "clipboard", "history", "paste"]
        case .commands: ["palette", "commands"]
        case .applications: ["palette", "applications", "apps", "launcher"]
        case .files: ["palette", "files", "search"]
        case .themes: ["palette", "themes", "wallpaper", "appearance", "colors"]
        }
        let binding = self == .themes
            ? KeyBinding(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | optionKey))
            : KeyBinding.unassigned
        return ActionCatalog.action(
            id: "openCommandPalette." + rawValue,
            command: .openCommandPaletteMode(self),
            category: .focus,
            binding: binding,
            keywords: keywords
        )
    }
}
