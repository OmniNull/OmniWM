// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum WelcomeObstacle: Hashable, Identifiable {
    case sharedSpaces, stageManager
    case sameKeys(app: String)

    private static let snappingApps: Set<String> = [
        "com.knollsoft.Rectangle", "com.knollsoft.Hookshot", "com.crowdcafe.windowmagnet"
    ]

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .sharedSpaces: "May every display have its own Spaces?"
        case .stageManager: "May Stage Manager take a break?"
        case let .sameKeys(app): "May \(app) take a break?"
        }
    }

    var detail: String {
        switch self {
        case .sharedSpaces: "Turn on “Displays have separate Spaces” in Desktop & Dock, then log out once."
        case .stageManager: "Turn it off in Desktop & Dock, or it moves the windows OmniWM arranges."
        case .sameKeys: "It uses the same keys. Quit it, or hold Option alone below."
        }
    }

    var icon: String {
        switch self {
        case .sharedSpaces: "display.2"
        case .stageManager: "squares.leading.rectangle"
        case .sameKeys: "keyboard"
        }
    }

    var tint: SettingsTint {
        switch self {
        case .sharedSpaces: .orange
        case .stageManager: .coral
        case .sameKeys: .purple
        }
    }

    @MainActor
    static func current() -> [WelcomeObstacle] {
        let snapping = snappingApp?.localizedName.map(WelcomeObstacle.sameKeys(app:))
        return [.sharedSpaces, .stageManager].filter(\.isInTheWay) + [snapping].compactMap(\.self)
    }

    @MainActor static var snappingApp: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier.map(snappingApps.contains) == true }
    }

    @MainActor private var isInTheWay: Bool {
        switch self {
        case .sharedSpaces: return SkyLight.shared.displaysHaveSeparateSpaces == .disabled
        case .stageManager:
            let domain = "com.apple.WindowManager"
            MissionControlGestureProbe.synchronizePreferences(in: domain)
            let value = MissionControlGestureProbe.readPreference("GloballyEnabled", in: domain) as? NSNumber
            return value?.boolValue == true
        case .sameKeys: return true
        }
    }
}
