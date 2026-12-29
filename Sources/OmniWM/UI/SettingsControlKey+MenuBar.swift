// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let menuBar: [Self: Info] = [
        .statusItem: Info(
            title: "OmniWM in the menu bar", short: "Menu bar item", icon: "menubar.arrow.up.rectangle",
            undo: "Menu Bar",
            anchors: ["Show OmniWM in Menu Bar", "Status Bar"], words: ["status item", "icon"], section: .menuBar,
            tint: .blue
        ),
        .statusShows: Info(
            title: "Shows", short: "Menu bar shows", icon: "rectangle.3.group", undo: "Menu Bar",
            anchors: ["Show Workspace", "Workspace Pills"], section: .menuBar, tint: .blue
        ),
        .statusAllDisplays: Info(
            title: "Of all displays", short: "Menu bar: all displays", icon: "display.2", undo: "Menu Bar",
            anchors: ["Show All Displays"], section: .menuBar, tint: .blue
        ),
        .statusBadges: Info(
            title: "Mark the ones that want something", short: "Menu bar badges", icon: "bell.badge", undo: "Menu Bar",
            anchors: ["Show Workspace State Badges"], words: ["badge", "urgent"], section: .menuBar, tint: .blue
        ),
        .statusNumber: Info(
            title: "Numbers instead of names", short: "Menu bar: numbers", icon: "number", undo: "Menu Bar",
            anchors: ["Use Workspace Number"], section: .menuBar, tint: .blue
        ),
        .statusAppName: Info(
            title: "The app you’re in", short: "Menu bar: current app", icon: "macwindow", undo: "Menu Bar",
            anchors: ["Show Focused App"], section: .menuBar, tint: .blue
        ),
        .statusLayout: Info(
            title: "The layout", short: "Menu bar: layout", icon: "rectangle.split.2x1", undo: "Menu Bar",
            anchors: ["Show Layout"], caption: "Also on the OmniWM button of your bars.", section: .menuBar, tint: .blue
        ),
        .statusIcon: Info(
            title: "The OmniWM icon", short: "Menu bar icon", icon: "app", undo: "Menu Bar",
            anchors: ["Show Menu Bar Icon"], section: .menuBar, tint: .blue
        ),
        .menuControls: Info(
            title: "Quick controls", short: "Controls in the menu", icon: "square.grid.2x2", undo: "Menu",
            anchors: ["Show Controls", "Controls Grid"], section: .menuBar, tint: .purple
        ),
        .menuControlHelp: Info(
            title: "Explain them when you point at one", short: "Control help", icon: "questionmark.circle",
            undo: "Menu",
            anchors: ["Show Control Help"], section: .menuBar, tint: .purple
        ),
        .menuItems: Info(
            title: "Settings, updates and help", short: "Entries in the menu", icon: "list.bullet", undo: "Menu",
            anchors: ["Show OmniWM Items", "Status Menu Items"], section: .menuBar, tint: .purple
        )
    ]
}

extension SettingsControlContext {
    private enum StatusContent: String, CaseIterable {
        case icon = "Icon"
        case workspace = "Current workspace"
        case pills = "All workspaces"
    }

    private struct StatusDisplay: Equatable {
        var pills: Bool
        var workspace: Bool

        var content: StatusContent {
            get { pills ? .pills : workspace ? .workspace : .icon }
            set {
                pills = newValue == .pills
                if !pills { workspace = newValue == .workspace }
            }
        }
    }

    func menuBar(_ key: SettingsControlKey) -> SettingsControlValue {
        let bar = settings.statusBar
        let menu = settings.statusMenu
        let refresh = { controller.refreshStatusBar() }
        return switch key {
        case .statusItem:
            .toggle(everywhere(bar, \.enabled, field: .init(.statusBarEnabled)) {
                controller.statusBarController?.applyStatusItemVisibility()
            })
        case .statusShows:
            .choices(everywhere(
                read: { StatusDisplay(pills: bar.pillStyle, workspace: bar.showWorkspaceName) },
                write: { content in
                    settings.edit {
                        bar.pillStyle = content.pills
                        bar.showWorkspaceName = content.workspace
                    }
                },
                field: .init(.statusBarPillStyle, .statusBarShowWorkspaceName), apply: refresh
            ).map(\.content), StatusContent.allCases) { $0.rawValue }
        case .statusAllDisplays:
            .toggle(everywhere(bar, \.showAllMonitors, field: .init(.statusBarShowAllMonitors), apply: refresh))
        case .statusBadges:
            .toggle(everywhere(bar, \.showStateBadges, field: .init(.statusBarShowStateBadges), apply: refresh))
        case .statusNumber:
            .toggle(everywhere(bar, \.useWorkspaceId, field: .init(.statusBarUseWorkspaceId), apply: refresh))
        case .statusAppName:
            .toggle(everywhere(bar, \.showAppNames, field: .init(.statusBarShowAppNames), apply: refresh))
        case .statusLayout:
            .toggle(everywhere(bar, \.showLayout, field: .init(.statusBarShowLayout)) {
                refresh()
                controller.requestWorkspaceBarRefresh()
            })
        case .statusIcon:
            .toggle(everywhere(bar, \.showIcon, field: .init(.statusBarShowIcon), apply: refresh))
        case .menuControls:
            .toggle(everywhere(menu, \.showControls, field: .init(.statusMenuShowControls)))
        case .menuControlHelp:
            .toggle(everywhere(menu, \.showControlHelp, field: .init(.statusMenuShowControlHelp)))
        case .menuItems:
            .toggle(everywhere(menu, \.showMenuItems, field: .init(.statusMenuShowMenuItems)))
        default: .nothing
        }
    }
}
