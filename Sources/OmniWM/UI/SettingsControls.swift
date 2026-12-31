// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension Color {
    static let link = Color(nsColor: .linkColor)
}

extension EnvironmentValues {
    @Entry var settingsFoundAnchor: String?
    @Entry var settingsSelectedDisplay: Binding<MonitorOverrideTarget.ID?>?
    @Entry var settingsIsBrief = false
    @Entry var settingsIsEditing = false
    @Entry var settingsIsCompact = false
}

extension SettingsControlKey {
    @MainActor var resetValue: Double? {
        switch self {
        case .speed: SettingsStore.defaultExport.animationSpeed
        case .dimStrength: (InactiveWindowDimming.default.strength * 100).rounded()
        case .borderFadeTime: FocusBorderFadeDuration.defaultValue * 1000
        default: nil
        }
    }
}

struct SettingsControlView: View {
    let key: SettingsControlKey
    let context: SettingsControlContext
    @Environment(\.settingsIsBrief) private var isBrief

    init(key: SettingsControlKey, context: SettingsControlContext) {
        self.key = key
        self.context = context.control(key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            control.disabled(!context.isActive(key))
            if !isBrief, let caption = key.info.caption {
                SettingsCaption(caption).fixedSize(horizontal: false, vertical: true)
            }
            let exceptions = context.exceptions(to: key)
            if !exceptions.isEmpty { SettingsExceptions(key: key, context: context, displays: exceptions) }
        }
        .help(isBrief ? key.info.caption ?? "" : "")
        .id(context.target?.id)
    }

    @ViewBuilder private var control: some View {
        switch context.value(of: key) {
        case let .toggle(field):
            SettingsControlRow(title: key.title, field: field, context: context) {
                SettingsSwitchControl(title: key.title, field: field, context: context)
            }
        case let .number(field, range, isActive):
            SettingsControlRow(title: key.title, field: field, context: context, isActive: isActive) {
                HStack {
                    if range.isTyped {
                        SettingsNumberField(title: key.title, field: field, context: context, range: range)
                    } else {
                        SettingsSliderControl(title: key.title, field: field, context: context, range: range)
                    }
                    if let value = key.resetValue {
                        ResetIconButton(title: "Reset to Default") { context.choose(value, in: field) }
                    }
                }
            }
        case let .oneWindow(field, modes):
            SettingsOneWindowRow(field: field, context: context, modes: modes)
        case let .columns(field):
            SettingsControlRow(title: key.title, field: field, context: context) {
                SettingsChipsControl(
                    field: field, context: context,
                    choices: (0 ... 5).map { SettingsChoice(value: $0, label: $0 == 0 ? "Off" : $0.formatted()) }
                )
            }
        case let .newColumn(field, column):
            SettingsNewColumnRow(field: field, column: column, context: context)
        case let .centering(field):
            SettingsCenteringRow(field: field, context: context)
        case let .margins(field, edges):
            SettingsMarginsRow(field: field, edges: edges, context: context)
        case let .overscroll(field, strip):
            SettingsOverscrollRow(field: field, strip: strip, context: context)
        case let .widths(widths):
            SettingsWidthsRow(widths: widths, context: context)
        case let .choice(field, _) where key == .switcherLook:
            SettingsSwitcherLooks(field: field, context: context)
        case let .choice(field, labels):
            SettingsControlRow(title: key.title, field: field, context: context) {
                SettingsOptionsControl(title: key.title, field: field, labels: labels, context: context)
            }
        case let .color(value):
            SettingsControlRow(title: key.title, field: value.field, context: context) {
                SettingsColorControl(title: key.title, value: value, context: context)
            }
        case let .gradient(start, end):
            SettingsControlRow(title: key.title, field: start.field.marked(field: .init()), context: context) {
                SettingsGradientControl(start: start, end: end, context: context)
            }
        case let .hint(text):
            Text(text).foregroundStyle(.secondary)
        case .nothing:
            EmptyView()
        }
    }
}

private struct SettingsExceptions: View {
    let key: SettingsControlKey
    let context: SettingsControlContext
    let displays: [MonitorOverrideTarget]
    @Environment(\.settingsSelectedDisplay) private var selection

