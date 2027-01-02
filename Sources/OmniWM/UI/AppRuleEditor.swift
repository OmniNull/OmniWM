// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct AppRuleDetailView: View {
    let editor: AppRuleEdit
    let context: SettingsControlContext
    let remove: (AppRule) -> Void

    var body: some View {
        let draft = editor.binding(in: context)
        let row = editor.saved?.id.uuidString
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let script = editor.script {
                    scriptCard(script)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            RuleHeading(title: "Which windows?", symbol: "scope", tint: .purple)
                                .modifier(SettingsPinnable(
                                    block: editor.saved.map { .appRule($0.id) }, display: nil
                                ))
                            if let rule = editor.saved {
                                Button(role: .destructive) { remove(rule) } label: {
                                    Image(systemName: "trash")
                                }.buttonStyle(.borderless).help("Delete Rule")
                                    .settingsField(.appRules, row: row)
                            } else {
                                Text("New rule").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        RuleApplicationSection(draft: draft, row: row, controller: context.controller)
                        if let problem = editor.draft.titleRegexError ?? editor.draft.bundleIdError {
                            Text(problem).foregroundStyle(.red)
                        }
                    }
                    .padding(SettingsPanel.padding)
                    .settingsPanel(tint: .purple)
                    if let message = editor.message {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if editor.saved == nil {
                        SettingsCaption(
                            editor.draft.makeRule().hasIdentifyingMatcher
                                ? "Choose an action to add this rule."
                                : "Choose an app, app name or title and an action to add this rule."
                        )
                        .padding(.horizontal, 10)
                    } else if editor.saved?.hasEffect == false {
                        SettingsCaption("This rule is inactive. Choose an action to use it.").padding(.horizontal, 10)
                    }
                    RuleActions(draft: draft, row: row, controller: context.controller)
                    if let rule = editor.saved {
                        RuleExample(controller: context.controller, rule: rule)
                    }
                }
            }
            .padding(.bottom, 14)
        }
    }

    @ViewBuilder private func scriptConditions(_ rule: AppRule) -> some View {
        if rule.hasBundleId { LabeledContent("Bundle ID", value: rule.bundleId) }
        if let name = rule.appNameSubstring { LabeledContent("App name contains", value: name) }
        if let title = rule.titleSubstring { LabeledContent("Title contains", value: title) }
        if let pattern = rule.titleRegex { LabeledContent("Title matches regex", value: pattern) }
        if let role = rule.axRole { LabeledContent("AX role", value: role) }
        if let subrole = rule.axSubrole { LabeledContent("AX subrole", value: subrole) }
    }

    private func scriptCard(_ item: ConfigScriptRule) -> some View {
        let rule = item.rule
        return VStack(alignment: .leading, spacing: 13) {
            RuleHeading(title: "Script rule · Read only", symbol: "lock", tint: .purple)
            Text(verbatim: item.sourceLocation).font(.body.monospaced()).foregroundStyle(.secondary)
            if context.settings.appRules.contains(where: { $0.id == rule.id }) {
                Text("Overridden by Settings").foregroundStyle(SettingsTint.orange.color)
            }
            Divider()
            scriptConditions(rule)
            Divider()
            LabeledContent("Window layout", value: rule.effectiveLayoutAction.localizedDisplayName)
            if let workspace = rule.assignToWorkspace {
                LabeledContent("Workspace", value: workspace)
                if rule.assignToWorkspaceForAllWindows == true { Text("Apply to every new matching window") }
            }
            if let slot = rule.scratchpad { LabeledContent("Scratchpad", value: slot.formatted()) }
            if let value = rule.minWidth { LabeledContent("Minimum width", value: "\(value.formatted()) px") }
            if let value = rule.minHeight { LabeledContent("Minimum height", value: "\(value.formatted()) px") }
            if let span = rule.initialContainerPrimarySpan {
                LabeledContent("New column size", value: "\(AppRulePrimarySpanPercent.displayText(for: span))%")
            }
            if let placement = rule.borderPlacement {
                LabeledContent("Border", value: placement == .above ? "Above window" : "Below window")
            }
            if rule.exemptFromInactiveDimming == true { Text("Keep matching windows bright") }
            if !rule.passThrough.isEmpty { LabeledContent(
                "Pass keys to app",
                value: rule.passThrough.chords.joined(separator: ", ")
            ) }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SettingsPanel.padding)
        .settingsPanel(tint: .purple)
    }
}

