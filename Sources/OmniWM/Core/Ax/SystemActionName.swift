// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SystemActionName: Sendable {
    enum Match: Equatable {
        case none
        case one(String)
        case several
    }

    private let localized: String
    private let english: String

    init(_ key: String, bundle path: String, languages: [String] = Self.systemLanguages) {
        self.init(english: key, localized: Bundle(path: path)?.localizedString(
            forKey: key, value: nil, table: nil, localizations: languages.map { Locale.Language(identifier: $0) }
        ) ?? key)
    }

    init(english: String, localized: String) {
        self.english = "Name:\(english)\n"
        self.localized = "Name:\(localized)\n"
    }

    func match(in actions: [String]) -> Match {
        var match = Match.none
        var fallback = Match.none
        for action in actions {
            if action.hasPrefix(localized) {
                match = match == .none ? .one(action) : .several
            } else if action.hasPrefix(english) {
                fallback = fallback == .none ? .one(action) : .several
            }
        }
        return match == .none ? fallback : match
    }

    private static var systemLanguages: [String] {
        CFPreferencesCopyValue(
            "AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) as? [String] ?? []
    }
}
