// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SettingsSearchIndex {
    static let styleSettings: [SettingsSearchEntry] = [
        setting("Custom Bar", section: .styles, tab: "lanes"),
        setting("Bar Widgets", section: .styles, tab: "lanes"),
        setting("Position", section: .styles, tab: "placement"),
        setting("Notch Mode", section: .styles, tab: "placement"),
        setting("Bar Thickness", section: .styles, tab: "appearance"),
        setting("Background Opacity", section: .styles, tab: "appearance"),
        setting("Notification Badges", section: .styles, tab: "behavior"),
        setting("Auto-Hide", section: .styles, tab: "behavior"),
        setting("Excluded Apps", section: .styles, tab: "apps"),
        setting("Icon Overrides", section: .styles, tab: "apps"),
        setting("Show Dynamic Island", section: .styles, tab: "island", anchor: "placement"),
        setting("Island Widgets", section: .styles, tab: "island"),
        setting("Component Regions", section: .styles, tab: "island"),
        setting("Island Appearance", section: .styles, tab: "island", anchor: "appearance"),
        setting("Island Interaction", section: .styles, tab: "island", anchor: "interaction"),
        setting("Island Motion", section: .styles, tab: "island", anchor: "interaction"),
        setting("Style Profile", section: .styles),
        setting("Color Palette", section: .styles),
        setting("Wallpaper Colors", section: .styles),
        setting("Clock", section: .styles, itemID: "clock"),
        setting("Weather", section: .styles, itemID: "weather"),
        setting("World Clock", section: .styles, itemID: "world-clock"),
        setting("Volume", section: .styles, itemID: "volume"),
        setting("Drawer", section: .styles, tab: "drawers")
    ]
}
