// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
enum ShellDesktopWriteTitle {
    static func title(_ target: ShellSettingsWriteQueue.Target, editor: ShellDesktopEditor) -> String {
        let path = target.path, key = path.last ?? ""
        let place: [String] = switch path.first {
        case "widgets" where path.count > 2:
            [editor.displayTitle(for: path[1]), name(of: key, in: editor.schema(for: path[1])?.options)]
        case "island" where path.count > 2:
            [editor.componentTitle(path[1]), name(of: key, in: editor.componentDescriptor(path[1])?.options)]
        case "island": ["Island", island[key] ?? ShellComponentOption.title(for: key)]
        case "island-root": ["Island", name(of: key, in: editor.islandRootOptions)]
        case "drawer" where path.count > 2:
            [ShellBarLayout.title(of: path[1]), drawer[key] ?? ShellComponentOption.title(for: key)]
        case "barShader": [BarSettingsPage.effect.title]
        case "calendars": [BarSettingsPage.calendars.title]
        default: [others[key] ?? bar[key]?.title ?? ShellComponentOption.title(for: key)]
        }
        let monitor = editor.monitors.first { $0.id == target.monitor }?.name
        let style = target.profile.isEmpty ? nil : editor.configuration.styleTitle(target.profile)
        return ([style, monitor].compactMap(\.self) + place).joined(separator: " · ")
    }

    private static func name(of key: String, in options: [String: ShellComponentOption]?) -> String {
        options?[key]?.title ?? others[key] ?? ShellComponentOption.title(for: key)
    }

    private static let bar: [String: SettingsControlKey] = [
        "enabled": .barOn, "position": .barPosition, "fullWidth": .barFullWidth, "fullWidthIgnoresDock": .barOverDock,
        "height": .barThickness, "reserveLayoutSpace": .barReserve, "windowLevel": .barLevel, "xOffset": .barOffsetX,
        "yOffset": .barOffsetY, "notchMode": .barNotch, "fullWidthNotchMode": .barNotch,
        "notchActiveZoneWidth": .barNotchZone, "fillLeftOfNotchWidth": .barNotchFill, "autoHide": .barAutoHide,
        "edgeReveal": .barEdge, "autoHideRevealDelayMilliseconds": .barShowDelay,
        "autoHideHideDelayMilliseconds": .barHideDelay, "revealModifier": .barHold,
        "revealHoldMilliseconds": .barHoldDelay, "hideInNativeFullscreen": .barFullScreen,
        "transparentBackground": .barBackground, "solidBlackBackground": .barBackground,
        "backgroundOpacity": .barOpacity, "showItemBackgrounds": .barItemBoxes, "showAccentHighlights": .barHighlights,
        "inactiveIconOpacity": .barOtherIcons, "accentColor": .barAccent, "textColor": .barText,
        "showLabels": .barLabels, "hideEmptyWorkspaces": .barHideEmpty, "showFloatingWindows": .barFloating,
        "deduplicateAppIcons": .barGroupApps, "hoverPreviewsEnabled": .barPreviews, "notificationBadges": .barBadges,
        "notificationBadgeRefreshIntervalSeconds": .barBadgeTime, "systemStatsButton": .barStats
    ]

    private static let island = [
        "displays": "Show it on", "fullscreen": "Show it in full screen", "width": "Widest", "height": "Tallest"
    ]

    private static let drawer = [
        "edge": "Where it comes from", "hover": "Open it when the pointer is at the edge",
        "reach": "Depth of that area", "width": "Length of that area", "close": "Close it when the pointer leaves",
        "chrome": "Background behind the widgets"
    ]

    private static let others = [
        "profile": "Style", "theme": "Colors", "scheme": "Colors", "weather": "Weather", "zones": "Cities"
    ]
}
