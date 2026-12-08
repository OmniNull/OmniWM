// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum ShellDesktopWriteTitle {
    @MainActor
    static func title(_ target: ShellSettingsWriteQueue.Target, editor: ShellDesktopEditor) -> String {
        let key = target.path.last ?? ""
        var parts = [editor.configuration.styleTitle(target.profile)]
        if let monitor = editor.monitors.first(where: { $0.id == target.monitor }) {
            parts.append(monitor.name)
        }
        if target.path.first == "widgets", target.path.count > 2 {
            let widget = target.path[1]
            parts.append(ShellBarLayout.title(of: widget))
            if let option = editor.schema(for: widget)?.options[key] {
                parts.append(option.title)
            } else {
                parts.append(ShellWidgetSettingsModel.title(key))
            }
        } else if target.path.first == "island", target.path.count > 2 {
            let id = target.path[1]
            parts.append(editor.componentTitle(id))
            parts.append(option(editor.componentDescriptor(id)?.options[key], fallback: key))
        } else if target.path.first == "island-root" {
            parts.append("Island")
            parts.append(option(editor.islandRootOptions[key], fallback: key))
        } else if target.path.first == "drawer", target.path.count > 2 {
            parts.append(ShellBarLayout.title(of: target.path[1]))
            parts.append(drawerSetting(key))
        } else {
            parts.append(setting(key))
        }
        return parts.joined(separator: " · ")
    }

    private static func option(_ option: ShellComponentOption?, fallback: String) -> String {
        option?.title ?? ShellWidgetSettingsModel.title(fallback)
    }

    static func setting(_ key: String) -> String {
        switch key {
        case "position": "Position"
        case "fullWidth": "Full Width"
        case "fullWidthIgnoresDock": "Ignore Side Dock"
        case "windowLevel": "Window Level"
        case "xOffset": "X Offset"
        case "yOffset": "Y Offset"
        case "reserveLayoutSpace": "Reserve Space for Workspace Bar"
        case "fullWidthNotchMode": "Notch Mode"
        case "notchMode": "Notch Mode"
        case "transparentBackground": "Transparent Background"
        case "solidBlackBackground": "Solid Black Background"
        case "showItemBackgrounds": "Show Item Backgrounds"
        case "showAccentHighlights": "Show Accent Highlights"
        case "enabled": "Enable Workspace Bar"
        case "showLabels": "Show Workspace Labels"
        case "showFloatingWindows": "Show Floating Windows"
        case "deduplicateAppIcons": "Deduplicate App Icons"
        case "hideEmptyWorkspaces": "Hide Empty Workspaces"
        case "autoHide": "Automatically hide and show the workspace bar"
        case "height": "Bar Thickness"
        case "backgroundOpacity": "Background Opacity"
        case "inactiveIconOpacity": "Inactive Icon Opacity"
        case "notchActiveZoneWidth": "Active Zone Width"
        case "fillLeftOfNotchWidth": "Fill Width"
        case "notificationBadgeRefreshIntervalSeconds": "Refresh Interval"
        case "autoHideRevealDelayMilliseconds": "Auto-Hide Reveal Delay"
        case "edgeReveal": "Reveal at Screen Edge"
        case "autoHideHideDelayMilliseconds": "Auto-Hide Hide Delay"
        case "revealHoldMilliseconds": "Reveal Hold Delay"
        case "values": "Background Effect"
        case "fps": "Frame Rate"
        default: ShellWidgetSettingsModel.title(key)
        }
    }

    private static func drawerSetting(_ key: String) -> String {
        switch key {
        case "reach": "Hover Area Depth"
        case "width": "Hover Area Length"
        default: setting(key)
        }
    }
}
