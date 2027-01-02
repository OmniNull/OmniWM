// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let looks = movement.merging(border) { first, _ in first }

    private static let movement: [Self: Info] = [
        .animations: Info(
            title: "Animations", icon: "waveform.path", undo: "Animations", anchors: ["Enable Animations", "Motion"],
            caption: "Off moves everything at once.", section: .appearance, tab: "app", tint: .purple
        ),
        .feel: Info(
            title: "Feel", icon: "hand.draw", undo: "Feel", anchors: ["Feel"],
            words: ["general.animationFeel", "spring"] + MotionFeel.allCases.map(\.rawValue), section: .appearance,
            tab: "app",
            tint: .purple
        ),
        .speed: Info(
            title: "Speed", icon: "gauge.with.dots.needle.67percent", undo: "Speed", anchors: ["Speed"],
            words: ["Tiling Animation Speed", "general.animationSpeed"],
            caption: "For windows, workspaces, widgets, popouts and drawers.", section: .appearance, tab: "app",
            tint: .purple
        ),
        .slidePictures: Info(
            title: "Show pictures while columns slide", short: "Pictures while sliding",
            icon: "photo.on.rectangle.angled",
            undo: "Pictures", anchors: ["Pictures While Sliding"],
            words: ["niri.picturesWhileSliding", "Screen Recording"],
            caption: "Windows, gaps and borders stay together even when an app is slow. Videos stutter until they stop. Needs Screen Recording.",
            section: .appearance, tab: "app", tint: .blue
        ),
        .slideWorkspaces: Info(
            title: "Slide to the next workspace", short: "Slide workspaces", icon: "rectangle.on.rectangle.angled",
            undo: "Sliding", anchors: ["Slide Workspace Switches"], words: ["swipe", "Screen Recording"],
            caption: "Shortcuts, the palette and omniwmctl switch like a trackpad swipe. Needs Screen Recording.",
            section: .appearance, tab: "app", tint: .mint
        ),
        .slideDirection: Info(
            title: "Direction", short: "Slide direction", icon: "arrow.left.arrow.right", undo: "Direction",
            anchors: ["Slide Direction"], caption: "Trackpad swipes always follow your fingers.", section: .appearance,
            tab: "app",
            tint: .mint
        ),
        .tabRails: Info(
            title: "Tabs of stacked windows", short: "Tabs", icon: "sidebar.left", undo: "Tabs", anchors: ["Tab Rails"],
            words: ["group", "stack"], section: .appearance, tab: "app", tint: .orange
        ),
        .tabRailPosition: Info(
            title: "Place of the tabs", short: "Place of tabs", icon: "rectangle.topthird.inset.filled", undo: "Tabs",
            anchors: ["Tab Rail Position"],
            caption: "On top, each window gets a tab with its icon and title, always above the windows.",
            section: .appearance, tab: "app",
            tint: .orange
        ),
        .tabRailIcons: Info(
            title: "App icons in the tabs", icon: "app.badge", undo: "Tabs", anchors: ["Show app icons in tab rails"],
            section: .appearance, tab: "app", tint: .orange
        )
    ]

    private static let border: [Self: Info] = [
        .borderOn: Info(
            title: "Border", icon: "rectangle", undo: "Border", anchors: ["Enable Borders", "Window Borders"],
            words: ["outline", "frame"], section: .appearance, tab: "borders", tint: .pink
        ),
        .borderWidth: Info(
            title: "Width", short: "Border width", icon: "lineweight", undo: "Border Width", anchors: ["Border Width"],
            words: ["thickness"], section: .appearance, tab: "borders", tint: .pink
        ),
        .borderStyle: Info(
            title: "Style", short: "Border style", icon: "circle.lefthalf.filled.righthalf.striped.horizontal",
            undo: "Border Style", anchors: ["Gradient Border"], words: ["gradient", "one color"], section: .appearance,
            tab: "borders",
            tint: .pink
        ),
        .borderColor: Info(
            title: "Color", short: "Border color", icon: "paintpalette", undo: "Color", anchors: ["Border Color"],
            words: ["dark mode border color"], section: .appearance, tab: "borders", tint: .pink
        ),
        .borderGradient: Info(
            title: "Colors", short: "Border colors", icon: "paintpalette", undo: "Colors",
            anchors: ["Gradient Start", "Gradient End"], words: ["dark mode gradient"], section: .appearance,
            tab: "borders",
            tint: .pink
        ),
        .borderDirection: Info(
            title: "Gradient direction", icon: "arrow.down.right", undo: "Gradient",
            anchors: ["Gradient Direction"], section: .appearance, tab: "borders", tint: .pink
        ),
        .borderAbove: Info(
            title: "Draw it above the windows", short: "Border above windows", icon: "square.3.layers.3d.top.filled",
            undo: "Border", anchors: ["Draw Border Above Windows"], words: ["shadow", "webex"],
            caption: "Keeps shadows from dimming it. Webex may switch to its floating mini window.",
            section: .appearance, tab: "borders",
            tint: .pink
        ),
        .borderFade: Info(
            title: "Fade in after a workspace switch", short: "Fade in", icon: "circle.dotted", undo: "Fading",
            anchors: ["Fade In Focus Border"], section: .appearance, tab: "borders", tint: .pink
        ),
        .borderFadeTime: Info(
            title: "Takes", short: "Fade time", icon: "timer", undo: "Fading", anchors: ["Fade Duration"],
            section: .appearance, tab: "borders", tint: .pink
        ),
        .floatingColor: Info(
            title: "Color", short: "Floating border color", icon: "macwindow.on.rectangle", undo: "Floating Color",
            anchors: ["Floating Window Border Color", "Dark Mode Floating Window Border Color"], section: .appearance,
            tab: "borders",
            tint: .mint
        ),
        .inactiveBorderOn: Info(
            title: "Border the other windows", short: "Inactive borders", icon: "rectangle.dashed",
            undo: "Inactive Borders", anchors: ["Inactive Window Borders"], words: ["inactive", "unfocused"],
            section: .appearance, tab: "borders", tint: .blue
        ),
        .inactiveBorderColor: Info(
            title: "Color", short: "Inactive border color", icon: "paintpalette", undo: "Inactive Color",
            anchors: ["Inactive Border Color", "Dark Mode Inactive Border Color"], section: .appearance,
            tab: "borders", tint: .blue
        ),
        .glowOn: Info(
            title: "Glow", icon: "sun.max", undo: "Glow", anchors: ["Glow"], words: ["light", "shine"],
            section: .appearance, tab: "borders",
            tint: .yellow
        ),
        .glowRadius: Info(
            title: "Reaches", short: "Glow size", icon: "circle.dashed", undo: "Glow", anchors: ["Glow Radius"],
            section: .appearance, tab: "borders", tint: .yellow
        ),
        .glowStrength: Info(
            title: "Strength", short: "Glow strength", icon: "sun.min", undo: "Glow", anchors: ["Glow Opacity"],
            section: .appearance, tab: "borders", tint: .yellow
        ),
        .glowColor: Info(
            title: "Color", short: "Glow color", icon: "paintpalette", undo: "Glow Color", anchors: ["Glow Color"],
            words: ["dark mode glow color"], section: .appearance, tab: "borders", tint: .yellow
        ),
        .dimOn: Info(
            title: "Dim the other windows", short: "Dim other windows", icon: "circle.lefthalf.filled", undo: "Dimming",
            anchors: ["Dim Inactive Windows"], words: ["inactive", "brightness"], section: .appearance, tab: "borders",
            tint: .purple
        ),
        .dimDirection: Info(
            title: "They get", short: "Dim toward", icon: "circle.righthalf.filled", undo: "Dimming",
            anchors: ["Dim Toward"], section: .appearance, tab: "borders", tint: .purple
        ),
        .dimStrength: Info(
            title: "By", short: "Dim strength", icon: "slider.horizontal.3", undo: "Dimming", anchors: ["Strength"],
            section: .appearance, tab: "borders", tint: .purple
        )
    ]
}
