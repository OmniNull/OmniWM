// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum CommandPaletteMode: String, CaseIterable, Codable {
    case windows
    case menu
    case clipboard
    case commands
    case applications
    case files
    case themes
}
