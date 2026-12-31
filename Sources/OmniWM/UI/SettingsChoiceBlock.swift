// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsChoiceBlock: View {
    let field: SettingsField<Int>
    let labels: [String]
    let scene: SettingsBlockScene

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsBlockHeader(scene: scene)
            Spacer(minLength: 0)
            SettingsBlockChoice(field: field, labels: labels, context: scene.context)
        }
        .settingsField(field.mark)
    }
}

struct SettingsBlockChoice: View {
    private static let chipLimit = 18

    let field: SettingsField<Int>
    let labels: [String]
    let context: SettingsControlContext

    var body: some View {
        let choices = labels.enumerated().map { SettingsChoice(value: $0.offset, label: $0.element) }
        if labels.joined().count <= Self.chipLimit {
            SettingsChipsControl(field: field, context: context, choices: choices, fills: true)
        } else {
            SettingsMenuControl(field: field, context: context, choices: choices)
        }
    }
}

struct SettingsColorBlock: View {
    let value: SettingsColorValue
    let scene: SettingsBlockScene

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsBlockHeader(scene: scene)
            RoundedRectangle(cornerRadius: 12)
                .fill(value.shown.swiftUIColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            SettingsColorChoice(value: value, scene: scene)
        }
        .settingsField(value.field.mark)
    }
}

struct SettingsColorChoice: View {
    let value: SettingsColorValue
    let scene: SettingsBlockScene

    var body: some View {
        HStack {
            if let source = value.source {
                Menu {
                    Button(source) { scene.context.choose(nil, in: value.field) }
                    Button("Its own") { scene.context.choose(value.shown, in: value.field) }
                } label: {
                    SettingsMenuLabel(text: value.field.value == nil ? source : "Its own", fills: true)
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
            }
            if value.field.value != nil {
                SettingsColorWell(title: scene.title, value: value, context: scene.context)
            }
        }
    }
}
