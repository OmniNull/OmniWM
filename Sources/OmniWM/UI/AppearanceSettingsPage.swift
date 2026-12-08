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
        Binding(get: { navigation.route.tab ?? "app" }, set: { navigation.selectTab($0) })
    }

    var body: some View {
        SettingsTabs(selection: selection, tabs: [("App & Motion", "app"), ("Window Borders", "borders")]) { tab in
            if tab == "borders" {
                BorderSettingsTab(settings: settings, controller: controller)
            } else {
                appAppearance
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
                    localized: "Over Windows and Hidden give grouped windows the rail’s width. Applies to Niri and Dwindle."
                )

                Toggle("Show app icons in tab rails", isOn: Binding(
                    get: { settings.tabRailAppIcons },
                    set: { controller.setTabRailAppIcons($0) }
                ))
                .id("Show app icons in tab rails")
                .disabled(settings.tabRailMode == .hidden)
                .settingsField(.appearanceTabRailAppIcons)
                SettingsCaption(localized: "Replaces compact markers with app icons. Applies to Niri and Dwindle.")

                Toggle("Enable Animations", isOn: animationsEnabled)
                    .id("Enable Animations")
                    .disabled(controller.motionPolicy.systemReducesMotion)
                    .settingsField(.generalAnimationsEnabled)
                SettingsCaption(
                    controller.motionPolicy.systemReducesMotion
                        ? String(localized: "Off while macOS Reduce Motion is on.")
                        : String(localized: "Turns OmniWM-authored animations on or off live without relaunching.")
                )

                Toggle("Slide Workspace Switches", isOn: $settings.slideWorkspaceSwitches)
                    .id("Slide Workspace Switches")
                    .disabled(!controller.motionPolicy.animationsEnabled)
                    .settingsField(.generalSlideWorkspaceSwitches)
                SettingsCaption(
                    localized: "Workspace switches from shortcuts, the command palette and omniwmctl slide like a trackpad swipe. Needs Screen Recording."
                )

                SettingsSliderRow(
                    field: .init(.generalAnimationSpeed),
                    label: String(localized: "Tiling Animation Speed"),
                    value: Binding(
                        get: { controller.motionPolicy.animationSpeed },
                        set: { controller.setAnimationSpeed($0) }
                    ),
                    range: AnimationSpeed.range,
                    step: 0.25,
                    valueText: String(
                        localized: "\(controller.motionPolicy.animationSpeed.formatted(.number.precision(.fractionLength(0 ... 2))))×"
                    ),
                    resetAction: { controller.setAnimationSpeed(SettingsExport.defaults().animationSpeed) }
                )
                .id("Tiling Animation Speed")
                .disabled(!controller.motionPolicy.animationsEnabled)
                SettingsCaption(
                    localized: "1× is the default. Higher values make window and workspace transitions faster."
                )

                AppWindowCornerSettings(preferences: windowCornerPreferences)
            }
            .id("Appearance")
        }
        .formStyle(.grouped)
    }
}
