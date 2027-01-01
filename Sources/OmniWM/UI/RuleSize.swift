// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct RuleSize: View {
    @Binding var draft: AppRuleDraft
    let row: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            entry(
                "New column size",
                $draft.initialContainerPrimarySpanEnabled,
                $draft.initialContainerPrimarySpan,
                percent: true
            )
            .settingsField(.appRules, row: row, leaf: "initialContainerPrimarySpan")
            SettingsCaption(
                "New columns use this much of the available width, or height if you scroll up and down."
            )
            entry("Minimum width", $draft.minWidthEnabled, $draft.minWidth)
                .settingsField(.appRules, row: row, leaf: "minWidth")
            entry("Minimum height", $draft.minHeightEnabled, $draft.minHeight)
                .settingsField(.appRules, row: row, leaf: "minHeight")
            if let problem = draft.minSizeError ?? draft.initialContainerPrimarySpanError {
                Text(problem).foregroundStyle(.red)
            }
        }
    }

    private func entry(
        _ label: String,
        _ enabled: Binding<Bool>,
        _ size: Binding<Double>,
        percent: Bool = false
    ) -> some View {
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1 ... 15)).grouping(.never)
        func parse(_ text: String) -> Double? {
            guard let number = try? Double(text, format: format, lenient: false), number.isFinite,
                  number > 0 else { return nil }
            if !percent { return number }
            let value = AppRulePrimarySpanPercent.proportion(from: number)
            return AppRuleDraftValidation.initialContainerPrimarySpanError(for: value) == nil ? value : nil
        }
        let value = Binding<String>(get: {
            let number = size.wrappedValue
            return (percent ? AppRulePrimarySpanPercent.percent(from: number) : number).formatted(format)
        }, set: { text in
            if let number = parse(text) { size.wrappedValue = number }
        })
        return HStack(alignment: .firstTextBaseline) {
            Toggle(label, isOn: enabled)
            Spacer()
            if enabled.wrappedValue {
                RuleTextField(prompt: label, value: value) { text in
                    if parse(text) != nil { return nil }
                    return percent ? "Enter 5 to 100." : "Enter a positive size."
                }
                .frame(width: 118)
                Text(percent ? "%" : "px").foregroundStyle(.secondary)
            }
        }
    }
}
