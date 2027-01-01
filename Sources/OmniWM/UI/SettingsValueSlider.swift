// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsSliderDraft {
    private var initial: Double?
    private(set) var value: Double?

    mutating func begin(at current: Double) {
        guard initial == nil else { return }
        initial = current
        value = current
    }

    mutating func update(_ next: Double) -> Bool {
        guard initial != nil else { return false }
        value = next
        return true
    }

    mutating func finish(at current: Double) -> Double? {
        defer { self = Self() }
        guard current == initial, current != value else { return nil }
        return value
    }
}

extension EnvironmentValues {
    @Entry var settingsSavesAfterDragging = false
}

struct SettingsDraftSlider: View {
    let label: String
    @Binding var value: Double
    @Binding var draft: SettingsSliderDraft
    let range: ClosedRange<Double>
    let step: Double
    var showsSteps = false
    var onEditingChanged: (Bool) -> Void = { _ in }
    @Environment(SettingsStore.self) private var settings: SettingsStore?
    @Environment(\.settingsSavesAfterDragging) private var savesAfterDragging

    var body: some View {
        Group {
            if showsSteps {
                Slider(value: shown, in: range, step: step) { Text(label) } onEditingChanged: { edit($0) }
            } else {
                Slider(value: shown, in: range) { Text(label) } onEditingChanged: { edit($0) }
            }
        }
        .labelsHidden()
    }

    private var shown: Binding<Double> {
        Binding(get: { draft.value ?? value }, set: { raw in
            let next = showsSteps ? raw : range.stepped(raw, by: step)
            if !draft.update(next), next != value { value = next }
        })
    }

    private func edit(_ editing: Bool) {
        if editing {
            if savesAfterDragging || settings?.fieldSources.document?.hasFormulas == true { draft.begin(at: value) }
        } else if let next = draft.finish(at: value) {
            value = next
        }
        onEditingChanged(editing)
    }
}

extension ClosedRange<Double> {
    func stepped(_ value: Double, by step: Double) -> Double {
        Swift.min(upperBound, Swift.max(lowerBound, (value / step).rounded() * step))
    }
}

struct SettingsValueSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: String
    let width: CGFloat
    @State private var draft = SettingsSliderDraft()

    var body: some View {
        let text = draft.value?.formatted() ?? valueText
        SettingsDraftSlider(label: label, value: $value, draft: $draft, range: range, step: step, showsSteps: true)
            .accessibilityLabel(label)
            .accessibilityValue(text)

        SettingsValueText(text: text, width: width)
    }
}
