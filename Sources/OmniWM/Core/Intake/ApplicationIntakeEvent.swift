// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Synchronization

enum ApplicationIntakeEvent: Sendable {
    case activated(pid: pid_t)
    case deactivated(pid: pid_t)
    case hidden(pid: pid_t)
    case launched(pid: pid_t)
    case terminated(pid: pid_t, frontmostPID: pid_t?)
    case unhidden(pid: pid_t)

    var scriptKind: ConfigScriptEventKind {
        switch self {
        case .activated: .appActivated
        case .deactivated: .appDeactivated
        case .hidden: .appHidden
        case .launched: .appLaunched
        case .terminated: .appQuit
        case .unhidden: .appShown
        }
    }

    private var pid: pid_t {
        switch self {
        case let .activated(pid),
             let .deactivated(pid),
             let .hidden(pid),
             let .launched(pid),
             let .terminated(pid, _),
             let .unhidden(pid):
            pid
        }
    }

    func withScriptIdentity(
        registration: UInt64, bundleId: () -> String?, name: () -> String?
    ) -> IntakeEvent {
        let demand = UInt8(truncatingIfNeeded: registration)
        guard demand != 0, demand & scriptKind.applicationIntakeBit != 0, pid != getpid() else {
            return .application(self)
        }
        return .observedApplication(self, .init(registration: registration, bundleId: bundleId(), name: name()))
    }
}

struct ScriptApplicationIntake: Sendable {
    let registration: UInt64
    let bundleId: String?
    let name: String?
}

extension ConfigScriptEventKind {
    var applicationIntakeBit: UInt8 {
        switch self {
        case .appActivated: 1 << 0
        case .appDeactivated: 1 << 1
        case .appHidden: 1 << 2
        case .appShown: 1 << 3
        case .appLaunched: 1 << 4
        case .appQuit: 1 << 5
        default: 0
        }
    }
}

extension EventIntake {
    @discardableResult
    nonisolated static func postApplication(
        _ event: ApplicationIntakeEvent, bundleId: @autoclosure () -> String?, name: @autoclosure () -> String?
    ) -> Bool {
        guard let intake = active else { return false }
        return intake.enqueue(event.withScriptIdentity(
            registration: intake.scriptApplicationRegistration.load(ordering: .acquiring), bundleId: bundleId,
            name: name
        ))
    }

    nonisolated static func observeApplication(
        _ event: ApplicationIntakeEvent, bundleId: @autoclosure () -> String?, name: @autoclosure () -> String?
    ) -> IntakeEvent {
        event.withScriptIdentity(registration: activeApplicationRegistration, bundleId: bundleId, name: name)
    }

    @discardableResult
    func updateScriptApplicationDemand(_ demand: UInt8) -> UInt64 {
        let registration = scriptApplicationRegistration.load(ordering: .relaxed)
        let stride = UInt64(1) << UInt8.bitWidth
        let next = ((registration & ~(stride - 1)) &+ stride) | UInt64(demand)
        scriptApplicationRegistration.store(next, ordering: .releasing)
        return next
    }
}
