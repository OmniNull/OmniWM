// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsColorControl: View {
    let title: String
    let value: SettingsColorValue
    let context: SettingsControlContext

    var body: some View {
        HStack(spacing: 8) {
            if let source = value.source {
                SettingsChipsControl(
                    field: value.field.map(get: { $0 != nil }, set: { $0 = $1 ? value.inherited : nil }),
                    context: context,
                    choices: [
                        SettingsChoice(value: false, label: source),
                        SettingsChoice(value: true, label: "Its own")
                    ]
                )
            }
            if value.field.value != nil { SettingsColorWell(title: title, value: value, context: context) }
        }
    }
}

struct SettingsColorWell: View {
    let title: String
    let value: SettingsColorValue
    let context: SettingsControlContext

    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { value.shown.swiftUIColor },
            set: { next in
                if let next = SettingsColor(color: next) { choose(next) }
            }
        ), supportsOpacity: true)
            .labelsHidden()
    }

    func choose(_ color: SettingsColor) {
        let field = value.field
        guard color != field.read() else { return }
        context.change(field, merging: field.mark.fields.first?.rawValue) { field.write(color) }
    }
}

struct SettingsGradientControl: View {
    let start: SettingsColorValue
    let end: SettingsColorValue
    let context: SettingsControlContext

    var body: some View {
        HStack(spacing: 10) {
            well("Start", start)
            Capsule()
                .fill(LinearGradient(
                    colors: [start.shown.swiftUIColor, end.shown.swiftUIColor], startPoint: .leading,
                    endPoint: .trailing
                ))
                .frame(minWidth: 60, maxWidth: 170, minHeight: 20, maxHeight: 20)
            well("End", end)
        }
    }

    @ViewBuilder private func well(_ title: String, _ value: SettingsColorValue) -> some View {
        SettingsColorWell(title: title, value: value, context: context)
            .contextMenu {
                if let source = value.source, value.field.value != nil {
                    Button(source) { context.choose(nil, in: value.field) }
                }
            }
            .settingsField(value.field.mark)
    }
}

struct SettingsOptionsControl: View {
    private static let chipLimit = 34

    let title: String
    let field: SettingsField<Int>
    let labels: [String]
    let context: SettingsControlContext

    var body: some View {
        if labels.joined().count + 3 * labels.count <= Self.chipLimit {
            SettingsChipsControl(
                field: field, context: context,
                choices: labels.enumerated().map { SettingsChoice(value: $0.offset, label: $0.element) }
            )
        } else {
            Menu {
                Picker(title, selection: Binding(
                    get: { field.value }, set: { context.choose($0, in: field) }
                )) {
                    ForEach(labels.indices, id: \.self) { Text(labels[$0]).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                SettingsMenuLabel(text: labels.indices.contains(field.value) ? labels[field.value] : "")
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }
}
