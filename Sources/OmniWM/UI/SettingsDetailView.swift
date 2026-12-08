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
        VStack(alignment: .leading, spacing: 0) {
            SettingsPaneHeading(title: navigation.section.sidebarTitle, subtitle: navigation.section.subtitle)
            ScrollViewReader { proxy in
                GeometryReader { geometry in
                    contentView
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                        .onChange(of: navigation.route, initial: true) { _, route in
                            if let anchor = route.anchor { proxy.scrollTo(anchor, anchor: .top) }
                        }
                        .onChange(of: navigation.searchReveal) { _, reveal in
                            if let anchor = reveal?.route.anchor { proxy.scrollTo(anchor, anchor: .top) }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle(navigation.section.sidebarTitle)
        .toolbar(removing: .title)
    }

    private var sectionSelection: Binding<SettingsSection> {
        Binding(get: { navigation.section }, set: { navigation.section = $0 })
    }

    @ViewBuilder
    private var contentView: some View {
        switch navigation.section {
        case .general:
            GeneralSettingsTab(settings: settings, controller: controller, updateCoordinator: updateCoordinator)
        case .appearance,
             .appTheming:
            AppearanceSettingsPage(
                settings: settings,
                controller: controller,
                windowCornerPreferences: windowCornerPreferences
            )
        case .styles:
            ShellDesktopEditorPage(settings: settings, controller: controller)
        case .menuBar:
            MenuBarSettingsPage(settings: settings, controller: controller)
        case .network:
            NetworkPermissionsSettingsPage(settings: settings, controller: controller)
        case .workspaces:
            WorkspacesSettingsTab(settings: settings, controller: controller)
        case .layouts:
            LayoutSettingsPage(settings: settings, controller: controller)
        case .monitors:
            MonitorSettingsTab(settings: settings, controller: controller, navigation: navigation)
        case .appRules:
            AppRulesView(settings: settings, controller: controller, editorState: navigation.ruleEditorState)
        case .overview,
             .windowSwitcher:
            SettingsTabs(
                selection: sectionSelection, tabs: [("Overview", .overview), ("Window Switcher", .windowSwitcher)],
                keepsVisitedTabs: false
            ) { section in
                if section == .overview {
                    OverviewSettingsTab(settings: settings, controller: controller)
                } else {
                    WindowSwitcherSettingsTab(settings: settings, controller: controller)
                }
            }
            .padding(.horizontal, 20)
        case .hotkeys:
            HotkeySettingsView(settings: settings, controller: controller)
        case .mouseTrackpad:
            MouseTrackpadSettingsTab(settings: settings, controller: controller)
        case .commandPalette,
             .launcher,
             .quakeTerminal:
            SettingsTabs(selection: sectionSelection, tabs: [
                ("Command Palette", .commandPalette), ("Launcher", .launcher), ("Quake Terminal", .quakeTerminal)
            ], keepsVisitedTabs: false) { section in
                switch section {
                case .launcher: LauncherSettingsPage(settings: settings, controller: controller, navigation: navigation)
                case .quakeTerminal: QuakeTerminalSettingsTab(settings: settings, controller: controller)
                default: CommandPaletteSettingsTab(settings: settings)
                }
            }
            .padding(.horizontal, 20)
        case .diagnostics:
            DiagnosticsSettingsTab(controller: controller)
        case .advanced:
            AdvancedSettingsPage(settings: settings, controller: controller)
        }
    }
}

struct SettingsPaneHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }
}
