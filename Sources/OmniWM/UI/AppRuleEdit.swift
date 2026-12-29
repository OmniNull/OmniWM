// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum AppRuleSelection: Hashable {
    case rule(UUID)
    case script(UUID)

    static func target(_ itemID: String?, rules: [AppRule], scripts: [ConfigScriptRule]) -> Self? {
        guard let itemID, let id = UUID(uuidString: itemID) else { return nil }
        if rules.contains(where: { $0.id == id }) { return .rule(id) }
        if scripts.contains(where: { $0.rule.id == id }) { return .script(id) }
        return nil
    }
}

@MainActor @Observable
final class AppRuleEdit {
    private(set) var draft: AppRuleDraft
    private(set) var saved: AppRule?
    private(set) var message: String?
    let script: ConfigScriptRule?

    init(new draft: AppRuleDraft = AppRuleDraft()) {
        self.draft = draft
        script = nil
    }

    init(rule: AppRule, script: ConfigScriptRule? = nil) {
        draft = AppRuleDraft(rule: rule)
        saved = rule
        self.script = script
    }

    var selection: AppRuleSelection? {
        if let script { return .script(script.rule.id) }
        return saved.map { .rule($0.id) }
    }

    func binding(in context: SettingsControlContext) -> Binding<AppRuleDraft> {
        Binding(get: { self.draft }, set: { self.update($0, in: context) })
    }

    private func reject(_ next: AppRuleDraft, error: String) {
        guard draft.validationError != nil else { return message = error }
        draft = next
        message = "\(error) Fix the rule to apply your changes."
    }

    func update(_ next: AppRuleDraft, in context: SettingsControlContext) {
        guard script == nil, next.id == draft.id else { return }
        let rules = context.settings.appRules
        let index = rules.firstIndex { $0.id == next.id }
        guard index.map({ rules[$0] }) == saved else { return }
        let candidate = next.makeRule()
        message = nil
        if let error = next.validationError {
            return reject(next, error: error)
        }
        if let saved, !candidate.hasIdentifyingMatcher {
            if !saved.hasIdentifyingMatcher { draft = next }
            message = "Keep an app, app name or window title to identify these windows."
            return
        }
        if saved == nil, next.hasEmptyCondition || !candidate.hasIdentifyingMatcher || !candidate.hasEffect {
            draft = next
            if next.hasEmptyCondition { message = "Finish or remove the empty condition to add this rule." }
            return
        }
        guard candidate != saved else { return draft = next }
        var updated = rules
        if let index { updated[index] = candidate }
        else { updated.append(candidate) }
        let mark = SettingsFieldMark(
            fields: [.appRules], member: .row(next.id.uuidString),
            leaves: saved.map { candidate.changedFields(from: $0) } ?? []
        )
        context.replaceRules(updated, name: saved == nil ? "Add Rule" : "Edit Rule", mark: mark)
        guard context.settings.appRules == updated else { return }
        draft = next
        saved = candidate
    }
}

extension SettingsControlContext {
    func replaceRules(_ next: [AppRule], name: String, mark: SettingsFieldMark) {
        guard next != settings.appRules else { return }
        let field = everywhere(settings, \.appRules, field: mark) { [controller] in controller.updateAppRules() }
        withUndoName(name).choose(next, in: field)
    }

    func removeRule(_ id: UUID) {
        replaceRules(
            settings.appRules.filter { $0.id != id },
            name: "Delete Rule",
            mark: .init(.appRules, row: id.uuidString)
        )
    }

    func moveRules(from offsets: IndexSet, to destination: Int) {
        var rules = settings.appRules
        rules.move(fromOffsets: offsets, toOffset: destination)
        replaceRules(rules, name: "Reorder Rules", mark: .init(.appRules, row: nil))
    }
}

extension AppRuleDraft {
    fileprivate var validationError: String? {
        bundleIdError ?? titleRegexError ?? initialContainerPrimarySpanError ?? scratchpadError ?? minSizeError
    }

    fileprivate var hasEmptyCondition: Bool {
        (titleMatcherMode == .regex && titleRegex.isEmpty)
            || (titleMatcherMode == .substring && titleSubstring.isEmpty)
            || (appNameMatcherEnabled && appNameSubstring.isEmpty)
            || (axRoleEnabled && axRole.isEmpty)
            || (axSubroleEnabled && axSubrole.isEmpty)
    }
}

extension AppRule {
    fileprivate func changedFields(from old: AppRule) -> [String] {
        var fields: [String] = []
        func mark(_ changed: Bool, _ field: String) {
            if changed { fields.append(field) }
        }
        mark(bundleId != old.bundleId, "bundleId")
        mark(appNameSubstring != old.appNameSubstring, "appNameSubstring")
        mark(titleSubstring != old.titleSubstring, "titleSubstring")
        mark(titleRegex != old.titleRegex, "titleRegex")
        mark(axRole != old.axRole, "axRole")
        mark(axSubrole != old.axSubrole, "axSubrole")
        mark(layout != old.layout, "layout")
        mark(assignToWorkspace != old.assignToWorkspace, "assignToWorkspace")
        mark(assignToWorkspaceForAllWindows != old.assignToWorkspaceForAllWindows, "assignToWorkspaceForAllWindows")
        mark(initialContainerPrimarySpan != old.initialContainerPrimarySpan, "initialContainerPrimarySpan")
        mark(minWidth != old.minWidth, "minWidth")
        mark(minHeight != old.minHeight, "minHeight")
        mark(borderPlacement != old.borderPlacement, "borderPlacement")
        mark(exemptFromInactiveDimming != old.exemptFromInactiveDimming, "exemptFromInactiveDimming")
        mark(scratchpad != old.scratchpad, "scratchpad")
        mark(passThrough != old.passThrough, "passThrough")
        return fields
    }
}
