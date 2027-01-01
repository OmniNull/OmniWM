// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let bar = barPlace.merging(barLook) { first, _ in first }

    private static let barPlace: [Self: Info] = [
        .barOn: Info(
            title: "Show the bar", short: "Bar", icon: "menubar.rectangle", undo: "Bar",
            anchors: ["Enable Workspace Bar", "Workspace Bar"], words: ["omnishell", "workspace bar"],
            section: .styles, tint: .blue
        ),
        .barPosition: Info(
            title: "Position", short: "Bar position", icon: "rectangle.topthird.inset.filled", undo: "Bar Position",
            anchors: ["Position", "Position & Level"], words: ["edge", "top", "bottom", "left", "right", "side"],
            section: .styles, tint: .mint
        ),
        .barFullWidth: Info(
            title: "Full width", short: "Full-width bar", icon: "arrow.left.and.right", undo: "Bar Width",
            anchors: ["Full Width"], words: ["span", "whole edge"],
            caption: "Each group of widgets sits at its own end or in the middle.", section: .styles, tint: .mint
        ),
        .barOverDock: Info(
            title: "Run on past a Dock at the side", short: "Bar past the Dock", icon: "dock.rectangle",
            undo: "Bar Width", anchors: ["Ignore Side Dock"],
            caption: "Counts for a full-width bar below the menu bar or at the bottom.", section: .styles, tint: .mint
        ),
        .barThickness: Info(
            title: "Thickness", short: "Bar thickness", icon: "arrow.up.and.down", undo: "Bar Thickness",
            anchors: ["Bar Thickness"], words: ["height", "size"], section: .styles, tint: .mint
        ),
        .barReserve: Info(
            title: "Keep windows clear of the bar", short: "Windows clear of bar",
            icon: "rectangle.bottomhalf.inset.filled", undo: "Bar Space",
            anchors: ["Reserve Space for Workspace Bar", "Screen Placement"], words: ["reserve", "overlap"],
            section: .styles, tint: .mint
        ),
        .barLevel: Info(
            title: "Level", short: "Bar level", icon: "square.3.layers.3d", undo: "Bar Level",
            anchors: ["Window Level"], words: ["above", "on top", "z-order"],
            caption: "Normal and Floating let the macOS menu bar take clicks while it shows. The higher ones keep the bar on top.",
            section: .styles, tint: .mint
        ),
        .barOffsetX: Info(
            title: "Shift sideways", short: "Bar shift sideways", icon: "arrow.left.and.right.square",
            undo: "Bar Offset", anchors: ["X Offset", "Advanced Positioning"], words: ["offset"], section: .styles,
            tint: .mint
        ),
        .barOffsetY: Info(
            title: "Shift up or down", short: "Bar shift up or down", icon: "arrow.up.and.down.square",
            undo: "Bar Offset", anchors: ["Y Offset"], words: ["offset"], section: .styles, tint: .mint
        ),
        .barNotch: Info(
            title: "Around the notch", short: "Bar and notch", icon: "macbook", undo: "Notch",
            anchors: ["Notch Mode"], caption: "Counts at the top edge of a display with a notch.", section: .styles,
            tint: .mint
        ),
        .barNotchZone: Info(
            title: "Width for the workspace you’re in", short: "Width at the notch", icon: "arrow.left.and.right",
            undo: "Notch", anchors: ["Active Zone Width"], caption: "When the bar is split by the notch.",
            section: .styles, tint: .mint
        ),
        .barNotchFill: Info(
            title: "Width left of the notch", icon: "arrow.left.to.line", undo: "Notch",
            anchors: ["Fill Width", "Fill Width Override"], caption: "0 fits it by itself.", section: .styles,
            tint: .mint
        ),
        .barAutoHide: Info(
            title: "Hide the bar until you need it", short: "Hide the bar", icon: "eye.slash", undo: "Hiding",
            anchors: ["Automatically hide and show the workspace bar", "Workspace Bar Behavior"],
            words: ["auto-hide", "autohide", "automatically hide"], section: .styles, tint: .purple
        ),
        .barEdge: Info(
            title: "Show it at the screen edge", short: "Bar at the screen edge", icon: "cursorarrow.motionlines",
            undo: "Hiding", anchors: ["Reveal at Screen Edge"], words: ["reveal"], section: .styles, tint: .purple
        ),
        .barShowDelay: Info(
            title: "Wait before showing", short: "Bar: wait to show", icon: "timer", undo: "Hiding",
            anchors: ["Auto-Hide Reveal Delay"], words: ["delay"], section: .styles, tint: .purple
        ),
        .barHideDelay: Info(
            title: "Wait before hiding", short: "Bar: wait to hide", icon: "timer", undo: "Hiding",
            anchors: ["Auto-Hide Hide Delay"], words: ["delay"], section: .styles, tint: .purple
        ),
        .barHold: Info(
            title: "Show it while holding", short: "Hold to show the bar", icon: "option", undo: "Hiding",
            anchors: ["Reveal on Modifier Hold"], words: ["modifier", "key"], section: .styles, tint: .purple
        ),
        .barHoldDelay: Info(
            title: "Hold for", short: "Bar: hold for", icon: "timer", undo: "Hiding", anchors: ["Reveal Hold Delay"],
            words: ["delay"], section: .styles, tint: .purple
        ),
        .barFullScreen: Info(
            title: "Hide it in full screen", short: "No bar in full screen",
            icon: "arrow.up.left.and.arrow.down.right", undo: "Hiding", anchors: ["Hide in Native Fullscreen"],
            section: .styles, tint: .purple
        )
    ]

    private static let barLook: [Self: Info] = [
        .barBackground: Info(
            title: "Background", short: "Bar background", icon: "rectangle.fill", undo: "Bar Background",
            anchors: ["Transparent Background", "Solid Black Background", "Appearance"],
            words: ["transparent", "clear", "black"], section: .styles, tint: .orange
        ),
        .barOpacity: Info(
            title: "Background strength", short: "Bar background strength", icon: "circle.lefthalf.filled",
            undo: "Bar Background", anchors: ["Background Opacity"], words: ["opacity", "transparency"],
            section: .styles, tint: .orange
        ),
        .barItemBoxes: Info(
            title: "Boxes behind the items", short: "Boxes on the bar", icon: "capsule", undo: "Boxes",
            anchors: ["Show Item Backgrounds"], section: .styles, tint: .orange
        ),
        .barHighlights: Info(
            title: "Highlight where you are", short: "Highlight on the bar", icon: "sparkle", undo: "Highlight",
            anchors: ["Show Accent Highlights"], words: ["accent", "glow", "outline"], section: .styles, tint: .orange
        ),
        .barOtherIcons: Info(
            title: "Icons you’re not in", short: "Other icons on the bar", icon: "app.dashed", undo: "Icon Strength",
            anchors: ["Inactive Icon Opacity"], words: ["opacity", "dim"], section: .styles, tint: .orange
        ),
        .barAccent: Info(
            title: "Accent color", short: "Bar accent color", icon: "paintpalette", undo: "Bar Color",
            anchors: ["Accent Color", "Custom Accent Color"], section: .styles, tint: .orange
        ),
        .barText: Info(
            title: "Text color", short: "Bar text color", icon: "textformat", undo: "Bar Color",
            anchors: ["Text Color", "Custom Text Color"], section: .styles, tint: .orange
        ),
        .barLabels: Info(
            title: "Workspace names", short: "Names on the bar", icon: "textformat.abc", undo: "Names",
            anchors: ["Show Workspace Labels"], words: ["label"], section: .styles, tint: .pink
        ),
        .barHideEmpty: Info(
            title: "Hide empty workspaces", short: "Hide empty workspaces", icon: "rectangle.dashed",
            undo: "Workspaces",
            anchors: ["Hide Empty Workspaces"], section: .styles, tint: .pink
        ),
        .barFloating: Info(
            title: "Floating windows", short: "Floating windows on bar", icon: "macwindow.on.rectangle",
            undo: "Floating Windows", anchors: ["Show Floating Windows"], section: .styles, tint: .pink
        ),
        .barGroupApps: Info(
            title: "One icon per app", short: "One icon per app", icon: "square.stack", undo: "Icons",
            anchors: ["Deduplicate App Icons"], words: ["group", "duplicates"],
            caption: "A number shows how many windows it has. Scratchpads always do this.", section: .styles,
            tint: .pink
        ),
        .barPreviews: Info(
            title: "Preview windows under the pointer", short: "Previews on the bar",
            icon: "rectangle.inset.filled.and.cursorarrow",
            undo: "Previews", anchors: ["Window Hover Previews"], words: ["hover", "thumbnail"], section: .styles,
            tint: .pink
        ),
        .barBadges: Info(
            title: "Notification badges", short: "Badges on the bar", icon: "app.badge", undo: "Badges",
            anchors: ["Notification Badges"], section: .styles, tint: .pink
        ),
        .barBadgeTime: Info(
            title: "Look for new ones every", short: "Badge check", icon: "timer", undo: "Badges",
            anchors: ["Refresh Interval"], words: ["badge"], section: .styles, tint: .pink
        ),
        .barStats: Info(
            title: "System stats button", short: "Stats button", icon: "gauge.with.dots.needle.50percent",
            undo: "Stats Button", anchors: ["System Stats Button"], words: ["cpu", "memory"], section: .styles,
            tint: .pink
        ),
        .islandOn: Info(
            title: "Show the island", short: "Island", icon: "capsule.fill", undo: "Island",
            anchors: ["Show Dynamic Island"], words: ["dynamic island", "notch"], section: .styles, tint: .coral
        )
    ]
}
