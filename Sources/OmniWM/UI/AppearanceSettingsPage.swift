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
        Form {
            MotionSettingsSection(settings: settings, controller: controller)

            Section("Tab Rails") {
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
            }

            Section("Window Corners") {
                AppWindowCornerSettings(preferences: windowCornerPreferences)
            }
            .id("Window Corners")
        }
        .formStyle(.grouped)
    }
}

private struct MotionSettingsSection: View {
    @Bindable var settings: SettingsStore
    let controller: WMController

    private var policy: MotionPolicy {
        controller.motionPolicy
    }

    var body: some View {
        @Bindable var niri = settings.niri
        Section("Motion") {
            Toggle("Enable Animations", isOn: Binding(
                get: { policy.userAnimationsEnabled },
                set: { controller.setAnimationsEnabled($0) }
            ))
            .id("Enable Animations")
            .disabled(policy.systemReducesMotion)
            .settingsField(.generalAnimationsEnabled)
            SettingsCaption(
                policy.systemReducesMotion
                    ? "Off while macOS Reduce Motion is on."
                    : "Turns OmniWM animations on or off immediately."
            )

            feel
            speed

            Toggle("Pictures While Sliding", isOn: $niri.picturesWhileSliding)
                .id("Pictures While Sliding")
                .settingsField(.niriPicturesWhileSliding)
            SettingsCaption(
                "Niri columns slide as pictures, so windows, gaps and borders stay together even when an app is slow. Video stutters until they stop. Needs Screen Recording."
            )

            Toggle("Slide Workspace Switches", isOn: $settings.slideWorkspaceSwitches)
                .id("Slide Workspace Switches")
                .disabled(!policy.animationsEnabled)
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
            .disabled(!policy.animationsEnabled || !settings.slideWorkspaceSwitches)
            .settingsField(.generalWorkspaceSlideDirection)
            SettingsCaption("Applies to the switches above. Trackpad swipes follow your fingers.")
        }
        .id("Motion")
    }

    private var feel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Feel")
            Picker("Feel", selection: Binding(
                get: { policy.animationFeel },
                set: { controller.setAnimationFeel($0) }
            )) {
                ForEach(MotionFeel.allCases, id: \.self) { feel in
                    Text(feel.rawValue.capitalized).tag(feel)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!policy.animationsEnabled)
            .settingsField(.generalAnimationFeel)
            MotionColumnPreview(policy: policy)
                .id(policy.animationsEnabled)
            SettingsCaption(policy.animationFeel.caption)
        }
        .id("Feel")
        .help("Changes how windows and workspaces slide. In Dwindle, only the pace changes.")
    }

    @ViewBuilder private var speed: some View {
        SettingsSliderRow(
            field: .init(.generalAnimationSpeed),
            label: "Speed",
            value: Binding(
                get: { policy.animationSpeed },
                set: { controller.setAnimationSpeed($0) }
            ),
            range: AnimationSpeed.range,
            step: 0.25,
            valueText: "\(policy.animationSpeed.formatted(.number.precision(.fractionLength(0 ... 2))))×",
            resetAction: { controller.setAnimationSpeed(SettingsStore.defaultExport.animationSpeed) }
        )
        .id("Speed")
        .disabled(!policy.animationsEnabled)
        SettingsCaption("Scales tiling, workspace slides, OmniShell widgets, popouts and drawers. The default is 1×.")
    }
}

extension MotionFeel {
    fileprivate var caption: String {
        switch self {
        case .gentle: "Slower, with a soft glide into place."
        case .balanced: "Smooth and steady."
        case .lively: "Balanced with a hint of spring."
        case .snappy: "Quick with a hint of spring."
        case .crisp: "Quickest, stops without spring."
        }
    }
}

private struct MotionColumnPreview: View {
    let policy: MotionPolicy
    @State private var advanced = false

    var body: some View {
        GeometryReader { geometry in
            let stride = geometry.size.width / 3
            HStack(spacing: 0) {
                window("safari", focused: false)
                window("doc.text", focused: !advanced)
                window("terminal", focused: advanced)
                window("photo", focused: false)
            }
            .frame(width: stride * 4)
            .offset(x: advanced ? -stride : 0)
        }
        .frame(height: 62)
        .background(.quaternary, in: .rect(cornerRadius: 10))
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
        .onChange(of: policy.animationFeel) {
            guard policy.animationsEnabled else { return }
            let spring = policy.snapshot().scaled(.niriHorizontalViewMovement)
            let damping = 2 * spring.stiffness.squareRoot() * spring.dampingRatio
            withAnimation(.interpolatingSpring(stiffness: spring.stiffness, damping: damping)) {
                advanced.toggle()
            }
        }
    }

    private func window(_ symbol: String, focused: Bool) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "ellipsis")
                .font(.caption2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .foregroundStyle(.secondary)
            Divider()
            Image(systemName: symbol)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(.secondary)
        }
        .background(.background, in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.tint, lineWidth: 2)
                .opacity(focused ? 1 : 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 7)
    }
}
