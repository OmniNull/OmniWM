// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct ShellOptionRow: View {
    private static let chipLetters = 26

    let key: String
    let option: ShellComponentOption
    let field: ShellDesktopEditor.OptionField
    let context: SettingsControlContext
    var maximum: Double?
    var unset = "Not set"
    var restartsWidget = false

    var body: some View {
        SettingsControlRow(title: option.title, field: field, context: context, stacked: option.kind == .strings) {
            switch option.kind {
            case .boolean:
                SettingsSwitchControl(
                    title: option.title,
                    field: field.map(
                        get: { if case let .bool(on)? = $0 { on } else { false } },
                        set: { $0 = .bool($1) }
                    ),
                    context: context
                )
            case .choice: choices
            case .number: slider
            case .string:
                if key.lowercased().hasSuffix("color") { colorWell } else { text(isLong: false) }
            case .strings: text(isLong: true)
            }
        }
        .environment(\.settingsSavesAfterDragging, restartsWidget)
    }

    private var slider: some View {
        let lower = option.minimum ?? 0
        return SettingsSliderControl(
            title: option.title,
            field: field.map(
                get: { if case let .number(number)? = $0 { number } else { lower } },
                set: { $0 = .number($1) }
            ),
            context: context,
            range: SettingsNumberRange(
                range: lower ... max(lower, maximum ?? option.maximum ?? 100), step: option.step ?? 1, unit: ""
            )
        )
    }

    private var colorWell: some View {
        SettingsColorWell(title: option.title, value: SettingsColorValue(
            field: field.map(get: { color($0) }, set: { $0 = $1.map { .string($0.hex) } }),
            inherited: color(option.defaultValue) ?? SettingsColor(red: 1, green: 1, blue: 1, alpha: 1)
        ), context: context)
    }

    @ViewBuilder private var choices: some View {
        let options = (option.defaultValue == nil ? [SettingsChoice(value: "", label: unset)] : [])
            + option.choices.map { SettingsChoice(value: $0, label: ShellWidgetSettingsModel.title($0, for: key)) }
        let choice = field.map(
            get: { if case let .string(text)? = $0 { text } else { "" } },
            set: { $0 = $1.isEmpty ? nil : .string($1) }
        )
        if options.map(\.label).joined().count <= Self.chipLetters {
            SettingsChipsControl(field: choice, context: context, choices: options)
        } else {
            SettingsMenuControl(field: choice, context: context, choices: options).frame(width: 210)
        }
    }

    private func text(isLong: Bool) -> some View {
        ShellOptionText(
            title: option.title, isLong: isLong, limit: option.maxLength,
            field: field.map(
                get: { value in
                    switch value {
                    case let .string(text)?: text
                    case let .strings(lines)?: lines.joined(separator: "\n")
                    default: ""
                    }
                },
                set: { $0 = isLong ? .strings($1.split(separator: "\n").map(String.init)) : .string($1) }
            ),
            context: context
        )
    }

    private func color(_ value: ShellComponentValue?) -> SettingsColor? {
        guard case let .string(text)? = value, let color = ShellWidgetSettingsModel.rgba(text) else { return nil }
        return SettingsColor(red: color.x, green: color.y, blue: color.z, alpha: color.w)
    }
}

struct ShellOptionText: View {
    let title: String
    let isLong: Bool
    let limit: Int
    let field: SettingsField<String>
    let context: SettingsControlContext
    @State private var draft: String?
    @State private var problem: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            input
            if let problem {
                Text(problem).font(.caption).foregroundStyle(SettingsTint.coral.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var input: some View {
        TextField(
            isLong ? "One per line" : title,
            text: Binding(get: { draft ?? field.value }, set: { next in
                draft = next
                if problem != nil { problem = nil }
            }),
            axis: isLong ? .vertical : .horizontal
        )
        .labelsHidden()
        .textFieldStyle(.plain)
        .lineLimit(isLong ? 2 ... 6 : 1 ... 1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minWidth: 180, maxWidth: isLong ? .infinity : 240)
        .background(.primary.opacity(0.07), in: .rect(cornerRadius: 8))
        .focused($isFocused)
        .onSubmit(save)
        .onChange(of: isFocused) { if !isFocused { save() } }
        .onDisappear(perform: save)
    }

    private func save() {
        guard let text = draft else { return }
        problem = Self.problem(in: text, isLong: isLong, limit: limit)
        guard problem == nil else { return }
        draft = nil
        context.choose(text, in: field)
    }

    static func problem(in text: String, isLong: Bool, limit: Int) -> String? {
        if !isLong { return text.count > limit ? "Use at most \(limit) characters." : nil }
        let lines = text.split(separator: "\n")
        if lines.count > ShellComponentOption.listLimit {
            return "Use at most \(ShellComponentOption.listLimit) lines."
        }
        return lines.contains { $0.count > limit } ? "Use at most \(limit) characters per line." : nil
    }
}

extension SettingsColor {
    fileprivate var hex: String {
        "#" + [red, green, blue, alpha].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
    }
}
