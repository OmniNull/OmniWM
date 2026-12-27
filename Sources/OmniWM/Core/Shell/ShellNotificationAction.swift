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

struct ShellNotificationActionNames: Sendable {
    static let current = ShellNotificationActionNames(
        languages: Locale.preferredLanguages.map { Locale.Language(identifier: $0) }
    )

    let close: Set<String>
    let clearAll: Set<String>
    let showDetails: Set<String>

    init(languages: [Locale.Language]) {
        let center = Bundle(path: "/System/Library/CoreServices/NotificationCenter.app")
        func names(_ key: String) -> Set<String> {
            let localized = center?.localizedString(
                forKey: key,
                value: nil,
                table: "Localizable",
                localizations: languages
            )
            return ["Name:" + key, "Name:" + (localized ?? key)]
        }
        close = names("Close")
        clearAll = names("Clear All")
        showDetails = names("Show Details")
    }

    func matches(_ action: String, names: Set<String>, allowBare: Bool = false) -> Bool {
        guard let end = action.firstIndex(of: "\n") else { return allowBare && names.contains(action) }
        return names.contains(String(action[..<end]))
    }
}

enum ShellNotificationAction {
    static func dismiss<Target>(
        labels: ShellNotificationActionNames = .current,
        resolve: () throws -> Target,
        actions: (Target) throws -> [String],
        press: (Target, String) throws -> Bool
    ) throws -> ShellNotificationActionOutcome {
        let target = try resolve()
        var close: String?
        for action in try actions(target) where labels.matches(action, names: labels.close) {
            guard close == nil else { return .ambiguous }
            close = action
        }
        guard let close else { return .unsupported }
        return try press(target, close) ? .dispatched : .failed
    }

    static func clearStack(
        labels: ShellNotificationActionNames = .current,
        actions: () throws -> [String]?,
        press: (String) throws -> Bool
    ) rethrows -> Bool {
        guard let names = try actions() else { return false }
        let clearAll = names.filter { labels.matches($0, names: labels.clearAll, allowBare: true) }
        guard clearAll.count == 1 else { return false }
        return try press(clearAll[0])
    }
}
