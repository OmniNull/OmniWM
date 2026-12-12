// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum SpacingSettingsField: String {
    case inner = "Inner Gaps"
    case top = "Top"
    case right = "Right"
    case bottom = "Bottom"
    case left = "Left"
    case fullscreen = "Keep Outer Margins in Full Screen"

    var title: String {
        switch self {
        case .inner: "Inner gap"
        case .top: "Top"
        case .right: "Right"
        case .bottom: "Bottom"
        case .left: "Left"
        case .fullscreen: "Keep margins in OmniWM Full Screen"
        }
    }
}

@MainActor
struct SpacingSettingsOverride {
    let reset: (() -> Void)?

    private var title: String {
        reset == nil ? "Inherited" : "Override"
    }

    var badge: some View {
        Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
    }

    func accessibilityLabel(for field: String) -> String {
        "\(field), \(title)"
    }

    @ViewBuilder
    func resetButton(for field: String, beforeReset: (() -> Void)? = nil) -> some View {
        if let reset {
            ResetIconButton(title: "Reset \(field) to global default") {
                beforeReset?()
                reset()
            }
        } else {
            Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
        }
    }
}

struct SpacingSettingsNumberField: View {
    let field: SpacingSettingsField
    @Binding var value: Double
    let range: ClosedRange<Double>
    let source: SpacingSettingsOverride?
    let focus: FocusState<SpacingSettingsField?>.Binding
    @Environment(SettingsStore.self) private var settings: SettingsStore?
    @Environment(\.locale) private var locale
    @State private var draft: String?
    @State private var invalid = false
    @State private var stepperDraft = SettingsSliderDraft()

    private var current: Double {
        stepperDraft.value ?? value
    }

    private var format: FloatingPointFormatStyle<Double> {
        .number.locale(locale).grouping(.never)
    }

    private var text: Binding<String> {
        Binding(get: { draft ?? current.formatted(format) }, set: {
            draft = $0
            invalid = false
        })
    }

    private var error: Text {
        Text("Enter a value from \(range.lowerBound.formatted(format)) to \(range.upperBound.formatted(format)) pt.")
    }

    var body: some View {
        let title = field.title
        let accessibilityLabel = source?.accessibilityLabel(for: title) ?? title
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).accessibilityHidden(true)
                Spacer(minLength: 8)
                source?.badge
                TextField(title, text: text)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHint(invalid ? error : Text("Points"))
                    .focused(focus, equals: field)
                    .onSubmit(commit)
                Text("pt").foregroundStyle(.secondary).accessibilityHidden(true)
                Stepper(
                    title,
                    onIncrement: current < range.upperBound ? { step(by: 1) } : nil,
                    onDecrement: current > range.lowerBound ? { step(by: -1) } : nil,
                    onEditingChanged: trackStepping
                )
                .labelsHidden()
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(Text("\(current.formatted(format)) pt"))
                source?.resetButton(for: title, beforeReset: clearDraft)
            }
            if invalid { error.font(.caption).foregroundStyle(.red) }
        }
        .onChange(of: focus.wrappedValue) { previous, next in
            if previous == field, next != field { commit() }
        }
        .onChange(of: value) { _, _ in clearDraft() }
    }

    private func commit() {
        guard let draft else { return }
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        var consumed = NSRange(location: 0, length: input.utf16.count)
        var parsed: AnyObject?
        do {
            try formatter.getObjectValue(&parsed, for: input, range: &consumed)
            if consumed == NSRange(location: 0, length: input.utf16.count),
               let number = parsed as? NSNumber, range.contains(number.doubleValue)
            {
                clearDraft()
                if number.doubleValue != value { value = number.doubleValue }
                return
            }
        } catch {}
        invalid = true
    }

    private func step(by increment: Double) {
        clearDraft()
        let next = min(range.upperBound, max(range.lowerBound, current + increment))
        if !stepperDraft.update(next), next != value { value = next }
    }

    private func trackStepping(_ editing: Bool) {
        if editing {
            if settings?.fieldSources.document?.hasFormulas == true { stepperDraft.begin(at: value) }
        } else if let next = stepperDraft.finish(at: value) {
            value = next
        }
    }

    private func clearDraft() {
        draft = nil
        invalid = false
    }
}
