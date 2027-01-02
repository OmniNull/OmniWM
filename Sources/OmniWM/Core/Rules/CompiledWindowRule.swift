// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
struct CompiledWindowRule {
    enum Source {
        case user
        case builtIn(String)
    }

    let rule: AppRule
    let source: Source
    let titleRegex: NSRegularExpression?
    let order: Int
    let specificity: Int
    let hidesFocusBorder: Bool

    init(
        rule: AppRule, source: Source, titleRegex: NSRegularExpression?, order: Int, hidesFocusBorder: Bool = false
    ) {
        self.rule = rule
        self.source = source
        self.titleRegex = titleRegex
        self.order = order
        specificity = rule.specificity
        self.hidesFocusBorder = hidesFocusBorder
    }

    var requiresTitle: Bool {
        rule.titleSubstring?.isEmpty == false || titleRegex != nil
    }

    var requiresDynamicReevaluation: Bool {
        rule.hasAdvancedMatchers
    }

    func matchesApp(bundleId: String?, appName: String?) -> Bool {
        if let requiredBundleId = nonEmpty(rule.bundleId),
           requiredBundleId.caseInsensitiveCompare(bundleId ?? "") != .orderedSame
        {
            return false
        }
        if let appNameSubstring = nonEmpty(rule.appNameSubstring) {
            guard let appName,
                  appName.localizedCaseInsensitiveContains(appNameSubstring)
            else {
                return false
            }
        }
        return true
    }

    func canApplyExplicitly(to facts: WindowRuleFacts) -> Bool {
        switch source {
        case .builtIn("steamClient"):
            facts.ax.attributeFetchSucceeded
        case .user,
             .builtIn:
            true
        }
    }

    func outranks(_ other: CompiledWindowRule) -> Bool {
        outranks(specificity: other.specificity, order: other.order)
    }

    func outranks(specificity: Int, order: Int) -> Bool {
        self.specificity > specificity || (self.specificity == specificity && self.order < order)
    }

    var explicitlyIncludesNonstandardSurface: Bool {
        rule.effectiveLayoutAction != .auto
            && nonEmpty(rule.axRole) != nil
            && nonEmpty(rule.axSubrole) != nil
    }

    func matches(_ facts: WindowRuleFacts) -> Bool {
        matches(
            bundleId: facts.ax.bundleId, appName: facts.appName, title: facts.ax.title,
            role: facts.ax.role, subrole: facts.ax.subrole
        )
    }

    func matches(
        bundleId: borrowing String?, appName: borrowing String?, title: String?,
        role: borrowing String?, subrole: borrowing String?
    ) -> Bool {
        guard matchesApp(bundleId: bundleId, appName: appName), matchesTitle(title) else { return false }

        if let axRole = nonEmpty(rule.axRole), role != axRole {
            return false
        }

        if let axSubrole = nonEmpty(rule.axSubrole), subrole != axSubrole {
            return false
        }

        return true
    }

    func matchesTitle(_ title: String?) -> Bool {
        if let titleSubstring = nonEmpty(rule.titleSubstring) {
            guard let title,
                  title.localizedCaseInsensitiveContains(titleSubstring)
            else {
                return false
            }
        }

        if let titleRegex {
            guard let title else { return false }
            let range = NSRange(title.startIndex..., in: title)
            guard titleRegex.firstMatch(in: title, range: range) != nil else {
                return false
            }
        }

        return true
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    static func compile(
        rule: AppRule,
        source: Source,
        order: Int,
        invalidRegexMessagesByRuleId: inout [UUID: String]
    ) -> CompiledWindowRule? {
        let titleRegex: NSRegularExpression?
        do {
            titleRegex = try compileTitleRegex(rule.titleRegex)
        } catch {
            invalidRegexMessagesByRuleId[rule.id] = error.localizedDescription
            return nil
        }

        return CompiledWindowRule(
            rule: rule,
            source: source,
            titleRegex: titleRegex,
            order: order
        )
    }

    nonisolated static func compileTitleRegex(_ pattern: String?) throws -> NSRegularExpression? {
        guard let pattern, !pattern.isEmpty else { return nil }
        return try NSRegularExpression(pattern: pattern)
    }

    static func makeBuiltInRules() -> [CompiledWindowRule] {
        var rules: [CompiledWindowRule] = []

        for (index, bundleId) in DefaultFloatingApps.bundleIds.sorted().enumerated() {
            let rule = AppRule(
                bundleId: bundleId,
                layout: .float
            )
            rules.append(
                CompiledWindowRule(
                    rule: rule,
                    source: .builtIn("defaultFloatingApp"),
                    titleRegex: nil,
                    order: index
                )
            )
        }

        for subrole in [kAXStandardWindowSubrole as String, kAXUnknownSubrole as String] {
            rules.append(
                CompiledWindowRule(
                    rule: AppRule(
                        bundleId: "com.valvesoftware.steam.helper",
                        axRole: kAXWindowRole as String,
                        axSubrole: subrole,
                        layout: .tile
                    ),
                    source: .builtIn("steamClient"),
                    titleRegex: nil,
                    order: rules.count
                )
            )
        }

        rules.append(
            CompiledWindowRule(
                rule: AppRule(
                    bundleId: AXWindowService.finderBundleId,
                    axRole: kAXWindowRole as String,
                    axSubrole: AXWindowService.finderQuickLookSubrole,
                    layout: .float
                ),
                source: .builtIn("finderQuickLook"),
                titleRegex: nil,
                order: rules.count,
                hidesFocusBorder: true
            )
        )

        return rules
    }
}
