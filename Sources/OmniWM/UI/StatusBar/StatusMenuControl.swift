// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation
import SwiftUI

enum StatusMenuControlPreview: Equatable {
    case focusedWindow
    case workspaceBar
    case keepAwake
    case focusMouse
    case focusEdge
    case mouseToFocused
    case followMonitor
    case moveEdge
    case mouseWarp
    case hiddenMenuIcons
    case dimInactiveWindows
}

enum StatusMenuControl: String, CaseIterable, Identifiable {
    case bordersEnabled
    case workspaceBarEnabled
    case preventSleepEnabled
    case focusFollowsMouse
    case focusCrossesMonitorAtEdge
    case moveMouseToFocusedWindow
    case focusFollowsWindowToMonitor
    case moveCrossesMonitorAtEdge
    case mouseWarpEnabled
    case hiddenBarEnabled
    case inactiveDimmingEnabled

    var id: String {
        rawValue
    }

    var icon: String {
        switch self {
        case .bordersEnabled:
            "square.dashed"
        case .workspaceBarEnabled:
            "menubar.rectangle"
        case .preventSleepEnabled:
            "moon.zzz"
        case .focusFollowsMouse:
            "pointer.arrow.motionlines"
        case .focusCrossesMonitorAtEdge:
            "display.2"
        case .moveMouseToFocusedWindow:
            "arrow.up.left.and.down.right.magnifyingglass"
        case .focusFollowsWindowToMonitor:
            "arrow.right.square"
        case .moveCrossesMonitorAtEdge:
            "interface.window.on.rectangle"
        case .mouseWarpEnabled:
            "arrow.left.arrow.right"
        case .hiddenBarEnabled:
            "eye.slash"
        case .inactiveDimmingEnabled:
            "sun.min"
        }
    }

    var label: String {
        switch self {
        case .bordersEnabled:
            "Borders"
        case .workspaceBarEnabled:
            "Workspace Bar"
        case .preventSleepEnabled:
            "Keep Awake"
        case .focusFollowsMouse:
            "Focus Mouse"
        case .focusCrossesMonitorAtEdge:
            "Focus Edge"
        case .moveMouseToFocusedWindow:
            "Mouse to Focused"
        case .focusFollowsWindowToMonitor:
            "Follow Monitor"
        case .moveCrossesMonitorAtEdge:
            "Move Edge"
        case .mouseWarpEnabled:
            "Mouse Warp"
        case .hiddenBarEnabled:
            "Hide Menu Icons"
        case .inactiveDimmingEnabled:
            "Dim Inactive"
        }
    }

    var accessibilityName: String {
        switch self {
        case .bordersEnabled:
            "Window Borders"
        case .workspaceBarEnabled:
            "Workspace Bar"
        case .preventSleepEnabled:
            "Keep Awake"
        case .focusFollowsMouse:
            "Focus Follows Mouse"
        case .focusCrossesMonitorAtEdge:
            "Focus Across Monitor at Edge"
        case .moveMouseToFocusedWindow:
            "Mouse to Focused"
        case .focusFollowsWindowToMonitor:
            "Follow Window to Monitor"
        case .moveCrossesMonitorAtEdge:
            "Move Window Across Monitor at Edge"
        case .mouseWarpEnabled:
            "Mouse Warp"
        case .hiddenBarEnabled:
            "Hide Menu Bar Icons"
        case .inactiveDimmingEnabled:
            "Dim Inactive Windows"
        }
    }

    var explanation: String {
        explanationResource
    }

    private var explanationResource: String {
        switch self {
        case .bordersEnabled:
            "Shows a colored outline around the currently focused managed window. Customize its appearance in Settings."
        case .workspaceBarEnabled:
            "Shows workspaces and their windows in a clickable bar on each display. Per-display overrides can change an individual bar."
        case .preventSleepEnabled:
            "Prevents idle display sleep while your user session is active. Manual sleep and closing the laptop lid still work."
        case .focusFollowsMouse:
            "Focuses a managed window when the pointer enters it—no click needed. Choose whether OmniWM explicitly raises it in Settings, or hold Focus Lock to cross windows without changing focus."
        case .focusCrossesMonitorAtEdge:
            "At the last window in any direction, Focus continues left, right, up, or down onto the display beside it, on your desk or your Custom Map."
        case .moveMouseToFocusedWindow:
            "Moves the pointer into a window after OmniWM navigation changes focus. It stays put if already inside or the pointer caused the focus."
        case .focusFollowsWindowToMonitor:
            "After moving a window or column to another workspace, switches there and keeps it focused. When off, you stay in the source workspace."
        case .moveCrossesMonitorAtEdge:
            "At a workspace edge, Move Window sends the focused window left, right, up, or down to the next display and follows it."
        case .mouseWarpEnabled:
            "Moves the pointer between displays the way they stand on your desk or your Custom Map. It stays on while OmniWM arranges your displays."
        case .hiddenBarEnabled:
            "Hides the menu-bar items selected in Settings. Right-click or Option-click OmniWM’s icon to reveal the hidden-icons bar."
        case .inactiveDimmingEnabled:
            "Dims every managed window except the focused one. Choose the direction, strength and excluded displays in Settings."
        }
    }

    var preview: StatusMenuControlPreview {
        switch self {
        case .bordersEnabled:
            .focusedWindow
        case .workspaceBarEnabled:
            .workspaceBar
        case .preventSleepEnabled:
            .keepAwake
        case .focusFollowsMouse:
            .focusMouse
        case .focusCrossesMonitorAtEdge:
            .focusEdge
        case .moveMouseToFocusedWindow:
            .mouseToFocused
        case .focusFollowsWindowToMonitor:
            .followMonitor
        case .moveCrossesMonitorAtEdge:
            .moveEdge
        case .mouseWarpEnabled:
            .mouseWarp
        case .hiddenBarEnabled:
            .hiddenMenuIcons
        case .inactiveDimmingEnabled:
            .dimInactiveWindows
        }
    }
}

struct ToggleTileSpec: Identifiable {
    let control: StatusMenuControl
    let isOn: Binding<Bool>
    var isHeldOn = false

    var id: String {
        control.id
    }
}
