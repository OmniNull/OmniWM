// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct AppearanceSettingsPage: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    @Bindable var windowCornerPreferences: GlobalWindowCornerPreferences
    @Environment(SettingsNavigationModel.self) private var navigation

    private var selection: Binding<String> {
        Binding(
            get: { navigation.section == .appTheming ? "theming" : navigation.route.tab ?? "app" },
            set: { tab in
                navigation.request(
                    tab == "theming"
                        ? SettingsRoute(section: .appTheming)
                        : SettingsRoute(section: .appearance, tab: tab)
                )
            }
        )
    }

    var body: some View {
        SettingsTabs(selection: selection, tabs: [
            ("App & Motion", "app"), ("Window Borders", "borders"), ("App Theming", "theming")
        ], keepsVisitedTabs: false) { tab in
            switch tab {
            case "borders": BorderSettingsTab(settings: settings, controller: controller)
            case "theming": AppThemingSettingsPage(settings: settings, controller: controller)
            default: appAppearance
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }

    private var appAppearance: some View {
        let animationsEnabled = Binding(
            get: { controller.motionPolicy.userAnimationsEnabled },
            set: { controller.setAnimationsEnabled($0) }
        )
        return Form {
            Section("Appearance") {
                Picker("Tab Rails", selection: Binding(
                    get: { settings.tabRailMode },
                    set: { controller.setTabRailMode($0) }
                )) {
                    Text("Beside Windows").tag(TabRailMode.reserved)
                    Text("Over Windows").tag(TabRailMode.overlay)
                    Text("Hidden").tag(TabRailMode.hidden)
                }
                .id("Tab Rails")
                .settingsField(.appearanceTabRailMode)
                SettingsCaption(
                    "Hidden, and Over Windows with a left rail, give grouped windows the rail’s space. Applies to Niri and Dwindle."
                )

                Picker("Tab Rail Position", selection: Binding(
                    get: { settings.tabRailPosition },
                    set: { controller.setTabRailPosition($0) }
                )) {
                    Text("Left").tag(TabRailPosition.left)
                    Text("Top").tag(TabRailPosition.top)
                }
                .id("Tab Rail Position")
                .disabled(settings.tabRailMode == .hidden)
                .settingsField(.appearanceTabRailPosition)
                SettingsCaption(
                    "Top shows a tab with the app icon and window title for each window, and always sits above the windows, even with Over Windows. Applies to Niri and Dwindle."
                )

                Toggle("Show app icons in tab rails", isOn: Binding(
                    get: { settings.tabRailAppIcons },
                    set: { controller.setTabRailAppIcons($0) }
                ))
                .id("Show app icons in tab rails")
                .disabled(settings.tabRailMode == .hidden || settings.tabRailPosition == .top)
                .settingsField(.appearanceTabRailAppIcons)
                SettingsCaption(
                    "Replaces compact markers with app icons. Applies to Niri and Dwindle. Left rail only."
                )

                Toggle("Enable Animations", isOn: animationsEnabled)
                    .id("Enable Animations")
                    .disabled(controller.motionPolicy.systemReducesMotion)
                    .settingsField(.generalAnimationsEnabled)
                SettingsCaption(
                    controller.motionPolicy.systemReducesMotion
                        ? "Off while macOS Reduce Motion is on."
                        : "Turns OmniWM-authored animations on or off live without relaunching."
                )

                Toggle("Slide Workspace Switches", isOn: $settings.slideWorkspaceSwitches)
                    .id("Slide Workspace Switches")
                    .disabled(!controller.motionPolicy.animationsEnabled)
                    .settingsField(.generalSlideWorkspaceSwitches)
                SettingsCaption(
                    "Workspace switches from shortcuts, the command palette and omniwmctl slide like a trackpad swipe. Needs Screen Recording."
                )

                Picker("Slide Direction", selection: $settings.workspaceSlideDirection) {
                    ForEach(WorkspaceSlideDirection.allCases) { direction in
                        Text(direction.displayName).tag(direction)
                    }
                }
                .id("Slide Direction")
                .disabled(!controller.motionPolicy.animationsEnabled || !settings.slideWorkspaceSwitches)
                .settingsField(.generalWorkspaceSlideDirection)
                SettingsCaption("Applies to the switches above. Trackpad swipes follow your fingers.")

                SettingsSliderRow(
                    field: .init(.generalAnimationSpeed),
                    label: "Tiling Animation Speed",
                    value: Binding(
                        get: { controller.motionPolicy.animationSpeed },
                        set: { controller.setAnimationSpeed($0) }
                    ),
                    range: AnimationSpeed.range,
                    step: 0.25,
                    valueText: "\(controller.motionPolicy.animationSpeed.formatted(.number.precision(.fractionLength(0 ... 2))))×",
                    resetAction: { controller.setAnimationSpeed(SettingsExport.defaults().animationSpeed) }
                )
                .id("Tiling Animation Speed")
                .disabled(!controller.motionPolicy.animationsEnabled)
                SettingsCaption(
                    "1× is the default. Higher values make window and workspace transitions faster."
                )

                AppWindowCornerSettings(preferences: windowCornerPreferences)
            }
            .id("Appearance")
        }
        .formStyle(.grouped)
    }
}
