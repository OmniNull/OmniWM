// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@preconcurrency import AppKit
import Carbon
import Foundation
import IOKit.hidsystem

extension HotkeyCenter {
    func hotkeyHealthFacts() -> HotkeyHealthFacts {
        HotkeyHealthFacts(
            isRunning: isRunning,
            isHyperTriggerActive: hyperTrigger.isActive,
            hyperTriggerTapInstalled: hyperTriggerTap != nil,
            capsLockHyperRemapActive: capsLockHyperRemapActive,
            systemHyperTriggerEnabled: configuration.systemHyperTrigger.isEnabled,
            systemHyperTriggerName: configuration.systemHyperTrigger.humanReadableString,
            systemHyperTriggerFailure: systemHyperTriggerFailure.map { "\($0)" },
            suppressedHotkeyCount: heldTapKeys.suppressedCount,
            registrationFailureCount: registrationFailures.count,
            sideSpecificCount: sideSpecificDispatch.count,
            bindingCount: configuration.bindings.count,
            bindings: Self.bindingFacts(for: configuration.bindings),
            keyboardMode: keyboardModeInput.kind.rawValue
        )
    }

    nonisolated static func bindingFacts(for bindings: [HotkeyBinding]) -> [HotkeyBindingFact] {
        let failures = registrationPlan(for: bindings).failures
        return bindings.compactMap { binding in
            let trigger = binding.binding
            guard !binding.command.isPresentationLocal, !trigger.isUnassigned else { return nil }
            let route = failures[binding.command].map { "unregistered(\($0))" } ?? registeredRoute(for: trigger)
            return HotkeyBindingFact(command: binding.command.displayName, display: trigger.displayString, route: route)
        }
    }

    private nonisolated static func registeredRoute(for trigger: HotkeyTrigger) -> String {
        if trigger.mouseButtonBinding != nil { return "mouse" }
        return trigger.chordBinding?.sidedModifiers.isEmpty == false ? "sided" : "carbon"
    }

    static func decisionLabel(_ decision: HyperTriggerStateMachine.Decision) -> String {
        switch decision {
        case .suppress: "suppress"
        case .passThrough: "passThrough"
        case .inject: "inject"
        case .toggleCapsLock: "toggleCapsLock"
        }
    }

    nonisolated static var inputMonitoringAccess: PrivacyAccess {
        inputMonitoringAccess(
            remembered: IOHIDCheckAccess(kIOHIDRequestTypeListenEvent),
            isCovered: { AccessibilityAccess.isGranted },
            ask: { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
        )
    }

    nonisolated static func inputMonitoringAccess(
        remembered: IOHIDAccessType, isCovered: () -> Bool, ask: () -> Bool
    ) -> PrivacyAccess {
        switch remembered {
        case kIOHIDAccessTypeGranted: .granted
        case kIOHIDAccessTypeDenied: .denied
        default: isCovered() ? ask() ? .granted : .denied : .unknown
        }
    }

    nonisolated static func registrationPlan(for bindings: [HotkeyBinding]) -> HotkeyRegistrationPlan {
        let candidates = bindings.filter { !$0.command.isPresentationLocal && !$0.binding.isUnassigned }

        var failures: [HotkeyCommand: HotkeyRegistrationFailureReason] = [:]
        for index in candidates.indices {
            let overlaps = candidates.indices.contains { other in
                other != index && candidates[index].binding.conflicts(with: candidates[other].binding)
            }
            if overlaps {
                failures[candidates[index].command] = .duplicateBinding
            }
        }

        var registrations: [HotkeyPlannedRegistration] = []
        var sideSpecific: [HotkeyPlannedRegistration] = []
        var mouseButtons: [MouseButtonBinding: HotkeyCommand] = [:]
        for candidate in candidates where failures[candidate.command] == nil {
            switch candidate.binding {
            case let .chord(binding):
                let registration = HotkeyPlannedRegistration(
                    binding: binding, command: candidate.command,
                    repeatWhileHeld: candidate.repeatWhileHeld, onRelease: candidate.onRelease
                )
                if binding.sidedModifiers.isEmpty {
                    registrations.append(registration)
                } else {
                    sideSpecific.append(registration)
                }
            case let .mouseButton(binding):
                mouseButtons[binding] = candidate.command
            case .unassigned,
                 .presentationDefault:
                break
            }
        }

        return HotkeyRegistrationPlan(
            registrations: registrations,
            sideSpecificRegistrations: sideSpecific,
            mouseButtonRegistrations: mouseButtons,
            failures: failures
        )
    }
}
