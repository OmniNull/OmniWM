// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension LayoutType {
    var localizedDisplayName: String {
        switch self {
        case .defaultLayout: "Default"
        case .niri: "Niri (Scrolling)"
        case .dwindle: "Dwindle (BSP)"
        }
    }
}

extension WindowRuleLayoutAction {
    var localizedDisplayName: String {
        switch self {
        case .auto: "Automatic"
        case .tile: "Tile"
        case .float: "Float"
        }
    }
}

extension SingleWindowFit.Mode {
    var localizedDisplayName: String {
        switch self {
        case .fill: "Full Screen"
        case .custom: "Custom (W:H)"
        case .containerPrimarySpan: "Container Primary Span"
        case .percentage: "Percentage"
        }
    }
}

extension CenterFocusedColumn {
    var localizedDisplayName: String {
        switch self {
        case .never: "Never"
        case .always: "Always"
        case .onOverflow: "On Overflow"
        }
    }
}

extension DwindleGroupDrag {
    var localizedDisplayName: String {
        switch self {
        case .group: "Move Whole Group"
        case .window: "Move Dragged Window"
        }
    }
}

extension TrackpadScrollStyle {
    var localizedDisplayName: String {
        switch self {
        case .snap: "Snap to Columns"
        case .momentum: "Momentum"
        }
    }
}

extension ScrollModifierKey {
    var localizedDisplayName: String {
        switch self {
        case .optionShift: "Option+Shift (⌥⇧)"
        case .controlShift: "Control+Shift (⌃⇧)"
        case .commandShift: "Command+Shift (⌘⇧)"
        case .controlOptionShift: "Control+Option+Shift (⌃⌥⇧)"
        case .optionCommandShift: "Option+Command+Shift (⌥⌘⇧)"
        case .controlCommandShift: "Control+Command+Shift (⌃⌘⇧)"
        case .controlOptionCommandShift: "Control+Option+Command+Shift (⌃⌥⌘⇧)"
        }
    }
}

extension QuakeTerminalPosition {
    var localizedDisplayName: String {
        switch self {
        case .top: "Top"
        case .bottom: "Bottom"
        case .left: "Left"
        case .right: "Right"
        case .center: "Center"
        }
    }
}

extension QuakeTerminalMonitorMode {
    var localizedDisplayName: String {
        switch self {
        case .mouseCursor: "Mouse Cursor's Monitor"
        case .focusedWindow: "Focused Window's Monitor"
        case .mainMonitor: "Main Monitor"
        }
    }
}

extension QuakeTerminalBackgroundEffect {
    var localizedDisplayName: String {
        switch self {
        case .standardBlur: "Standard Blur"
        case .glassRegular: "Regular Glass"
        case .glassClear: "Clear Glass"
        }
    }
}

extension FocusLockModifier {
    var localizedDisplayName: String {
        displayName
    }
}

extension ModifierChord {
    var localizedDisplayName: String {
        displayName
    }
}
