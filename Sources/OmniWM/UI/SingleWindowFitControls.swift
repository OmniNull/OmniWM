// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SingleWindowFitControls: View {
    let label: String
    let field: SettingsFieldID
    var row: String?
    @Binding var fit: SingleWindowFit
    let modes: [SingleWindowFit.Mode]
    var isOverridden: Bool = false
    var onReset: (() -> Void)?

    var body: some View {
        marked(modePicker)
        if fit.mode == .widthPercent { marked(widthEditor) }
        if fit.mode == .custom { marked(sizeEditor) }
    }

    @ViewBuilder
    private func marked(_ control: some View) -> some View {
        if field == .monitorNiriOverrides || field == .monitorDwindleOverrides {
            control.settingsField(field, row: row, leaf: "singleWindowFit")
        } else {
            control.settingsField(field)
        }
    }

    private func size(_ side: WritableKeyPath<SingleWindowFit, Double>) -> Binding<Double> {
        Binding(get: { fit[keyPath: side] }, set: { if fit.mode == .custom { fit[keyPath: side] = $0 } })
    }

    private var modePicker: some View {
        LabeledContent {
            Picker(label, selection: $fit.mode) {
                ForEach(modes) { mode in
                    Text(mode.localizedDisplayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(label)
        } label: {
            HStack {
                Text(label)
                if let onReset {
                    OverrideStatus(label: label, isOverridden: isOverridden, onReset: onReset)
                }
            }
        }
    }

    private var widthEditor: some View {
        SettingsSliderRow(
            label: "Window Width",
            value: Binding(get: { Double(fit.widthPercent) }, set: { fit.widthPercent = Int($0) }),
            range: Double(SingleWindowFit.widthPercentRange.lowerBound) ...
                Double(SingleWindowFit.widthPercentRange.upperBound),
            step: 1,
            valueText: "\(fit.widthPercent)%"
        )
    }

    private var sizeEditor: some View {
        LabeledContent("Window Size") {
            HStack(spacing: 6) {
                TextField("Width", value: size(\.width), format: .number)
                    .frame(width: 70)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("\(label) width")

                Text("×").foregroundStyle(.secondary)

                TextField("Height", value: size(\.height), format: .number)
                    .frame(width: 70)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("\(label) height")

                Text("pt").foregroundStyle(.secondary)
            }
            .labelsHidden()
            .textFieldStyle(.bordered)
        }
    }
}
