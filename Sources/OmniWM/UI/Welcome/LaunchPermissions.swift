// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Observation

struct LaunchPermissionSnapshot: Equatable {
    enum Control {
        case none, someApps, everyApp
    }

    let control: Control
    let listening: PrivacyAnswer

    init(control: Control, listening: @autoclosure () -> PrivacyAnswer) {
        self.control = control
        self.listening = control == .everyApp ? listening() : .unknown
    }

    var isComplete: Bool {
        control == .everyApp && listening == .granted
    }
}

struct LaunchPermissionEnvironment {
    let snapshot: @MainActor () -> LaunchPermissionSnapshot
    let askForControl: @MainActor () -> Void
    let open: @MainActor (PrivacyPage) -> Void
    var restart: @MainActor () -> Void = FeatureAccess.restart

    @MainActor
    static var live: Self {
        Self(
            snapshot: {
                LaunchPermissionSnapshot(
                    control: AccessibilityAccess.isGranted ? .everyApp : AXIsProcessTrusted() ? .someApps : .none,
                    listening: listening
                )
            },
            askForControl: AccessibilityAccess.request,
            open: { $0.open() }
        )
    }

    private static var listening: PrivacyAnswer {
        let here = HotkeyCenter.inputMonitoringAccess
        return PrivacyAnswer(
            here: here, listed: here == .granted ? nil : PrivacyAccess.listed(for: PrivacyAccess.listening)
        )
    }
}

@MainActor @Observable
final class LaunchPermissionsModel {
    enum Stage {
        case ask, waiting, someApps, shortcutsBlocked, afterRestart, ready
    }

    private(set) var snapshot: LaunchPermissionSnapshot
    private(set) var hasAsked = false
    @ObservationIgnored private let environment: LaunchPermissionEnvironment

    init(environment: LaunchPermissionEnvironment = .live) {
        self.environment = environment
        snapshot = environment.snapshot()
    }

    var stage: Stage {
        switch snapshot.control {
        case .none: hasAsked ? .waiting : .ask
        case .someApps: .someApps
        case .everyApp:
            switch snapshot.listening {
            case .granted: .ready
            case .afterRestart: .afterRestart
            default: .shortcutsBlocked
            }
        }
    }

    var page: PrivacyPage {
        snapshot.control == .everyApp ? .inputMonitoring : .windowControl
    }

    func refresh() {
        let next = environment.snapshot()
        guard next != snapshot else { return }
        snapshot = next
        Log.welcome.notice("control: \(next.control), listening: \(next.listening)")
    }

    func ask() {
        hasAsked = true
        environment.askForControl()
        refresh()
    }

    func openSettings() {
        environment.open(page)
    }

    func restart() {
        environment.restart()
    }
}
