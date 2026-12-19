// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation

struct InputTapFailure: Equatable {
    let keyboardFailures: Int
    let mouseFailures: Int
    let lastFailure: Date
    let missingPermission: LaunchPermissionKind?

    var message: String {
        if keyboardFailures == 0 {
            return "OmniWM couldn’t capture mouse input. Mouse gestures and drag actions may not work."
        }
        if mouseFailures == 0 {
            return "OmniWM couldn’t capture keyboard input. Window Switcher shortcuts and some hotkeys may not work."
        }
        return "OmniWM couldn’t capture keyboard or mouse input. Window Switcher shortcuts, some hotkeys and mouse gestures may not work."
    }

    var remediation: String {
        if let missingPermission {
            return "Enable \(missingPermission.title) for OmniWM in System Settings, then try again."
        }
        return "Permissions appear enabled. Try again or restart OmniWM."
    }

    var details: String {
        "Keyboard attempts failed \(keyboardFailures) times and mouse attempts failed \(mouseFailures) times. Last failure at \(lastFailure.formatted())."
    }
}

extension WMController {
    func configureInputTapRecovery(_ recovery: InputTapRecovery) {
        recovery.sessionAvailability = { [weak self] in
            guard let self, hasStartedServices, isEnabled, !isLockScreenActive else { return .suspended }
            return lockScreenObserver.screenLockedProvider() == true ? .transitioning : .ready
        }
        recovery.onChange = { [weak self] in self?.refreshInputTapStatus() }
    }

    func retryInputTaps() {
        hotkeys.tapRecovery.retryNow()
        mouseEventHandler.tapRecovery.retryNow()
    }

    func refreshInputTapStatus() {
        refreshHotkeyFailureSnapshots()
        let keyboard = hotkeys.tapRecovery
        let mouse = mouseEventHandler.tapRecovery
        let failure = currentInputTapFailure(keyboard: keyboard, mouse: mouse)
        let next = failure.map { DiagnosticsIssue(kind: .inputTapUnavailable($0)) }
        guard next != inputTapIssue else { return }
        inputTapIssue = next
        refreshDiagnosticsIssues()
        refreshStatusBar()
        inputTapNotice.update(failure, controller: self)
    }

    private func currentInputTapFailure(keyboard: InputTapRecovery, mouse: InputTapRecovery) -> InputTapFailure? {
        guard hasStartedServices, keyboard.needsAttention || mouse.needsAttention,
              let lastFailure = [keyboard.lastFailure, mouse.lastFailure].compactMap({ $0 }).max()
        else { return nil }
        let permission: LaunchPermissionKind?
        if !AXIsProcessTrusted() {
            permission = .accessibility
        } else {
            permission = HotkeyCenter.inputMonitoringAccessGranted() ? nil : .inputMonitoring
        }
        return InputTapFailure(
            keyboardFailures: keyboard.failureCount,
            mouseFailures: mouse.failureCount,
            lastFailure: lastFailure,
            missingPermission: permission
        )
    }
}
