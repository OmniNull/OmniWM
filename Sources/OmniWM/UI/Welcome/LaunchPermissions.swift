// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import CoreGraphics
import Observation
import SwiftUI

enum LaunchPermissionKind {
    case accessibility
    case inputMonitoring
    case screenRecording

    var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        case .screenRecording: "Screen Recording"
        }
    }

    var settingsURL: URL? {
        let pane = switch self {
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)")
    }
}

struct LaunchPermissionSnapshot: Equatable {
    var accessibilityGranted: Bool
    var inputMonitoringGranted: Bool
    var screenRecordingGranted: Bool

    var requiredGranted: Bool {
        accessibilityGranted && inputMonitoringGranted
    }

    var allGranted: Bool {
        requiredGranted && screenRecordingGranted
    }

    func needsPrompt(screenRecordingDeclined: Bool) -> Bool {
        !requiredGranted || !(screenRecordingGranted || screenRecordingDeclined)
    }

    func isGranted(_ kind: LaunchPermissionKind) -> Bool {
        switch kind {
        case .accessibility: accessibilityGranted
        case .inputMonitoring: inputMonitoringGranted
        case .screenRecording: screenRecordingGranted
        }
    }
}

struct LaunchPermissionEnvironment {
    let accessibilityGranted: @MainActor () -> Bool
    let requestAccessibility: @MainActor () -> Void
    let inputMonitoringGranted: @MainActor () -> Bool
    let requestInputMonitoring: @MainActor () -> Void
    let screenRecordingGranted: @MainActor () -> Bool
    let requestScreenRecording: @MainActor () -> Void

    @MainActor
    static var live: Self {
        Self(
            accessibilityGranted: { AccessibilityAccess.isGranted },
            requestAccessibility: AccessibilityAccess.request,
            inputMonitoringGranted: HotkeyCenter.inputMonitoringAccessGranted,
            requestInputMonitoring: { _ = HotkeyCenter.requestInputMonitoringAccess() },
            screenRecordingGranted: { ScreenCapturePermissionMonitor.shared.refresh() },
            requestScreenRecording: { _ = CGRequestScreenCaptureAccess() }
        )
    }

    @MainActor
    func snapshot() -> LaunchPermissionSnapshot {
        LaunchPermissionSnapshot(
            accessibilityGranted: accessibilityGranted(),
            inputMonitoringGranted: inputMonitoringGranted(),
            screenRecordingGranted: screenRecordingGranted()
        )
    }
}

@MainActor @Observable
final class LaunchPermissionsModel {
    private(set) var snapshot: LaunchPermissionSnapshot
    var screenRecordingDeclined: Bool
    @ObservationIgnored private let environment: LaunchPermissionEnvironment
    @ObservationIgnored private let runtimeState: RuntimeStateStore

    init(environment: LaunchPermissionEnvironment = .live, runtimeState: RuntimeStateStore) {
        self.environment = environment
        self.runtimeState = runtimeState
        screenRecordingDeclined = runtimeState.screenRecordingPromptDeclined
        snapshot = environment.snapshot()
    }

    var needsPrompt: Bool {
        snapshot.needsPrompt(screenRecordingDeclined: runtimeState.screenRecordingPromptDeclined)
    }

    func refresh() {
        snapshot = environment.snapshot()
    }

    func request(_ kind: LaunchPermissionKind) {
        switch kind {
        case .accessibility: environment.requestAccessibility()
        case .inputMonitoring: environment.requestInputMonitoring()
        case .screenRecording: environment.requestScreenRecording()
        }
        refresh()
    }

    func confirmStart() -> Bool {
        refresh()
        guard snapshot.requiredGranted else { return false }
        runtimeState.screenRecordingPromptDeclined = screenRecordingDeclined
        return true
    }
}
