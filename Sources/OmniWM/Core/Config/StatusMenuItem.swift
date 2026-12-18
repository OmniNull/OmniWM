// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

enum StatusMenuItem: String, CaseIterable, Identifiable {
    case hiddenIcons
    case settings
    case appRules
    case openShellFolder
    case community
    case checkForUpdates
    case advanced
    case diagnostics
    case helpLinks
    case sponsors
    case relaunch

    var id: String {
        rawValue
    }
}
