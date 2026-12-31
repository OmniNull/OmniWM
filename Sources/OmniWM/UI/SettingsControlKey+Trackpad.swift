// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let trackpad: [Self: Info] = [
        .scrollStyle: Info(
            title: "Comes to rest", short: "Trackpad scroll style", icon: "arrow.left.and.right", undo: "Scrolling",
            anchors: ["Trackpad scroll style"], section: .mouseTrackpad, tab: "trackpad", tint: .blue
        ),
        .scrollSpeed: Info(
            title: "Speed", short: "Trackpad scroll speed", icon: "gauge.with.dots.needle.67percent",
            undo: "Scrolling Speed", anchors: ["Scroll sensitivity"], section: .mouseTrackpad, tab: "trackpad",
            tint: .blue
        ),
        .wheelModifier: Info(
            title: "With a mouse wheel, hold", short: "Mouse wheel key", icon: "computermouse", undo: "Mouse Wheel",
            anchors: ["Mouse scroll modifier"], section: .mouseTrackpad, tab: "trackpad", tint: .blue
        ),
        .wheelSpeed: Info(
            title: "Mouse wheel speed", short: "Column wheel speed", icon: "computermouse.fill", undo: "Mouse Wheel",
            anchors: ["Mouse wheel sensitivity"], caption: "For smooth wheels. Scrolling inside apps stays as it is.",
            section: .mouseTrackpad, tab: "trackpad", tint: .blue
        ),
        .swipeSpeed: Info(
            title: "Speed", short: "Workspace swipe speed", icon: "gauge.with.dots.needle.67percent",
            undo: "Swipe Speed", anchors: ["Swipe sensitivity"], section: .mouseTrackpad, tab: "trackpad", tint: .mint
        ),
        .swipeEnds: Info(
            title: "At the last workspace", short: "Swipe at the ends", icon: "arrow.right.to.line", undo: "Swiping",
            anchors: ["At the ends"], section: .mouseTrackpad, tab: "trackpad", tint: .mint
        ),
        .moveSpeed: Info(
            title: "Speed", short: "Move speed", icon: "gauge.with.dots.needle.67percent", undo: "Move Speed",
            anchors: ["Move speed"], section: .mouseTrackpad, tab: "trackpad", tint: .purple
        ),
        .resizeSpeed: Info(
            title: "Speed", short: "Resize speed", icon: "gauge.with.dots.needle.67percent", undo: "Resize Speed",
            anchors: ["Resize speed"], section: .mouseTrackpad, tab: "trackpad", tint: .orange
        ),
        .naturalDirection: Info(
            title: "Windows follow your fingers", short: "Natural direction", icon: "hand.draw", undo: "Direction",
            anchors: ["Invert Direction (Natural)"], words: ["natural", "invert"],
            caption: "For scrolling columns and switching workspaces.", section: .mouseTrackpad, tab: "trackpad",
            tint: .coral
        )
    ]
}

extension SettingsControlContext {
    private func speed(
        _ path: ReferenceWritableKeyPath<GestureSettings, Double>, _ range: ClosedRange<Double>,
        field: SettingsFieldMark
    ) -> SettingsControlValue {
        .number(
            everywhere(settings.gestures, path, field: field), SettingsNumberRange(range: range, step: 0.1, unit: "×"),
            isActive: true
        )
    }

    func trackpad(_ key: SettingsControlKey) -> SettingsControlValue {
        let gestures = settings.gestures
        return switch key {
        case .scrollStyle:
            .choices(
                everywhere(gestures, \.trackpadScrollStyle, field: .init(.gesturesTrackpadScrollStyle)),
                TrackpadScrollStyle.allCases
            ) { $0 == .snap ? "At a column" : "Anywhere" }
        case .scrollSpeed:
            speed(\.scrollSensitivity, GestureSettings.scrollSensitivityRange, field: .init(.gesturesScrollSensitivity))
        case .wheelModifier:
            .choices(
                everywhere(gestures, \.scrollModifierKey, field: .init(.gesturesScrollModifierKey)),
                ScrollModifierKey.allCases
            ) { $0.localizedDisplayName }
        case .wheelSpeed:
            speed(
                \.mouseWheelSensitivity, GestureSettings.mouseWheelSensitivityRange,
                field: .init(.gesturesMouseWheelSensitivity)
            )
        case .swipeSpeed:
            speed(
                \.workspaceSwipeSensitivity, GestureSettings.workspaceSwipeSensitivityRange,
                field: .init(.gesturesWorkspaceSwipeSensitivity)
            )
        case .swipeEnds:
            .choices(
                everywhere(gestures, \.workspaceSwipeEdgeBehavior, field: .init(.gesturesWorkspaceSwipeEdgeBehavior)),
                WorkspaceSwipeEdgeBehavior.allCases
            ) { $0.label }
        case .moveSpeed:
            speed(
                \.windowMoveSensitivity, GestureSettings.windowGestureSensitivityRange,
                field: .init(.gesturesWindowMoveSensitivity)
            )
        case .resizeSpeed:
            speed(
                \.windowResizeSensitivity, GestureSettings.windowGestureSensitivityRange,
                field: .init(.gesturesWindowGestureSensitivity)
            )
        case .naturalDirection:
            .toggle(everywhere(gestures, \.invertDirection, field: .init(.gesturesInvertDirection)))
        default: .nothing
        }
    }
}

extension WorkspaceSwipeEdgeBehavior {
    var label: String {
        switch self {
        case .cycle: "Start again"
        case .none: "Stop"
        case .onePast: "One empty one"
        }
    }
}
