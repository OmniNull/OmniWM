// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension StatusMenuItem {
    var title: String {
        switch self {
        case .hiddenIcons: "Show Hidden Icons"
        case .settings: "Settings"
        case .appRules: "App Rules"
        case .openShellFolder: "Open Shell Folder"
        case .community: "Community"
        case .checkForUpdates: "Check for Updates..."
        case .advanced: "Advanced"
        case .diagnostics: "Diagnostics"
        case .helpLinks: "Help & Links"
        case .sponsors: "Omni Sponsors"
        case .relaunch: "Relaunch OmniWM"
        }
    }

    var icon: String {
        switch self {
        case .hiddenIcons: "eye"
        case .settings: "gearshape"
        case .appRules: "slider.horizontal.3"
        case .openShellFolder: "folder"
        case .community: "storefront"
        case .checkForUpdates: "arrow.down.circle"
        case .advanced: "slider.horizontal.3"
        case .diagnostics: "stethoscope"
        case .helpLinks: "questionmark.circle"
        case .sponsors: "sparkles"
        case .relaunch: "arrow.clockwise"
        }
    }
}
