// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension WindowRuleEngine {
    func titleComparisons(bundleId: String?, appName: String?, title: String?) -> [String: String]? {
        var results: [String: String] = [:]
        func compare(_ rule: CompiledWindowRule) {
            guard rule.requiresTitle, rule.matchesApp(bundleId: bundleId, appName: appName) else { return }
            results[rule.rule.id.uuidString] = title == nil ? "no_title"
                : rule.matchesTitle(title) ? "matched" : "not_matched"
        }
        for rule in invalidTitleRules where rule.matchesApp(bundleId: bundleId, appName: appName) {
            results[rule.rule.id.uuidString] = "invalid_pattern"
        }
        for rule in compiledUserRules { compare(rule) }
        for rule in shortcutMatchers where !rule.rule.hasWindowManagementEffect { compare(rule) }
        return results.isEmpty ? nil : results
    }

    func titleComparisonLine(bundleId: String?, appName: String?, title: String?) -> String? {
        titleComparisons(bundleId: bundleId, appName: appName, title: title).map { results in
            "titleRules=" + results.sorted { $0.key < $1.key }.map { "\($0):\($1)" }.joined(separator: ",")
        }
    }
}
