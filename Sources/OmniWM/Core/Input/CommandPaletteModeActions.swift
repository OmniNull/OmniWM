// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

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
        }
        return ActionCatalog.action(
            id: "openCommandPalette." + rawValue,
            command: .openCommandPaletteMode(self),
            category: .focus,
            binding: .unassigned,
            keywords: keywords
        )
    }
}
