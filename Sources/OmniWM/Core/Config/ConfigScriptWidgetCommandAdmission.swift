// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

enum ConfigScriptWidgetCommandAdmission: Equatable {
    case accepted
    case paused
    case disabled
    case overview
    case unavailable
    case notExported
    case queueFull

    var refusalReason: String? {
        switch self {
        case .accepted: nil
        case .paused: "OmniShell is paused"
        case .disabled: "OmniWM is disabled"
        case .overview: "Overview is open"
        case .unavailable: "Flex is unavailable"
        case .notExported: "the command is not exported to widgets"
        case .queueFull: "the Flex callback queue is full"
        }
    }
}

extension WMController {
    func enqueueSurfaceWidgetFlexCommand(_ name: borrowing String) -> ConfigScriptWidgetCommandAdmission {
        guard !isLockScreenActive, !displaysAsleep else { return .paused }
        return enqueueWidgetFlexCommand(name)
    }

    func enqueueWidgetFlexCommand(_ name: borrowing String) -> ConfigScriptWidgetCommandAdmission {
        switch automationRefusal {
        case .ignoredDisabled: return .disabled
        case .ignoredOverview: return .overview
        default: break
        }
        guard let script = configScript else { return .unavailable }
        return script.enqueueWidgetCommand(name, controller: self)
    }
}

extension ConfigScriptController {
    func enqueueWidgetCommand(
        _ name: borrowing String, controller: WMController
    ) -> ConfigScriptWidgetCommandAdmission {
        guard let function = widgetCommandFunctions[copy name] else {
            return callbackQueue == nil && recipeRuntime.queues.isEmpty ? .unavailable : .notExported
        }
        let result: ExternalCommandResult
        if let routes = joinedPressRoutes {
            guard let route = routes[function] else { return .unavailable }
            result = enqueueJoined(function, route: route, controller: controller)
        } else {
            result = ConfigScriptCallbackQueue.enqueue(function, in: &callbackQueue, controller: controller)
        }
        switch result {
        case .executed: return .accepted
        case .windowActionFailed: return .queueFull
        default: return .unavailable
        }
    }
}
