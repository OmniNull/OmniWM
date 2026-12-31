// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct RuleTextField: View {
    let prompt: String
    @Binding var value: String
    var validate: (String) -> String? = { _ in nil }
    @State private var rejected: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RuleTextInput(prompt: prompt, value: rejected ?? value, commit: commit)
                .onChange(of: value) { reset() }
                .onExitCommand { reset() }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func commit(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = validate(text) {
            rejected = input
            error = problem
            return
        }
        reset()
        if text != value { value = text }
    }

    private func reset() {
        rejected = nil
        error = nil
    }
}

private struct RuleTextInput: NSViewRepresentable {
    let prompt: String
    let value: String
    let commit: (String) -> Void

    @MainActor final class Coordinator: NSObject {
        var input: RuleTextInput

        init(_ input: RuleTextInput) {
            self.input = input
        }

        @objc func submit(_ sender: NSTextField) {
            if sender.stringValue != input.value {
                input.commit(sender.stringValue)
                sender.stringValue = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: value)
        field.placeholderString = prompt
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.sendsActionOnEndEditing = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.submit(field)
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if context.coordinator.input.value != value || field.currentEditor() == nil && field.stringValue != value {
            field.stringValue = value
        }
        context.coordinator.input = self
    }
}

struct AppRuleMatcherEditor: View {
    @Binding var draft: AppRuleDraft
    let row: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if draft.titleMatcherMode != .none {
                HStack(alignment: .top) {
                    Picker("Title", selection: titleMode) {
                        Text("Title contains").tag(TitleMatcherMode.substring)
                        Text("Title matches regex").tag(TitleMatcherMode.regex)
                    }
                    .labelsHidden().frame(maxWidth: 158)
                    .settingsField(.appRules, row: row, leaf: "titleRegex", "titleSubstring")
                    if draft.titleMatcherMode == .regex {
                        RuleTextField(prompt: "Regular expression", value: $draft.titleRegex) {
                            if $0.isEmpty { return "Enter a pattern or remove this condition." }
                            return AppRuleDraftValidation.titleRegexError(for: $0)
                        }
                        .settingsField(.appRules, row: row, leaf: "titleRegex")
                    } else {
                        RuleTextField(prompt: "Window title", value: $draft.titleSubstring, validate: nonempty)
                            .settingsField(.appRules, row: row, leaf: "titleSubstring")
                    }
                    remove { draft.titleMatcherMode = .none }
                }
            }
            if draft.appNameMatcherEnabled {
                condition("App name contains", "Preview", $draft.appNameSubstring, $draft.appNameMatcherEnabled)
                    .settingsField(.appRules, row: row, leaf: "appNameSubstring")
            }
            if draft.axRoleEnabled {
                condition("AX role", "AXWindow", $draft.axRole, $draft.axRoleEnabled)
                    .settingsField(.appRules, row: row, leaf: "axRole")
            }
            if draft.axSubroleEnabled {
                condition("AX subrole", "AXStandardWindow", $draft.axSubrole, $draft.axSubroleEnabled)
                    .settingsField(.appRules, row: row, leaf: "axSubrole")
            }
            if draft.titleMatcherMode == .none || !draft.appNameMatcherEnabled || !draft.axRoleEnabled || !draft
                .axSubroleEnabled
            {
                Menu {
                    if draft.titleMatcherMode == .none {
                        Button("Title contains") { draft.titleMatcherMode = .substring }
                        Button("Title matches regex") { draft.titleMatcherMode = .regex }
                    }
                    if !draft.appNameMatcherEnabled {
                        Button("App name contains") { draft.appNameMatcherEnabled = true }
                    }
                    if !draft.axRoleEnabled { Button("AX role") { draft.axRoleEnabled = true } }
                    if !draft.axSubroleEnabled { Button("AX subrole") { draft.axSubroleEnabled = true } }
                } label: {
                    Label("Add Condition", systemImage: "plus")
                }
                .fixedSize()
            }
        }
    }

    private var titleMode: Binding<TitleMatcherMode> {
        Binding(get: { draft.titleMatcherMode }, set: { mode in
            var next = draft
            if mode == .regex { next.titleRegex = draft.titleSubstring }
            else { next.titleSubstring = draft.titleRegex }
            next.titleMatcherMode = mode
            draft = next
        })
    }

    private func condition(
        _ name: String,
        _ prompt: String,
        _ value: Binding<String>,
        _ enabled: Binding<Bool>
    ) -> some View {
        HStack(alignment: .top) {
            Text(name).frame(width: 139, height: 24, alignment: .leading)
            RuleTextField(prompt: prompt, value: value, validate: nonempty)
            remove { enabled.wrappedValue = false }
        }
    }

    private func nonempty(_ text: String) -> String? {
        text.isEmpty ? "Enter a value or remove this condition." : nil
    }

    private func remove(_ remove: @escaping () -> Void) -> some View {
        Button(action: remove) { Image(systemName: "minus.circle").frame(height: 24) }
            .buttonStyle(.plain).help("Remove condition")
    }
}
