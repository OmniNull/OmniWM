// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct ShellOptionRows<TextRow: View>: View {
    let keys: [String]
    let options: [String: ShellComponentOption]
    let value: (String) -> ShellComponentValue?
    var pending: (String) -> Bool = { _ in false }
    let write: (String, ShellComponentOption, ShellComponentValue) -> Void
    @ViewBuilder let text: (String, ShellComponentOption) -> TextRow

    var body: some View {
        ForEach(keys, id: \.self) { key in
            if let option = options[key] {
                Group {
                    if option.kind == .strings || option.kind == .string && !key.lowercased().hasSuffix("color") {
                        text(key, option)
                    } else {
                        ShellSettingsOptionRow(key: key, option: option, value: value(key)) { write(key, option, $0) }
                    }
                }
                .fontWeight(pending(key) ? .semibold : nil)
            }
        }
    }
}

struct ShellDesktopStagedOptions: View {
    let editor: ShellDesktopEditor
    let widget: String
    let options: [String: ShellComponentOption]

    var body: some View {
        if let draft = editor.draft(.options(widget)), case let .options(staged) = draft.value {
            let changes = draft.optionChanges
            ShellOptionRows(
                keys: options.keys.sorted(), options: options,
                value: { staged.value($0) },
                pending: { name in changes.contains { $0.key == name } },
                write: { name, _, value in editor.stageOption(widget, key: name, value: value) },
                text: { name, option in
                    ShellStagedTextRow(option: option, value: staged.value(name) ?? option.defaultValue) {
                        editor.stageOption(widget, key: name, value: $0)
                    }
                }
            )
            .disabled(draft.saving)
            ShellDesktopDraftActions(editor: editor, key: draft.key, valid: draft.accepts(options))
            Button("Reset Options to Style Defaults") { editor.resetStagedOptions(widget) }
                .disabled(draft.saving)
        } else {
            ProgressView().controlSize(.small)
                .task(id: [widget, editor.selectedStyle]) { await editor.beginOptionsDraft(widget) }
        }
    }
}

private struct ShellStagedTextRow: View {
    let option: ShellComponentOption
    let value: ShellComponentValue?
    let write: (ShellComponentValue) -> Void
    @State private var text: String

    init(option: ShellComponentOption, value: ShellComponentValue?, write: @escaping (ShellComponentValue) -> Void) {
        self.option = option
        self.value = value
        self.write = write
        _text = State(initialValue: Self.text(of: value))
    }

    private var lines: Bool {
        option.kind == .strings
    }

    private var valid: Bool {
        lines ? text.components(separatedBy: "\n").allSatisfy { $0.count <= option.maxLength }
            : text.count <= option.maxLength
    }

    var body: some View {
        LabeledContent(option.title) {
            VStack(alignment: .trailing, spacing: 6) {
                TextField(option.title, text: Binding(get: { text }, set: edit), axis: lines ? .vertical : .horizontal)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .lineLimit(lines ? 3 ... 8 : 1 ... 1)
                if !valid {
                    Text(
                        lines
                            ? "Use at most \(option.maxLength) characters per line."
                            : "Use at most \(option.maxLength) characters."
                    )
                    .font(.caption).foregroundStyle(.red)
                }
            }
            .frame(minWidth: 140, maxWidth: 300)
        }
        .onChange(of: value) { _, next in
            if entered(text) != next.map(ShellEditorDraft.Options.canonical) { text = Self.text(of: next) }
        }
    }

    private func edit(_ next: String) {
        text = next
        let entered = entered(next)
        if entered != value.map(ShellEditorDraft.Options.canonical) { write(entered) }
    }

    private func entered(_ text: String) -> ShellComponentValue {
        ShellEditorDraft.Options.canonical(lines ? .strings(text.components(separatedBy: "\n")) : .string(text))
    }

    private static func text(of value: ShellComponentValue?) -> String {
        switch value {
        case let .string(text)?: text
        case let .strings(lines)?: lines.joined(separator: "\n")
        default: ""
        }
    }
}
