// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsCaption: View {
    let content: Text

    init(_ text: String) {
        content = Text(verbatim: text)
    }

    var body: some View {
        content
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

struct SettingsValueText: View {
    let text: String
    var width: CGFloat = 56

    var body: some View {
        Text(text)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: width, alignment: .trailing)
            .accessibilityHidden(true)
    }
}

struct SettingsSliderRow: View {
    var field: SettingsFieldMark?
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: String
    var valueWidth: CGFloat = 56
    var resetAction: (() -> Void)?
    var resetHelp = "Reset to Default"

    var body: some View {
        LabeledContent(label) {
            HStack {
                SettingsValueSlider(
                    label: label,
                    value: $value,
                    range: range,
                    step: step,
                    valueText: valueText,
                    width: valueWidth
                )
                if let resetAction {
                    ResetIconButton(title: resetHelp, action: resetAction)
                }
            }
        }
        .settingsField(field)
    }
}

struct SettingsNumberStepperRow: View {
    let label: String
    @Binding var value: Double
    let step: Double
    let valueText: String

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 8) {
                Stepper(value: $value, step: step) {
                    EmptyView()
                }
                .labelsHidden()
                .accessibilityLabel(label)
                .accessibilityValue(valueText)

                TextField(label, value: $value, format: .number)
                    .labelsHidden()
                    .textFieldStyle(.bordered)
                    .frame(width: 64)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(label)

                SettingsValueText(text: valueText, width: 60)
            }
        }
    }
}

struct ResetIconButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "arrow.uturn.backward.circle")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.regular)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .help(title)
        .accessibilityLabel(title)
    }
}
