// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ConfigScriptRule {
    var sourceLocation: String {
        "\(source):\(line)"
    }
}

struct AppRulesSidebarRows {
    struct Match: Identifiable {
        let id: UUID
        let index: Int
    }

    let rules: [Match]
    let scriptRules: [Match]
}

struct AppRuleListIndex {
    let rules: [AppRule]
    let scripts: [ConfigScriptRule]
    let configuredIDs: Set<UUID>
    private let all: AppRulesSidebarRows
    private let text: [[UInt8]]
    private let sources: [[UInt8]]

    init(rules: [AppRule], scriptRules: [ConfigScriptRule], appName: (AppRule) -> String?) {
        configuredIDs = scriptRules.isEmpty ? [] : Set(rules.map(\.id))
        self.rules = rules
        scripts = scriptRules
        all = AppRulesSidebarRows(
            rules: rules.indices.map { .init(id: rules[$0].id, index: $0) },
            scriptRules: scriptRules.indices.map { .init(id: scriptRules[$0].rule.id, index: $0) }
        )
        func terms(_ rule: AppRule, _ source: String? = nil) -> [UInt8] {
            Array([
                appName(rule), rule.displayLabel, rule.appNameSubstring, rule.titleSubstring, rule.titleRegex,
                rule.axRole, rule.axSubrole, rule.assignToWorkspace, rule.layout?.rawValue, source,
                rule.scratchpad.map { "Scratchpad \($0)" }
            ].compactMap { $0 }.joined(separator: "\n").localizedLowercase.precomposedStringWithCanonicalMapping.utf8)
        }
        text = rules.map { terms($0) }
        sources = scriptRules.map { terms($0.rule, $0.sourceLocation) }
    }

    var canReorder: Bool {
        all.rules.count > 1
    }

    func matching(_ search: String) -> AppRulesSidebarRows {
        let query = Array(
            search.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
                .precomposedStringWithCanonicalMapping.utf8
        )
        guard !query.isEmpty else { return all }
        return AppRulesSidebarRows(
            rules: all.rules.filter { SettingsTextSearch.contains(text[$0.index], query: query) },
            scriptRules: all.scriptRules.filter { SettingsTextSearch.contains(sources[$0.index], query: query) }
        )
    }
}

struct AppRuleRowSummary {
    let badge: String?
    let detail: String
    let effects: String

    var help: String {
        if effects.isEmpty { return detail }
        if effects.contains(detail) { return effects }
        return detail + "\n" + effects
    }

    init(_ rule: AppRule) {
        let layout = rule.effectiveLayoutAction
        var first = layout == .auto ? nil : layout.displayName
        var count = first == nil ? 0 : 1
        var description = first ?? ""
        var subtitle: String?
        func add(_ name: String, _ value: String) {
            first = first ?? name
            if count > 0 { description += "\n" }
            description += value
            subtitle = subtitle ?? value
            count += 1
        }
        if layout != .ignore {
            if let slot = rule.validScratchpad { add("Scratchpad", "Scratchpad \(slot)") }
            if let workspace = rule.assignedWorkspaceName { add("Workspace", "Workspace \(workspace)") }
            if let width = rule.minWidth { add("Size", "Minimum width \(width.formatted()) px") }
            if let height = rule.minHeight { add("Size", "Minimum height \(height.formatted()) px") }
            if let size = rule.validInitialContainerPrimarySpan {
                add("Size", "New column size \(AppRulePrimarySpanPercent.displayText(for: size))%")
            }
            if let border = rule.borderPlacement {
                add("Border", border == .above ? "Border above window" : "Border below window")
            }
            if rule.exemptFromInactiveDimming == true { add("Bright", "Keep bright") }
            if !rule.passThrough.isEmpty {
                add("Keys", "Pass keys to app · " + rule.passThrough.chords.joined(separator: ", "))
            }
        }
        badge = count > 1 ? first.map { "\($0) +\(count - 1)" } : first
        effects = description
        detail = Self.condition(rule) ?? subtitle ?? "All windows"
    }

    private static func condition(_ rule: AppRule) -> String? {
        if let value = rule.titleSubstring { return "Title contains “\(value)”" }
        if let value = rule.titleRegex { return "Title matches \(value)" }
        if let value = rule.axSubrole ?? rule.axRole { return value }
        if let value = rule.appNameSubstring { return "Name contains “\(value)”" }
        return nil
    }
}
