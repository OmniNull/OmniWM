// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension SettingsSearchIndex {
    static let settings: [SettingsSearchEntry] = [
        setting("Saved Entries", section: .launcher),
        setting("App Folders", section: .launcher, anchor: "launcher-discovery"),
        setting("Extra CLI Folders", section: .launcher, anchor: "launcher-discovery"),
        setting("Custom Shell Executable", section: .launcher, anchor: "launcher-discovery"),
        setting("Execution Defaults", section: .launcher, anchor: "launcher-execution"),
        setting("Shell", section: .launcher, anchor: "launcher-execution"),
        setting("Terminal", section: .launcher, anchor: "launcher-execution"),
        setting(
            "Show Results on Open",
            section: .commandPalette,
            anchor: "Show Results on Open",
            field: .commandPaletteOpenExpanded
        ),
        setting(
            "Enable Unified Search",
            section: .commandPalette,
            anchor: "Enable Unified Search",
            field: .commandPaletteUnifiedSearch
        ),
        setting("Searched Modes", section: .commandPalette),
        setting("Clear Pick History", section: .commandPalette),
        setting("Startup", section: .general, anchor: "Startup"),
        setting("Start at Login", section: .general, anchor: "Start at Login"),
        setting("Open Login Items Settings...", section: .general, anchor: "Open Login Items Settings..."),
        setting("Settings Window", section: .general, anchor: "Settings Window"),
        setting("Tile Settings Window", section: .general, anchor: "Tile Settings Window"),
        setting("Updates", section: .general, anchor: "Updates"),
        setting("Check for Updates Automatically", section: .general, anchor: "Check for Updates Automatically"),
        setting("Check for Updates...", section: .general, anchor: "Check for Updates..."),
        setting("Appearance", section: .appearance, tab: "app", anchor: "Appearance"),
        setting("Tab Rails", section: .appearance, tab: "app", anchor: "Tab Rails"),
        setting("Tab Rail Position", section: .appearance, tab: "app", anchor: "Tab Rail Position"),
        setting("Show app icons in tab rails", section: .appearance, tab: "app", anchor: "Show app icons in tab rails"),
        setting("Enable Animations", section: .appearance, tab: "app", anchor: "Enable Animations"),
        setting("Slide Workspace Switches", section: .appearance, tab: "app", anchor: "Slide Workspace Switches"),
        setting("Slide Direction", section: .appearance, tab: "app", anchor: "Slide Direction"),
        setting("Tiling Animation Speed", section: .appearance, tab: "app", anchor: "Tiling Animation Speed"),
        setting("Window Borders", section: .appearance, tab: "borders", anchor: "Window Borders"),
        setting("Enable Borders", section: .appearance, tab: "borders", anchor: "Enable Borders"),
        setting("Border Width", section: .appearance, tab: "borders", anchor: "Border Width"),
        setting("Border Color", section: .appearance, tab: "borders", anchor: "Border Color"),
        setting(
            "Draw Border Above Windows",
            section: .appearance,
            tab: "borders",
            anchor: "Draw Border Above Windows"
        ),
        setting(
            "Floating Window Border Color",
            section: .appearance,
            tab: "borders",
            anchor: "Floating Window Border Color"
        ),
        setting(
            "Dark Mode Floating Window Border Color",
            section: .appearance,
            tab: "borders",
            anchor: "Dark Mode Floating Window Border Color"
        ),
        setting("Gradient Border", section: .appearance, tab: "borders", anchor: "Gradient Border"),
        setting("Gradient Direction", section: .appearance, tab: "borders", anchor: "Gradient Direction"),
        setting("Gradient Start", section: .appearance, tab: "borders", anchor: "Gradient Start"),
        setting("Gradient End", section: .appearance, tab: "borders", anchor: "Gradient End"),
        setting("Glow", section: .appearance, tab: "borders", anchor: "Glow"),
        setting("Glow Radius", section: .appearance, tab: "borders", anchor: "Glow Radius"),
        setting("Glow Opacity", section: .appearance, tab: "borders", anchor: "Glow Opacity"),
        setting("Fade In Focus Border", section: .appearance, tab: "borders", anchor: "Fade In Focus Border"),
        setting("Dim Inactive Windows", section: .appearance, tab: "borders", anchor: "Dim Inactive Windows"),
        setting("Dim Toward", section: .appearance, tab: "borders", anchor: "Dim Toward"),
        setting("Strength", section: .appearance, tab: "borders", anchor: "Strength"),
        setting("Fade Duration", section: .appearance, tab: "borders", anchor: "Fade In Focus Border"),
        setting("About", section: .appearance, tab: "borders", anchor: "About"),
        setting("Reset", section: .appearance, tab: "borders", anchor: "Reset"),
        setting("Customize", section: .appearance, tab: "borders", anchor: "Customize"),
        setting("Status Bar", section: .menuBar, tab: "status", anchor: "Status Bar"),
        setting("Show OmniWM in Menu Bar", section: .menuBar, tab: "status", anchor: "Show OmniWM in Menu Bar"),
        setting("Show Workspace", section: .menuBar, tab: "status", anchor: "Show Workspace"),
        setting("Workspace Pills", section: .menuBar, tab: "status", anchor: "Workspace Pills"),
        setting("Show All Displays", section: .menuBar, tab: "status", anchor: "Show All Displays"),
        setting("Show Workspace State Badges", section: .menuBar, tab: "status", anchor: "Show Workspace State Badges"),
        setting("Show Layout", section: .menuBar, tab: "status", anchor: "Show Layout"),
        setting("Use Workspace Number", section: .menuBar, tab: "status", anchor: "Use Workspace Number"),
        setting("Show Focused App", section: .menuBar, tab: "status", anchor: "Show Focused App"),
        setting("Show Menu Bar Icon", section: .menuBar, tab: "status", anchor: "Show Menu Bar Icon"),
        setting("Hidden Bar", section: .menuBar, tab: "hidden", anchor: "Hidden Bar"),
        setting("Reset to Style Defaults", section: .menuBar, tab: "hidden", anchor: "Hidden Bar"),
        setting("Enable Hidden Bar", section: .menuBar, tab: "hidden", anchor: "Enable Hidden Bar"),
        setting(
            "Open Full Disk Access Settings",
            section: .menuBar,
            tab: "hidden",
            anchor: "Open Full Disk Access Settings"
        ),
        setting("Apps to Hide", section: .menuBar, tab: "hidden", anchor: "Apps to Hide"),
        setting("Hidden Icons Bar", section: .menuBar, tab: "hidden", anchor: "Hidden Icons Bar"),
        setting("Rehide Delay", section: .menuBar, tab: "hidden", anchor: "Rehide Delay"),
        setting("Status Menu", section: .menuBar, tab: "statusMenu", anchor: "Show Controls"),
        setting("Show Controls", section: .menuBar, tab: "statusMenu", anchor: "Show Controls"),
        setting("Show Control Help", section: .menuBar, tab: "statusMenu", anchor: "Show Control Help"),
        setting("Show OmniWM Items", section: .menuBar, tab: "statusMenu", anchor: "Show OmniWM Items"),
        setting("Controls Grid", section: .menuBar, tab: "statusMenu", anchor: "Show Controls"),
        setting("Status Menu Items", section: .menuBar, tab: "statusMenu", anchor: "Show OmniWM Items"),
        setting("Window spacing", section: .layouts, tab: "spacing", anchor: "Layout"),
        setting(
            "Inner gap",
            section: .layouts,
            tab: "spacing",
            anchor: "Inner Gaps",
            field: .gapsSize,
            aliases: ["Inner Gaps"]
        ),
        setting("Outer margins", section: .layouts, tab: "spacing", anchor: "Outer Margins", field: .gapsOuter),
        setting("Left", section: .layouts, tab: "spacing", anchor: "Left", field: .gapsOuterLeft),
        setting("Right", section: .layouts, tab: "spacing", anchor: "Right", field: .gapsOuterRight),
        setting("Top", section: .layouts, tab: "spacing", anchor: "Top", field: .gapsOuterTop),
        setting("Bottom", section: .layouts, tab: "spacing", anchor: "Bottom", field: .gapsOuterBottom),
        setting(
            "Keep margins in OmniWM Full Screen", section: .layouts, tab: "spacing",
            anchor: "Keep Outer Margins in Full Screen", field: .gapsFullscreenUsesOuterGaps,
            aliases: ["Keep Outer Margins in Full Screen", "fullscreen"]
        ),
        setting("Niri Layout", section: .layouts, tab: "niri", anchor: "Niri Layout"),
        setting("Visible Containers", section: .layouts, tab: "niri", anchor: "Visible Containers"),
        setting("Infinite Loop Navigation", section: .layouts, tab: "niri", anchor: "Infinite Loop Navigation"),
        setting("Center Focused Column", section: .layouts, tab: "niri", anchor: "Center Focused Column"),
        setting("Always Center Single Column", section: .layouts, tab: "niri", anchor: "Always Center Single Column"),
        setting(
            "Show Previews at Shared Display Edges",
            section: .layouts,
            tab: "niri",
            anchor: "Show Previews at Shared Display Edges"
        ),
        setting("Keep Strip Ends on Screen", section: .layouts, tab: "niri", anchor: "Keep Strip Ends on Screen"),
        setting("Kept Sizes", section: .layouts, tab: "niri", anchor: "Kept Sizes"),
        setting("Keep Existing Window Sizes", section: .layouts, tab: "niri", anchor: "Keep Existing Window Sizes"),
        setting(
            "Keep Size When Pulling Out or Gathering", section: .layouts, tab: "niri",
            anchor: "Keep Size When Pulling Out or Gathering"
        ),
        setting(
            "Keep Sizes When Moving a Workspace to Another Display", section: .layouts, tab: "niri",
            anchor: "Keep Sizes When Moving a Workspace to Another Display"
        ),
        setting(
            "Keep Sizes When Layout Settings Change", section: .layouts, tab: "niri",
            anchor: "Keep Sizes When Layout Settings Change"
        ),
        setting(
            "Focus Clicked Windows Without Scrolling", section: .layouts, tab: "niri",
            anchor: "Focus Clicked Windows Without Scrolling"
        ),
        setting("Allow Overscroll", section: .layouts, tab: "niri", anchor: "Allow Overscroll"),
        setting("Overscroll Visible Strip", section: .layouts, tab: "niri", anchor: "Overscroll Visible Strip"),
        setting("Gaps at Screen Edges", section: .layouts, tab: "niri", anchor: "Gaps at Screen Edges"),
        setting(
            "Stack Moved Window Into Adjacent Column",
            section: .layouts,
            tab: "niri",
            anchor: "Stack Moved Window Into Adjacent Column"
        ),
        setting("Shrink Columns to Fit", section: .layouts, tab: "niri", anchor: "Shrink Columns to Fit"),
        setting(
            "Single Window", section: .layouts, tab: "niri", anchor: "niriSingleWindowFit",
            field: .niriSingleWindowFit, aliases: ["full screen", "fullscreen", "single window fit"]
        ),
        setting("Resize Increment", section: .layouts, tab: "niri", anchor: "Resize Increment"),
        setting("Peripheral Vision", section: .layouts, tab: "niri", anchor: "Peripheral Vision"),
        setting("Undo", section: .layouts, tab: "niri", anchor: "Undo"),
        setting("Redo", section: .layouts, tab: "niri", anchor: "Redo"),
        setting(
            "Default New Container Primary Span",
            section: .layouts,
            tab: "niri",
            anchor: "Default New Container Primary Span"
        ),
        setting("Span Mode", section: .layouts, tab: "niri", anchor: "Span Mode"),
        setting("Custom Span", section: .layouts, tab: "niri", anchor: "Custom Span"),
        setting(
            "Container Primary Span Presets",
            section: .layouts,
            tab: "niri",
            anchor: "Container Primary Span Presets"
        ),
        setting("Add Preset", section: .layouts, tab: "niri", anchor: "Add Preset"),
        setting("Reset Cycle Presets", section: .layouts, tab: "niri", anchor: "Reset Cycle Presets"),
        setting("Dwindle Layout", section: .layouts, tab: "dwindle", anchor: "Dwindle Layout"),
        setting("Smart Split", section: .layouts, tab: "dwindle", anchor: "Smart Split"),
        setting("Move to Root: Stable", section: .layouts, tab: "dwindle", anchor: "Move to Root: Stable"),
        setting("Resize Increment", section: .layouts, tab: "dwindle", anchor: "Resize Increment"),
        setting("Default Split Ratio", section: .layouts, tab: "dwindle", anchor: "Default Split Ratio"),
        setting("Split Width Multiplier", section: .layouts, tab: "dwindle", anchor: "Split Width Multiplier"),
        setting(
            "Single Window", section: .layouts, tab: "dwindle", anchor: "dwindleSingleWindowFit",
            field: .dwindleSingleWindowFit, aliases: ["full screen", "fullscreen", "single window fit"]
        ),
        setting("Use Global Gap Settings", section: .layouts, tab: "dwindle", anchor: "Use Global Gap Settings"),
        setting("Dwindle Gaps", section: .layouts, tab: "dwindle", anchor: "Dwindle Gaps"),
        setting("Inner Gap", section: .layouts, tab: "dwindle", anchor: "Dwindle Gaps"),
        setting("Default Layout", section: .workspaces, anchor: "Default Layout"),
        setting("Layout Algorithm", section: .workspaces, anchor: "Layout Algorithm"),
        setting("Wrap Around", section: .workspaces, anchor: "Wrap Around"),
        setting("Restore Windows of Reopened Apps", section: .workspaces, anchor: "Restore Windows of Reopened Apps"),
        setting(
            "Hide Scratchpad When I Focus Another Window",
            section: .workspaces,
            anchor: "Hide Scratchpad When I Focus Another Window"
        ),
        setting("Delete Workspace", section: .workspaces, anchor: "Delete Workspace"),
        setting("Cancel", section: .workspaces, anchor: "Cancel"),
        setting("Display Name (optional)", section: .workspaces, anchor: "Display Name (optional)"),
        setting("Layout", section: .workspaces, anchor: "Layout"),
        setting("Home Monitor", section: .workspaces, anchor: "Home Monitor"),
        setting("macOS Arrangement", section: .monitors, anchor: "macOS Arrangement"),
        setting("OmniWM Routing Arrangement", section: .monitors, anchor: "OmniWM Routing Arrangement"),
        setting("Arrangement", section: .monitors, anchor: "Arrangement"),
        setting(
            "Reset Custom Arrangement to macOS Layout",
            section: .monitors,
            anchor: "Reset Custom Arrangement to macOS Layout"
        ),
        setting("Cross-Monitor Behavior", section: .monitors, tab: "behavior", anchor: "Cross-Monitor Behavior"),
        setting(
            "Focus Across Monitor at Edge",
            section: .monitors,
            tab: "behavior",
            anchor: "Focus Across Monitor at Edge"
        ),
        setting(
            "Move Window Across Monitor at Edge",
            section: .monitors,
            tab: "behavior",
            anchor: "Move Window Across Monitor at Edge"
        ),
        setting("Follow Window to Monitor", section: .monitors, tab: "behavior", anchor: "Follow Window to Monitor"),
        setting(
            "Constrain Cursor to Arrangement",
            section: .monitors,
            tab: "behavior",
            anchor: "Constrain Cursor to Arrangement"
        ),
        setting("Line Up Displays", section: .monitors, tab: "behavior", anchor: "Line Up Displays"),
        setting("Monitor Orientation", section: .monitors, tab: "behavior", anchor: "Monitor Orientation"),
        setting("Orientation Override", section: .monitors, tab: "behavior", anchor: "Orientation Override"),
        setting("Reset to Auto", section: .monitors, tab: "behavior", anchor: "Reset to Auto"),
        setting("Overview", section: .overview, anchor: "Overview"),
        setting("Enable Overview", section: .overview, anchor: "Enable Overview"),
        setting("Layout", section: .overview, anchor: "Layout"),
        setting("Zoom", section: .overview, anchor: "Zoom"),
        setting("Input", section: .overview, anchor: "Input"),
        setting("Invert Scrolling Direction", section: .overview, anchor: "Invert Scrolling Direction"),
        setting("Mouse Wheel Speed", section: .overview, anchor: "Mouse Wheel Speed"),
        setting("Toggle Overview Mouse Button", section: .overview, anchor: "Toggle Overview Mouse Button"),
        setting("Appearance", section: .overview, anchor: "Appearance"),
        setting(
            "Selected Border Matches Focus Border",
            section: .overview,
            anchor: "Selected Border Matches Focus Border"
        ),
        setting("macOS Gestures", section: .mouseTrackpad, tab: "trackpad", anchor: "macOS Gestures"),
        setting("Open Trackpad Settings", section: .mouseTrackpad, tab: "trackpad", anchor: "Open Trackpad Settings"),
        setting("Mouse Move & Resize", section: .mouseTrackpad, tab: "mouse", anchor: "Mouse Move & Resize"),
        setting("Left-Drag Move Modifier", section: .mouseTrackpad, tab: "mouse", anchor: "Left-Drag Move Modifier"),
        setting(
            "Right-Drag Resize Modifier", section: .mouseTrackpad, tab: "mouse", anchor: "Right-Drag Resize Modifier"
        ),
        setting(
            "Dwindle Group Across Displays",
            section: .mouseTrackpad,
            tab: "mouse",
            anchor: "Dwindle Group Across Displays"
        ),
        setting("Focus Follows Mouse", section: .mouseTrackpad, tab: "mouse", anchor: "Focus Follows Mouse"),
        setting(
            "Enable Focus Follows Mouse",
            section: .mouseTrackpad,
            tab: "mouse",
            anchor: "Enable Focus Follows Mouse"
        ),
        setting(
            "Raise Window When Focus Follows Mouse",
            section: .mouseTrackpad,
            tab: "mouse",
            anchor: "Raise Window When Focus Follows Mouse"
        ),
        setting("Focus Lock Modifier", section: .mouseTrackpad, tab: "mouse", anchor: "Focus Lock Modifier"),
        setting(
            "Only Focus Fully Visible Niri Windows", section: .mouseTrackpad, tab: "mouse",
            anchor: "Only Focus Fully Visible Niri Windows"
        ),
        setting("Niri Edge Navigation", section: .mouseTrackpad, tab: "mouse", anchor: "Niri Edge Navigation"),
        setting("Edge navigation interval", section: .mouseTrackpad, tab: "mouse", anchor: "Edge navigation interval"),
        setting("Quake Terminal", section: .quakeTerminal, anchor: "Quake Terminal"),
        setting("Enable Quake Terminal", section: .quakeTerminal, anchor: "Enable Quake Terminal"),
        setting("Terminal", section: .quakeTerminal, anchor: "Terminal"),
        setting("Kitty Placement", section: .quakeTerminal, anchor: "Kitty Placement"),
        setting("Override Kitty Placement", section: .quakeTerminal, anchor: "Override Kitty Placement"),
        setting("Kitty Behavior", section: .quakeTerminal, anchor: "Kitty Behavior"),
        setting("Kitty Appearance", section: .quakeTerminal, anchor: "Kitty Appearance"),
        setting("Override Kitty Opacity", section: .quakeTerminal, anchor: "Override Kitty Opacity"),
        setting("foot Placement", section: .quakeTerminal, anchor: "foot Placement"),
        setting("Override foot Placement", section: .quakeTerminal, anchor: "Override foot Placement"),
        setting("foot Behavior", section: .quakeTerminal, anchor: "foot Behavior"),
        setting("foot Appearance", section: .quakeTerminal, anchor: "foot Appearance"),
        setting("Override foot Opacity", section: .quakeTerminal, anchor: "Override foot Opacity"),
        setting("Dim Screen", section: .quakeTerminal, anchor: "Dim Screen"),
        setting("Position & Size", section: .quakeTerminal, anchor: "Position & Size"),
        setting("Position", section: .quakeTerminal, anchor: "Position"),
        setting("Show On", section: .quakeTerminal, anchor: "Show On"),
        setting("Width", section: .quakeTerminal, anchor: "Width"),
        setting("Height", section: .quakeTerminal, anchor: "Height"),
        setting("Reset to Default Position", section: .quakeTerminal, anchor: "Reset to Default Position"),
        setting("Appearance", section: .quakeTerminal, anchor: "Appearance"),
        setting("Background Effect", section: .quakeTerminal, anchor: "Background Effect"),
        setting("Quake Background Opacity", section: .quakeTerminal, anchor: "Quake Background Opacity"),
        setting("Background Blur", section: .quakeTerminal, anchor: "Background Blur"),
        setting("Behavior", section: .quakeTerminal, anchor: "Behavior"),
        setting("Animation Duration", section: .quakeTerminal, anchor: "Animation Duration"),
        setting("Auto-hide on Focus Loss", section: .quakeTerminal, anchor: "Auto-hide on Focus Loss"),
        setting("About", section: .quakeTerminal, anchor: "About"),
        setting("Ghostty Theme", section: .appTheming),
        setting("kitty Theme", section: .appTheming),
        setting("Neovim Theme", section: .appTheming),
        setting("Terminal Colors", section: .appTheming),
        setting("Add Custom Template…", section: .appTheming),
        setting("Template Placeholders", section: .appTheming),
        setting("Controls", section: .hotkeys, anchor: "Controls"),
        setting("System Hyper Trigger", section: .hotkeys, anchor: "System Hyper Trigger"),
        setting("Request Permission", section: .hotkeys, anchor: "Request Permission"),
        setting(
            "Pause Palette Paste During Secure Input",
            section: .hotkeys,
            anchor: "Pause Palette Paste During Secure Input"
        ),
        setting(
            "Automatically Show Secure Input Explanation",
            section: .hotkeys,
            anchor: "Automatically Show Secure Input Explanation"
        ),
        setting("Reset to Defaults", section: .hotkeys, anchor: "Reset to Defaults"),
        setting("Shortcuts", section: .hotkeys, anchor: "Shortcuts"),
        setting("Command, shortcut, or scope", section: .hotkeys, anchor: "Command, shortcut, or scope"),
        setting("OK", section: .hotkeys, anchor: "OK"),
        setting("Reset Hotkeys", section: .hotkeys, anchor: "Reset Hotkeys"),
        setting("Cancel", section: .hotkeys, anchor: "Cancel"),
        setting("Copy File", section: .diagnostics),
        setting("Reveal", section: .diagnostics),
        setting("Private-API Capability", section: .diagnostics, anchor: "Private-API Capability"),
        setting("Run Private-API Probe", section: .diagnostics, anchor: "Run Private-API Probe"),
        setting("Record a Problem", section: .diagnostics, anchor: "Record a Problem"),
        setting("Start Recording", section: .diagnostics, anchor: "Start Recording"),
        setting("Stop & Save Recording", section: .diagnostics, anchor: "Stop & Save Recording"),
        setting("Measure Performance", section: .diagnostics, anchor: "Measure Performance"),
        setting("Start Performance Capture", section: .diagnostics, anchor: "Start Performance Capture"),
        setting("Stop & Save Performance Capture", section: .diagnostics, anchor: "Stop & Save Performance Capture")
    ]
}
