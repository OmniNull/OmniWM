// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MovementSettingsPage: View {
    let settings: SettingsStore
    let controller: WMController
    let corners: GlobalWindowCornerPreferences
    @Bindable var navigation: SettingsNavigationModel

    private static let corners = SettingsGroup(
        title: "Window corners", icon: "app", tint: .coral, otherAnchors: ["Window Corners"]
    )

    static let groups = [
        SettingsGroup(title: "Animations", icon: "waveform.path", tint: .purple, toggle: .animations),
        SettingsGroup(title: "Sliding", icon: "rectangle.split.3x1", tint: .blue, keys: [.slidePictures]),
        SettingsGroup(
            title: "Switching workspaces", icon: "square.on.square", tint: .mint,
            keys: [.slideWorkspaces, .slideDirection]
        ),
        SettingsGroup(
            title: "Stacked windows", icon: "square.3.layers.3d", tint: .orange,
            keys: [.tabRails, .tabRailPosition, .tabRailIcons]
        ),
        corners
    ]

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        SettingsPageFrame { _ in
            SettingsMovementPane(context: context)
        } list: {
            SettingsGroupList(
                groups: Self.groups, context: context, navigation: navigation,
                extra: { group in
                    if group == Self.corners {
                        AppWindowCornerSettings(preferences: corners)
                            .labeledContentStyle(SettingsTrailingContentStyle())
                    }
                },
                after: { group in
                    if group == Self.groups.first {
                        SettingsCodeCount(settings: settings, paths: [
                            ["general", "animationsEnabled"], ["general", "animationFeel"],
                            ["general", "animationSpeed"], ["general", "slideWorkspaceSwitches"],
                            ["general", "workspaceSlideDirection"], ["appearance"], ["niri", "picturesWhileSliding"]
                        ])
                    }
                }
            )
        }
    }
}

private struct SettingsMovementPane: View {
    let context: SettingsControlContext
    @State private var plays = 0

    var body: some View {
        let policy = context.controller.motionPolicy
        VStack(spacing: 16) {
            Button { plays += 1 } label: {
                SettingsSlidePicture(policy: policy, border: border, plays: plays)
                    .frame(minHeight: 120, maxHeight: 220)
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.fill")
                            .frame(width: 34, height: 34)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .padding(10)
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!policy.animationsEnabled)
            .help("Watch it move")
            SettingsMovementPad(context: context.control(.feel))
                .frame(minHeight: 120, maxHeight: 220)
            Text(
                policy.animationsEnabled ? policy.animationFeel.caption : policy.systemReducesMotion
                    ? "macOS Reduce Motion is on." : "Animations are off."
            )
            .foregroundStyle(.secondary)
            SettingsControlView(key: .speed, context: context)
                .modifier(SettingsPinnable(block: .control(.speed), display: nil))
        }
    }

    private var border: BorderConfig {
        .from(settings: context.settings, isDark: false)
    }
}

private struct SettingsSlidePicture: View {
    let policy: MotionPolicy
    let border: BorderConfig
    let plays: Int
    @State private var position = 0.0

    private struct Trigger: Equatable {
        let feel: MotionFeel
        let speed: Double
        let plays: Int
    }

    var body: some View {
        SettingsSlideFrame(position: position, border: border, ready: SettingsPictureLibrary.preparation == nil)
            .onChange(of: Trigger(feel: policy.animationFeel, speed: policy.animationSpeed, plays: plays)) {
                guard policy.animationsEnabled else { return }
                let spring = policy.snapshot().scaled(.niriHorizontalViewMovement)
                let damping = 2 * spring.stiffness.squareRoot() * spring.dampingRatio
                withAnimation(.interpolatingSpring(stiffness: spring.stiffness, damping: damping)) {
                    position = position == 0 ? 1 : 0
                }
            }
    }
}

private struct SettingsSlideFrame: View, @MainActor Animatable {
    var position: Double
    let border: BorderConfig
    let ready: Bool

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        Canvas { context, size in
            context.drawBackdrop(ready ? .dusk : nil, in: CGRect(origin: .zero, size: size), radius: 0)
            let gap = size.width * 0.03
            let width = (size.width - 3 * gap) / 2.4
            for (index, artwork) in [SettingsDisplayPicture.Artwork.reader, .editor, .landscape, .editor].enumerated() {
                let frame = CGRect(
                    x: gap + (CGFloat(index) - position) * (width + gap), y: gap, width: width,
                    height: size.height - 2 * gap
                )
                guard frame.maxX > 0, frame.minX < size.width else { continue }
                if index == (position < 0.5 ? 0 : 1) { context.drawBorder(border, frame: frame, radius: 10) }
                context.drawWindow(frame, radius: 10, artwork: artwork, ready: ready)
            }
        }
        .accessibilityHidden(true)
    }
}

extension MotionFeel {
    var caption: String {
        switch self {
        case .gentle: "Slower, with a soft glide into place."
        case .balanced: "Smooth and steady."
        case .lively: "Balanced with a hint of spring."
        case .snappy: "Quick with a hint of spring."
        case .crisp: "Quickest, stops without spring."
        }
    }
}
