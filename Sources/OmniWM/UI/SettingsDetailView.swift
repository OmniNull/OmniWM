// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsDetailView: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    @Bindable var windowCornerPreferences: GlobalWindowCornerPreferences
    let updateCoordinator: (any AppUpdateCoordinating)?
    @Bindable var navigation: SettingsNavigationModel

    var body: some View {
        let topic = SettingsTopic.containing(navigation.route)
        VStack(spacing: 0) {
            if topic.pages.count > 1 {
                Picker("Page", selection: Binding(
                    get: { topic.pages.first { $0.contains(navigation.route) } ?? topic.pages[0] },
                    set: { navigation.request($0.route) }
                )) {
                    ForEach(topic.pages) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.vertical, 12)
            }
            ScrollViewReader { proxy in
                GeometryReader { geometry in
                    contentView
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                        .onChange(of: navigation.visit, initial: true) {
                            if let anchor = navigation.route.anchor { proxy.scrollTo(anchor, anchor: .top) }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var contentView: some View {
        switch navigation.section {
        case .general:
            GeneralSettingsPage(
                settings: settings, controller: controller, updateCoordinator: updateCoordinator,
                navigation: navigation
            )
        case .appearance:
            if navigation.route.tab == "borders" {
                BorderSettingsPage(settings: settings, controller: controller, navigation: navigation)
            } else {
                MovementSettingsPage(
                    settings: settings, controller: controller, corners: windowCornerPreferences,
                    navigation: navigation
                )
            }
        case .appTheming:
            AppThemingSettingsPage(settings: settings, controller: controller, navigation: navigation)
        case .styles:
            switch navigation.route.tab {
            case "island": BarIslandPage(controller: controller, navigation: navigation)
            case "drawers": BarDrawersPage(controller: controller, navigation: navigation)
            default: BarSettingsPage(settings: settings, controller: controller, navigation: navigation)
            }
        case .menuBar:
            MenuBarSettingsPage(settings: settings, controller: controller, navigation: navigation)
        case .network:
            PermissionsSettingsPage(settings: settings, controller: controller, navigation: navigation)
        case .workspaces:
            WorkspacesSettingsPage(settings: settings, controller: controller, navigation: navigation)
        case .layouts:
            WindowsSettingsPage(settings: settings, controller: controller, navigation: navigation)
        case .monitors:
            DisplaysSettingsPage(settings: settings, controller: controller, navigation: navigation)
        case .appRules:
            AppRulesView(settings: settings, controller: controller, editorState: navigation.ruleEditorState)
        case .overview:
            tool(.overview)
        case .windowSwitcher:
            tool(.switcher)
        case .hotkeys:
            HotkeySettingsView(settings: settings, controller: controller)
        case .mouseTrackpad:
            if navigation.route.tab == "mouse" {
                MouseSettingsPage(settings: settings, controller: controller, navigation: navigation)
            } else {
                TrackpadSettingsPage(settings: settings, controller: controller, navigation: navigation)
            }
        case .commandPalette:
            tool(.palette)
        case .launcher:
            LauncherSettingsPage(settings: settings, controller: controller, navigation: navigation)
        case .quakeTerminal:
            tool(.terminal)
        case .diagnostics:
            TroubleshootingSettingsPage(settings: settings, controller: controller, navigation: navigation)
        }
    }

    private func tool(_ tool: SettingsTool) -> some View {
        ToolSettingsPage(tool: tool, settings: settings, controller: controller, navigation: navigation).id(tool)
    }
}