    var body: some View {
        let names = MonitorSettingsTabModel.displayLabels(for: context.controller.workspaceManager.monitors)
        HStack(spacing: 6) {
            Text(displays.count == 1 ? "Has its own:" : "Have their own:")
            ForEach(displays) { display in
                let name = display.monitor.flatMap { names[$0.id]?.numberedName } ?? display.name
                Button { selection?.wrappedValue = display.id } label: {
                    HStack(spacing: 5) {
                        Text(name)
                        Text(context.targeting(display).value(of: key).summary).foregroundStyle(.primary)
                        if selection != nil {
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(.primary.opacity(0.07), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .disabled(selection == nil)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct SettingsMarginsRow: View {
    let field: SettingsField<SettingsMargins>
    let edges: [SettingsEdge]
    let context: SettingsControlContext
    @Environment(\.settingsFoundAnchor) private var foundAnchor
    @Environment(\.settingsIsBrief) private var isBrief
    @State private var showsEdges = false

    private static let range = SettingsNumberRange(range: 0 ... 64, unit: "px")

    var body: some View {
        let title = SettingsControlKey.margins.title
        VStack(alignment: .leading, spacing: 8) {
            SettingsControlRow(
                title: title, field: field, context: context,
                isExpanded: Binding(get: { isExpanded }, set: { showsEdges = $0 })
            ) {
                if field.value.isEven {
                    SettingsSliderControl(title: title, field: field.map(\.all), context: context, range: Self.range)
                } else {
                    Text(edges.map { $0.field.value.formatted() }.joined(separator: " · "))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Make them equal") {
                        context.change(field) { field.map(\.all).write(field.value.left) }
                    }
                    .controlSize(.small)
                }
            }
            if isExpanded {
                ForEach(edges) { edge in
                    SettingsControlRow(title: edge.name, field: edge.field, context: context) {
                        SettingsSliderControl(title: edge.name, field: edge.field, context: context, range: Self.range)
                    }
                    .padding(.leading, 16)
                }
                if let caption = topCaption {
                    SettingsCaption(caption).padding(.leading, 16)
                }
            }
        }
        .onChange(of: foundAnchor, initial: true) { _, anchor in
            if SettingsControlKey.edges.contains(where: { $0 == anchor }) { showsEdges = true }
        }
    }

    private var isExpanded: Bool {
        showsEdges || !field.value.isEven && !isBrief
    }

    private var topCaption: String? {
        let monitor = context.target?.monitor
            ?? (context.target == nil ? context.controller.workspaceManager.monitors.first(where: \.isMain) : nil)
        guard let monitor else { return nil }
        let menuBar = max(0, monitor.frame.maxY - monitor.visibleFrame.maxY)
        guard menuBar > 0 else { return nil }
        let top = field.value.top
        let left = Int(max(0, top - menuBar))
        return "Top counts from the very top of \(monitor.name): \(Int(top)) px leave \(left) px below the menu bar."
    }
}

private struct SettingsNewColumnRow: View {
    let field: SettingsField<NiriContainerPrimarySpanOverride>
    let column: SettingsNewColumn
    let context: SettingsControlContext

    var body: some View {
        let title = SettingsControlKey.newColumn.title
        VStack(alignment: .leading, spacing: 3) {
            SettingsControlRow(title: title, field: field, context: context) {
                SettingsChipsControl(
                    field: column.mode(field), context: context,
                    choices: SettingsNewColumn.Mode.allCases.map { SettingsChoice(value: $0, label: $0.label) }
                )
                if field.value.customSpan != nil {
                    SettingsNumberField(
                        title: title, field: field.map(\.percent), context: context,
                        range: SettingsNumberRange(range: 5 ... 100, unit: "%")
                    )
                }
            }
            if let caption = column.caption(field.value) { SettingsCaption(caption) }
        }
    }
}

private struct SettingsCenteringRow: View {
    let field: SettingsField<CenterFocusedColumn>
    let context: SettingsControlContext

    var body: some View {
        SettingsControlRow(title: SettingsControlKey.centering.title, field: field, context: context, stacked: true) {
            SettingsPictureChoicesControl(
                field: field, context: context,
                choices: CenterFocusedColumn.choices.map { SettingsChoice(value: $0, label: $0.label) }
            ) { mode, isSelected in
                SettingsCenteringGlyph(mode: mode, isSelected: isSelected)
            }
        }
    }
}

struct SettingsCenteringGlyph: View {
    let mode: CenterFocusedColumn
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0 ..< 3) { index in
                let isFocused = mode == .never ? index == 2 : index == 1
                RoundedRectangle(cornerRadius: 3)
                    .fill(
                        isFocused ? AnyShapeStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                            : AnyShapeStyle(.primary.opacity(0.28))
                    )
                    .frame(width: mode == .always && isFocused ? 17 : 11, height: 22)
            }
        }
    }
}

private struct SettingsOneWindowRow: View {
    let field: SettingsField<SingleWindowFit>
    let context: SettingsControlContext
    let modes: [SingleWindowFit.Mode]

    var body: some View {
        SettingsControlRow(title: "The window", field: field, context: context, stacked: true) {
            SettingsPictureChoicesControl(
                field: field.map(\.mode), context: context,
                choices: modes.map { SettingsChoice(value: $0, label: $0.label) }
            ) { mode, isSelected in
                SettingsWidthGlyph(share: share(mode), isSelected: isSelected)
            }
            if field.value.mode == .widthPercent {
                HStack {
                    Text("Width").foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    SettingsSliderControl(
                        title: "Width", field: field.map(\.widthPercent).number(), context: context,
                        range: SettingsNumberRange(
                            range: Double(SingleWindowFit.widthPercentRange.lowerBound) ...
                                Double(SingleWindowFit.widthPercentRange.upperBound),
                            unit: "%"
                        ),
                        width: 240
                    )
                }
            }
            if field.value.mode == .custom {
                HStack {
                    Text("Size").foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    side(\.width)
                    Text("×").foregroundStyle(.secondary)
                    side(\.height)
                    Text("pt").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func side(_ side: WritableKeyPath<SingleWindowFit, Double>) -> some View {
        let dimension = field.map(side)
        return TextField("Size", value: Binding(
            get: { dimension.value },
            set: { next in
                guard next.isFinite, next > 0, next != dimension.value else { return }
                context.commit(next, to: dimension)
            }
        ), format: .number.grouping(.never))
            .labelsHidden()
            .textFieldStyle(.plain)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(width: 64)
            .settingsNumberBox()
    }

    private func share(_ mode: SingleWindowFit.Mode) -> Double {
        switch mode {
        case .fill: 1
        case .widthPercent: Double(field.value.widthPercent) / 100
        case .custom: 0.7
        case .containerPrimarySpan: 0.4
        }
    }
}

struct SettingsWidthGlyph: View {
    let share: Double
    let isSelected: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary.opacity(0.55)))
            .frame(width: max(5, 30 * share), height: 17)
            .frame(width: 34)
    }
}

private struct SettingsOverscrollRow: View {
    let field: SettingsField<Bool>
    let strip: SettingsField<Double>
    let context: SettingsControlContext

    var body: some View {
        let title = SettingsControlKey.overscroll.title
        VStack(alignment: .leading, spacing: 8) {
            SettingsControlRow(title: title, field: field, context: context) {
                SettingsSwitchControl(title: title, field: field, context: context)
            }
            if field.value || strip.isOwn {
                SettingsControlRow(title: "Of the last window, keep in view", field: strip, context: context) {
                    SettingsSliderControl(
                        title: title, field: strip, context: context,
                        range: SettingsNumberRange(range: 1 ... 100, unit: "%")
                    )
                }
            }
        }
    }
}

private struct SettingsWidthsRow: View {
    let widths: SettingsWidths
    let context: SettingsControlContext

    var body: some View {
        let field = widths.field
        SettingsControlRow(
            title: SettingsControlKey.widthPresets.title, field: field, context: context, stacked: true
        ) {
            HStack(spacing: 8) {
                ForEach(field.value.indices, id: \.self) { index in width(index) }
                Button(action: widths.add) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                }
                .buttonStyle(.plain)
                .help("Add a width")
                Spacer(minLength: 0)
                Button("Reset", action: widths.reset)
                    .disabled(field.value == NiriSettings.defaultContainerPrimarySpanPresets)
            }
            .id(field.value.count)
        }
    }

    private func width(_ index: Int) -> some View {
        HStack(spacing: 2) {
            SettingsNumberField(
                title: SettingsControlKey.widthPresets.title, field: widths.percent(index), context: context,
                range: SettingsNumberRange(range: 5 ... 100, unit: "%")
            )
            .settingsField(.niriContainerPrimarySpanPresets, index: index)
            if widths.field.value.count > SettingsWidths.fewest {
                Button { widths.remove(index) } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove this width")
            }
        }
    }
}
