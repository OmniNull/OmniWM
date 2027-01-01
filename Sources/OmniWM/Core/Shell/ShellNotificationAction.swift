// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellNotificationActionRequest: Equatable, Sendable {
    enum Operation: Equatable, Sendable {
        case dismiss
        case reply(text: String, title: String, sendTitle: String)
    }

    let bundle: String
    let id: UUID
    let peers: Set<UUID>
    let operation: Operation
}

enum ShellNotificationActionOutcome: String, Sendable {
    case dispatched
    case dispatchedPanelOpen
    case notFound
    case historyClosed
    case denied
    case unavailable
    case ambiguous
    case unsupported
    case failed
    case failedPanelOpen
    case cancelled
    case timeout
}

extension SystemActionName {
    static let notificationCenterPath = "/System/Library/CoreServices/NotificationCenter.app"
    static let closeNotification = SystemActionName("Close", bundle: notificationCenterPath)
    static let clearNotificationStack = SystemActionName("Clear All", bundle: notificationCenterPath)
    static let showNotificationDetails = SystemActionName("Show Details", bundle: notificationCenterPath)
}

enum ShellNotificationAction {
    static func dismiss<Target>(
        named name: SystemActionName = .closeNotification,
        resolve: () throws -> Target,
        actions: (Target) throws -> [String],
        press: (Target, String) throws -> Bool
    ) throws -> ShellNotificationActionOutcome {
        let target = try resolve()
        switch try name.match(in: actions(target)) {
        case .none: return .unsupported
        case .several: return .ambiguous
        case let .one(close): return try press(target, close) ? .dispatched : .failed
        }
    }

    static func clearStack(
        named name: SystemActionName = .clearNotificationStack,
        actions: () throws -> [String]?,
        press: (String) throws -> Bool
    ) rethrows -> Bool {
        guard let actions = try actions(), case let .one(clearAll) = name.match(in: actions) else { return false }
        return try press(clearAll)
    }
}
