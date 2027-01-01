// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum WelcomeObstacle: CaseIterable, Identifiable {
    case sharedSpaces, stageManager

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .sharedSpaces: "May every display have its own Spaces?"
        case .stageManager: "May Stage Manager take a break?"
        }
    }

    var detail: String {
        switch self {
        case .sharedSpaces: "Turn on “Displays have separate Spaces” in Desktop & Dock, then log out once."
        case .stageManager: "Turn it off in Desktop & Dock, or it moves the windows OmniWM arranges."
        }
    }

    var icon: String {
        switch self {
        case .sharedSpaces: "display.2"
        case .stageManager: "squares.leading.rectangle"
        }
    }

    var tint: SettingsTint {
        switch self {
        case .sharedSpaces: .orange
        case .stageManager: .coral
        }
    }

    @MainActor
    static func current() -> [WelcomeObstacle] {
        allCases.filter(\.isInTheWay)
    }

    @MainActor private var isInTheWay: Bool {
        switch self {
        case .sharedSpaces: return SkyLight.shared.displaysHaveSeparateSpaces == .disabled
        case .stageManager:
            let domain = "com.apple.WindowManager"
            MissionControlGestureProbe.synchronizePreferences(in: domain)
            let value = MissionControlGestureProbe.readPreference("GloballyEnabled", in: domain) as? NSNumber
            return value?.boolValue == true
        }
    }
}
