// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ShellStyleText {
    static func title(_ profile: String) -> String {
        profile == ShellDefaults.profile ? "Default" : paletteTitle(profile)
    }

    static func paletteTitle(_ name: String) -> String {
        switch name {
        case "native": "Follow macOS"
        case ShellWallpaperPalette.themeName: "Wallpaper Colors"
        case "tonalSpot": "Tonal Spot"
        case "fruitSalad": "Fruit Salad"
        case "rose-pine": "Rosé Pine"
        default: name.replacingOccurrences(of: "-", with: " ").localizedCapitalized
        }
    }

    static func summary(_ profile: String) -> String {
        profile == ShellDefaults.profile
            ? "Familiar Mac controls with Focus Ribbon for window navigation."
            : "A custom style you added."
    }
}

extension ShellStyle {
    var title: String {
        manifest?.title ?? ShellStyleText.title(name)
    }

    var summary: String {
        manifest?.summary ?? ShellStyleText.summary(name)
    }
}

extension ShellConfigurationCoordinator {
    func styleTitle(_ profile: String) -> String {
        style(profile).title
    }

    func styleSummary(_ profile: String) -> String {
        style(profile).summary
    }
}