struct RuleHeading: View {
    let title: String
    let symbol: String
    let tint: SettingsTint

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint.color)
            Text(title)
            Spacer(minLength: 0)
        }
        .font(.system(size: 16, weight: .semibold))
    }
}

enum AppRuleDestination: Hashable {
    case automatic
    case workspace(String)
    case scratchpad(Int)

    init(_ draft: AppRuleDraft) {
        if draft.scratchpadEnabled { self = .scratchpad(draft.scratchpad) }
        else if draft.assignToWorkspaceEnabled { self = .workspace(draft.assignToWorkspace) }
        else { self = .automatic }
    }

    func applying(to draft: AppRuleDraft) -> AppRuleDraft {
        var next = draft
        next.assignToWorkspaceEnabled = false
        next.scratchpadEnabled = false
        switch self {
        case .automatic: break
        case let .workspace(name):
            next.assignToWorkspace = name
            next.assignToWorkspaceEnabled = true
        case let .scratchpad(slot):
            next.scratchpad = slot
            next.scratchpadEnabled = true
            if next.layoutAction == .tile { next.layoutAction = .float }
        }
        return next
    }
}

private struct RuleActions: View {
    @Binding var draft: AppRuleDraft
    let row: String?
    let controller: WMController
    @State private var detail: Detail?

    private enum Detail: String, CaseIterable {
        case size = "Window size"
        case border = "Border & dimming"
        case shortcuts = "Pass keys to app"

        var symbol: String {
            switch self {
            case .size: "arrow.up.left.and.arrow.down.right"
            case .border: "square.dashed"
            case .shortcuts: "keyboard"
            }
        }

        var tint: SettingsTint {
            switch self {
            case .size: .mint
            case .border: .purple
            case .shortcuts: .orange
            }
        }

