// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    let tint: SettingsTint
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsCardTitle(title: title, icon: icon, tint: tint)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsPanel(cornerRadius: 20, tint: tint)
    }
}

struct SettingsCardTitle: View {
    let title: String
    let icon: String
    let tint: SettingsTint

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint.color)
                .frame(width: 20)
            Text(title).font(.headline)
        }
    }
}

extension EnvironmentValues {
    @Entry var settingsStacksRows = false
}

struct SettingsControlRow<Value: Equatable, Control: View>: View {
    let title: String
    let field: SettingsField<Value>
    let context: SettingsControlContext
    var stacked = false
    var isActive = true
    var isExpanded: Binding<Bool>?
    @ViewBuilder let control: Control
    @Environment(\.settingsStacksRows) private var stacksRows

    var body: some View {
        Group {
            if stacked || stacksRows {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) { heading }
                    control.disabled(!isActive)
                }
            } else {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 12)
                    control.disabled(!isActive)
                }
                .frame(minHeight: 28)
            }
        }
        .disabled(!field.isAvailable)
        .settingsField(field.mark)
    }

    @ViewBuilder private var heading: some View {
        if let isExpanded {
            Button { withAnimation(.snappy) { isExpanded.wrappedValue.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(title)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 180 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        if let reset = field.reset {
            Button { context.change(field, reset) } label: {
                HStack(spacing: 5) {
                    Circle().fill(.tint).frame(width: 7, height: 7)
                    Text("Only here")
                    Image(systemName: "arrow.uturn.backward")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Use the value for all displays again")
        } else if field.isShared {
            Text("All displays").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SettingsSliderControl: View {
    let title: String
    let field: SettingsField<Double>
    let context: SettingsControlContext
    let range: SettingsNumberRange
    var width: CGFloat = 170
    var typed: SettingsNumberRange?
    var digits = 3
    @State private var draft = SettingsSliderDraft()

    var body: some View {
        HStack(spacing: 10) {
            SettingsFieldSlider(title: title, field: field, context: context, range: range, draft: $draft)
                .frame(minWidth: 80, idealWidth: width, maxWidth: width)
                .layoutPriority(1)
            SettingsNumberField(
                title: title, field: field, context: context, range: typed ?? range, draft: draft.value, digits: digits
            )
        }
    }
}

struct SettingsFieldSlider: View {
    let title: String
    let field: SettingsField<Double>
    let context: SettingsControlContext
    let range: SettingsNumberRange
    @Binding var draft: SettingsSliderDraft

    var body: some View {
        SettingsDraftSlider(
            label: title,
            value: Binding(get: { field.value }, set: { next in context.change(field) { field.write(next) } }),
            draft: $draft, range: range.range, step: range.step
        ) { editing in
            if editing { context.begin(field) } else { context.undo.end() }
        }
        .settingsShadowBounds()
        .onDisappear { context.undo.end() }
    }
}

struct SettingsNumberField: View {
    let title: String
    let field: SettingsField<Double>
    let context: SettingsControlContext
    let range: SettingsNumberRange
    var draft: Double?
    var digits = 3
    @FocusState private var isFocused: Bool

    static let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0 ... 2))
    private static let digitWidth: CGFloat = 9

    var body: some View {
        HStack(spacing: 4) {
            TextField(title, value: Binding(get: { draft ?? field.value }, set: { raw in
                guard raw.formatted(Self.format) != field.value.formatted(Self.format) else { return }
                context.commit(range.range.stepped(raw, by: range.step), to: field)
            }), format: Self.format)
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: CGFloat(max(digits, range.step < 1 ? 4 : 3)) * Self.digitWidth)
                .focused($isFocused)
            Text(range.unit).foregroundStyle(.secondary)
        }
        .settingsNumberBox()
        .onTapGesture { isFocused = true }
    }
}

extension View {
    func settingsNumberBox() -> some View {
        padding(.horizontal, 8)
            .frame(height: 26)
            .fixedSize()
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
    }

    func settingsShadowBounds() -> some View {
        clipShape(Rectangle().inset(by: -32))
    }

    func settingsSwitch() -> some View {
        toggleStyle(.switch).labelsHidden().settingsShadowBounds()
    }
}

struct SettingsSwitchControl: View {
    let title: String
    let field: SettingsField<Bool>
    let context: SettingsControlContext

    var body: some View {
        Toggle(title, isOn: Binding(get: { field.value }, set: { next in
            context.change(field) { field.write(next) }
        }))
        .settingsSwitch()
    }
}

struct SettingsChoice<Value: Hashable>: Identifiable {
    let value: Value
    let label: String

    var id: Value {
        value
    }
}

struct SettingsChipsControl<Value: Hashable>: View {
    let field: SettingsField<Value>
    let context: SettingsControlContext
    let choices: [SettingsChoice<Value>]
    var fills = false

    var body: some View {
        HStack(spacing: 5) {
            ForEach(choices) { choice in chip(choice, isSelected: choice.value == field.value) }
        }
        .fixedSize(horizontal: !fills, vertical: false)
    }

    private func chip(_ choice: SettingsChoice<Value>, isSelected: Bool) -> some View {
        Button { context.choose(choice.value, in: field) } label: {
            SettingsChip(title: choice.label, isSelected: isSelected, fills: fills)
        }
        .buttonStyle(.plain)
    }
}

struct SettingsChip: View {
    let title: String
    let isSelected: Bool
    var fills = false

    var body: some View {
        Text(title)
            .fontWeight(.medium)
            .fixedSize()
            .frame(minWidth: 16, maxWidth: fills ? .infinity : nil)
            .padding(.horizontal, fills ? 0 : 8)
            .frame(height: 26)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(
                isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)), in: .rect(cornerRadius: 8)
            )
            .contentShape(.rect)
    }
}

struct SettingsPictureChoicesControl<Value: Hashable, Picture: View>: View {
    let field: SettingsField<Value>
    let context: SettingsControlContext
    let choices: [SettingsChoice<Value>]
    var showsLabels = true
    @ViewBuilder let picture: (Value, Bool) -> Picture

    var body: some View {
        HStack(spacing: 8) {
            ForEach(choices) { choice in
                let isSelected = choice.value == field.value
                Button { context.choose(choice.value, in: field) } label: {
                    VStack(spacing: 7) {
                        picture(choice.value, isSelected)
                        if showsLabels {
                            Text(choice.label).font(.callout).fontWeight(isSelected ? .semibold : .regular).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 9)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .background(
                        isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.07)),
                        in: .rect(cornerRadius: 13)
                    )
                    .contentShape(.rect(cornerRadius: 13))
                }
                .buttonStyle(.plain)
                .help(choice.label)
            }
        }
    }
}