        func active(in draft: AppRuleDraft) -> Bool {
            switch self {
            case .size: draft.initialContainerPrimarySpanEnabled || draft.minWidthEnabled || draft.minHeightEnabled
            case .border: draft.borderPlacement != nil || draft.exemptFromInactiveDimming
            case .shortcuts: !draft.passThroughShortcuts.isEmpty
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RuleHeading(title: "What should happen?", symbol: "rectangle.3.group", tint: .mint)
            HStack {
                Text("Window layout").fontWeight(.medium)
                Spacer(minLength: 6)
                Picker("Window layout", selection: $draft.layoutAction) {
                    ForEach(WindowRuleLayoutAction.allCases) { action in
                        Text(action.localizedDisplayName).tag(action)
                            .disabled(action == .tile && draft.scratchpadEnabled)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 320)
            }
            .settingsField(.appRules, row: row, leaf: "layout")
            if ignores {
                SettingsCaption(
                    "Let the app manage these windows. OmniWM won’t move, resize or hide them "
                        + "when you switch workspaces or change displays."
                )
            }
            Divider()
            placement.disabled(ignores)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
            .disabled(ignores)
            switch ignores ? nil : detail {
            case .size:
                RuleSize(draft: $draft, row: row)
            case .border:
                border
            case .shortcuts:
                RulePassThroughSection(draft: $draft, row: row, controller: controller)
            case nil:
                EmptyView()
            }
        }
        .padding(SettingsPanel.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsPanel(tint: .mint)
    }

    private var ignores: Bool {
        draft.layoutAction == .ignore
    }

    @ViewBuilder private var placement: some View {
        destination
        if draft.assignToWorkspaceEnabled {
            HStack {
                Text("Apply to every new matching window")
                Spacer()
                Toggle("Every new matching window", isOn: $draft.assignToWorkspaceForAllWindows)
                    .settingsSwitch()
            }
            .settingsField(.appRules, row: row, leaf: "assignToWorkspaceForAllWindows")
        }
        if draft.scratchpadEnabled, !ignores { SettingsCaption("Scratchpad windows float.") }
        if let error = draft.scratchpadError { Text(error).foregroundStyle(.red) }
    }

    private var destination: some View {
        let workspaces = controller.settings.workspaces.configurations
        let missing = draft.assignToWorkspaceEnabled && !workspaces.contains { $0.name == draft.assignToWorkspace }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Workspace or scratchpad").fontWeight(.medium)
                Spacer(minLength: 8)
                Picker("Destination", selection: Binding(
                    get: { AppRuleDestination(draft) }, set: { draft = $0.applying(to: draft) }
                )) {
                    Text("Automatic").tag(AppRuleDestination.automatic)
                    Section("Workspaces") {
                        ForEach(workspaces) { workspace in
                            let suffix = workspace.name == workspace.effectiveDisplayName ? "" : " · " + workspace
                                .effectiveDisplayName
                            Text("Workspace \(workspace.name)\(suffix)")
                                .tag(AppRuleDestination.workspace(workspace.name))
                        }
                        if missing {
                            Text("\(draft.assignToWorkspace) (missing)")
                                .tag(AppRuleDestination.workspace(draft.assignToWorkspace))
                        }
                    }
                    Section("Scratchpads") {
                        ForEach(Array(ScratchpadIndex.range), id: \.self) { slot in
                            let label = controller.settings.scratchpadLabel(for: slot)
                            Text("Scratchpad \(slot)" + (label.map { " · " + $0 } ?? ""))
                                .tag(AppRuleDestination.scratchpad(slot))
                        }
                        if draft.scratchpadEnabled, !ScratchpadIndex.range.contains(draft.scratchpad) {
                            Text("Slot \(draft.scratchpad)").tag(AppRuleDestination.scratchpad(draft.scratchpad))
                        }
                    }
                }
                .labelsHidden().frame(maxWidth: 234)
            }
            .settingsField(.appRules, row: row, leaf: "assignToWorkspace", "scratchpad")
            if missing { Text("Workspace \(draft.assignToWorkspace) no longer exists.").foregroundStyle(.orange) }
        }
    }

    private var buttons: some View {
        ForEach(Detail.allCases, id: \.self) { option in
            let open = detail == option
            let active = option.active(in: draft)
            Button { detail = open ? nil : option } label: {
                HStack(spacing: 6) {
                    Image(systemName: option.symbol).foregroundStyle(option.tint.color)
                    Text(option.rawValue).fontWeight(.medium).fixedSize()
                    Spacer(minLength: 0)
                    if active { Circle().fill(option.tint.color).frame(width: 5, height: 5) }
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.horizontal, 10).frame(height: 34)
                .background(.primary.opacity(open ? 0.13 : 0.06), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private var border: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Focus border", selection: $draft.borderPlacement) {
                Text("Automatic").tag(BorderPlacement?.none)
                Text("Above window").tag(BorderPlacement?.some(.above))
                Text("Below window").tag(BorderPlacement?.some(.below))
            }
            .settingsField(.appRules, row: row, leaf: "borderPlacement")
            SettingsCaption(
                "A window’s shadow can dim a border below it. This can keep Webex from opening its floating mini window."
            )
            Toggle("Keep matching windows bright", isOn: $draft.exemptFromInactiveDimming)
                .toggleStyle(.switch)
                .settingsShadowBounds()
                .settingsField(.appRules, row: row, leaf: "exemptFromInactiveDimming")
        }
    }
}
