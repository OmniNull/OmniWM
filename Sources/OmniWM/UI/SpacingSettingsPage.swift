// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct SpacingSettingsPage: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    @Environment(SettingsNavigationModel.self) private var navigation: SettingsNavigationModel?
    @State private var localDisplay: MonitorOverrideTarget.ID?
    @State private var localFullscreenPreview = false
    @State private var connectedMonitors: [Monitor] = Monitor.current()
    @FocusState private var focusedField: SpacingSettingsField?

    private struct Scope {
        let target: MonitorOverrideTarget?
        let overrides: MonitorGapSettings?

        var rowID: String? {
            overrides?.id.uuidString
        }
    }

    private var displaySelection: Binding<MonitorOverrideTarget.ID?> {
        if let navigation { return Bindable(navigation).spacingDisplay }
        return $localDisplay
    }

    var body: some View {
        let choices = MonitorOverrideTarget.choices(
            monitors: connectedMonitors,
            layers: [settings.gaps.monitorOverrides]
        )
        let selection = displaySelection
        let target = choices.first { $0.id == selection.wrappedValue }
        let scope = Scope(target: target, overrides: target?.settings(in: settings.gaps.monitorOverrides))
        let display = target == nil ? connectedMonitors.first(where: \.isMain) : target?.monitor
        let menuBarInset = display.map { max(0, $0.frame.maxY - $0.visibleFrame.maxY) } ?? 0

        GeometryReader { geometry in
            let wide = geometry.size.width >= 680
            VStack(alignment: .leading, spacing: 12) {
                scopePicker(scope, choices: choices, selection: selection, wide: wide)
                ScrollView {
                    spacingContent(scope, width: geometry.size.width, wide: wide, menuBarInset: menuBarInset)
                        .padding(3)
                }
            }
        }
        .onAppear { connectedMonitors = Monitor.current() }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            connectedMonitors = Monitor.current()
        }
        .onChange(of: choices.map(\.id), initial: true) { _, ids in
            if let selected = selection.wrappedValue, !ids.contains(selected) { selection.wrappedValue = nil }
        }
        .onChange(of: navigation?.searchReveal, initial: true) { _, reveal in
            guard let reveal, reveal.route.section == .layouts, reveal.route.tab == "spacing",
                  let anchor = reveal.route.anchor, let field = SpacingSettingsField(rawValue: anchor)
            else { return }
            Task { @MainActor in
                guard navigation?.searchReveal == reveal else { return }
                focusedField = field
            }
        }
        .onChange(of: settings.gaps.export()) { oldValue, newValue in
            if oldValue.size != newValue.size { controller.setGapSize(newValue.size) }
            if oldValue.outer != newValue.outer || oldValue.fullscreenUsesOuterGaps != newValue
                .fullscreenUsesOuterGaps
            {
                controller.updateMonitorGapSettings()
            }
        }
    }

    private func scopePicker(
        _ scope: Scope,
        choices: [MonitorOverrideTarget],
        selection: Binding<MonitorOverrideTarget.ID?>,
        wide: Bool
    ) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(
            alignment: .leading,
            spacing: 8
        ))
        return GroupBox {
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Editing spacing for").font(.headline)
                    SettingsCaption(
                        scope.target == nil
                            ? "Global defaults. Display overrides take precedence."
                            : "Inherited values use the All Displays defaults."
                    )
                    if scope.target?.monitor == nil, scope.target != nil {
                        Text("Disconnected").font(.caption).foregroundStyle(.secondary)
                    }
                    if let identifier = scope.target?.savedIdentifier { savedIdentifier(identifier) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if let target = scope.target {
                        Button("Reset Spacing Overrides") {
                            target.store(nil, in: &settings.gaps.monitorOverrides)
                            controller.updateMonitorGapSettings()
                        }
                        .help("Reset spacing for \(target.name) to global defaults")
                        .disabled(scope.overrides == nil)
                        .settingsField(.monitorGapOverrides, row: scope.rowID)
                    }
                    MonitorOverridePicker(
                        title: "Editing spacing for", allDisplays: "All Displays", choices: choices,
                        selection: selection
                    )
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: scope.target == nil ? 180 : 290)
                }
            }
        }
    }

    private func spacingContent(_ scope: Scope, width: CGFloat, wide: Bool, menuBarInset: CGFloat) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        let gaps = resolvedGaps(in: scope)
        let fullscreen = navigation.map { Bindable($0).spacingFullscreenPreview } ?? $localFullscreenPreview
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                SpacingSettingsPreview(gaps: gaps, menuBarInset: menuBarInset, fullscreen: fullscreen)
                    .frame(width: wide ? width * 0.44 : nil)
                VStack(alignment: .leading, spacing: 12) {
                    GroupBox("Window spacing") {
                        numberField(
                            .inner,
                            in: scope,
                            paths: (\.size, \.innerGap),
                            globalField: SettingsFieldID.gapsSize,
                            field: .init(.monitorGapOverrides, row: scope.rowID, leaf: "innerGap"),
                            range: 0 ... 32
                        )
                    }
                    .id("Layout")
                    outerMargins(in: scope)
                    topCaption(gaps.outerGapTop, menuBarInset: menuBarInset, hasDisplay: scope.target?.monitor != nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            fullscreenField(in: scope)
        }
    }

    private func outerMargins(in scope: Scope) -> some View {
        GroupBox("Outer margins") {
            VStack(spacing: 5) {
                numberField(
                    .top,
                    in: scope,
                    paths: (\.outerGapTop, \.outerGapTop),
                    globalField: SettingsFieldID.gapsOuterTop,
                    field: .init(.monitorGapOverrides, row: scope.rowID, leaf: "outerGapTop")
                )
                Divider()
                numberField(
                    .right,
                    in: scope,
                    paths: (\.outerGapRight, \.outerGapRight),
                    globalField: SettingsFieldID.gapsOuterRight,
                    field: .init(.monitorGapOverrides, row: scope.rowID, leaf: "outerGapRight")
                )
                Divider()
                numberField(
                    .bottom,
                    in: scope,
                    paths: (\.outerGapBottom, \.outerGapBottom),
                    globalField: SettingsFieldID.gapsOuterBottom,
                    field: .init(.monitorGapOverrides, row: scope.rowID, leaf: "outerGapBottom")
                )
                Divider()
                numberField(
                    .left,
                    in: scope,
                    paths: (\.outerGapLeft, \.outerGapLeft),
                    globalField: SettingsFieldID.gapsOuterLeft,
                    field: .init(.monitorGapOverrides, row: scope.rowID, leaf: "outerGapLeft")
                )
            }
        }
        .id("Outer Margins")
    }

    private func numberField(
        _ setting: SpacingSettingsField,
        in scope: Scope,
        paths: (
            global: ReferenceWritableKeyPath<GapSettings, Double>,
            display: WritableKeyPath<MonitorGapSettings, Double?>
        ),
        globalField: SettingsFieldID,
        field: SettingsFieldMark,
        range: ClosedRange<Double> = 0 ... 64
    ) -> some View {
        SpacingSettingsNumberField(
            field: setting, value: binding(paths.global, override: paths.display, in: scope), range: range,
            source: overrideSource(paths.display, in: scope), focus: $focusedField
        )
        .id(scope.target?.id)
        .settingsField(scope.target == nil ? SettingsFieldMark(globalField) : field)
        .overlay(searchHighlight(for: setting))
        .id(setting.rawValue)
    }

    private func fullscreenField(in scope: Scope) -> some View {
        let field = SpacingSettingsField.fullscreen
        let source = overrideSource(\.fullscreenUsesOuterGaps, in: scope)
        let card = GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(field.title)
                        .font(.body.weight(.medium))
                        .accessibilityHidden(true)
                    Spacer(minLength: 12)
                    source?.badge
                    Toggle(
                        field.title,
                        isOn: binding(\.fullscreenUsesOuterGaps, override: \.fullscreenUsesOuterGaps, in: scope)
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityLabel(source?.accessibilityLabel(for: field.title) ?? field.title)
                    .focused($focusedField, equals: field)
                    source?.resetButton(for: field.title)
                }
                SettingsCaption(
                    "Also applies to the Single Window ‘Full Screen’ fit. macOS Full Screen uses system geometry."
                )
            }
        }
        return Group {
            if scope.target != nil {
                card.settingsField(.monitorGapOverrides, row: scope.rowID, leaf: "fullscreenUsesOuterGaps")
            } else {
                card.settingsField(.gapsFullscreenUsesOuterGaps)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(searchHighlight(for: field))
        .id(SpacingSettingsField.fullscreen.rawValue)
    }

    private func searchHighlight(for field: SpacingSettingsField) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.accentColor.opacity(navigation?.searchAnchor == field.rawValue ? 0.8 : 0), lineWidth: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func topCaption(_ top: CGFloat, menuBarInset: CGFloat, hasDisplay: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            SettingsCaption("Top is measured from the display’s physical top edge.")
            if hasDisplay {
                let belowMenuBar = normalizedTopStrut(top: top, menuBarInset: menuBarInset, reservedTopInset: 0)
                let format = FloatingPointFormatStyle<Double>.number
                SettingsCaption(
                    "\(Double(top).formatted(format)) pt leaves \(Double(belowMenuBar).formatted(format)) pt below this display’s menu bar."
                )
            }
        }
    }

    private func resolvedGaps(in scope: Scope) -> ResolvedGapSettings {
        let gaps = settings.gaps
        return ResolvedGapSettings(
            innerGap: gaps.resolvedInnerGap(scope.overrides?.innerGap),
            outerGapLeft: CGFloat(scope.overrides?.outerGapLeft ?? gaps.outerGapLeft),
            outerGapRight: CGFloat(scope.overrides?.outerGapRight ?? gaps.outerGapRight),
            outerGapTop: CGFloat(scope.overrides?.outerGapTop ?? gaps.outerGapTop),
            outerGapBottom: CGFloat(scope.overrides?.outerGapBottom ?? gaps.outerGapBottom),
            fullscreenUsesOuterGaps: scope.overrides?.fullscreenUsesOuterGaps ?? gaps.fullscreenUsesOuterGaps
        )
    }

    private func binding<Value: Equatable>(
        _ key: ReferenceWritableKeyPath<GapSettings, Value>,
        override: WritableKeyPath<MonitorGapSettings, Value?>,
        in scope: Scope
    ) -> Binding<Value> {
        let gaps = settings.gaps
        return Binding(get: {
            scope.target?.settings(in: gaps.monitorOverrides)?[keyPath: override] ?? gaps[keyPath: key]
        }, set: { value in
            if let target = scope.target {
                let current = target.settings(in: gaps.monitorOverrides)?[keyPath: override] ?? gaps[keyPath: key]
                guard value != current else { return }
                updateGapSetting(for: target) { $0[keyPath: override] = value }
            } else if gaps[keyPath: key] != value {
                gaps[keyPath: key] = value
            }
        })
    }

    private func overrideSource<Value>(
        _ key: WritableKeyPath<MonitorGapSettings, Value?>,
        in scope: Scope
    ) -> SpacingSettingsOverride? {
        guard let target = scope.target else { return nil }
        guard scope.overrides?[keyPath: key] != nil else { return SpacingSettingsOverride(reset: nil) }
        return SpacingSettingsOverride(reset: {
            updateGapSetting(for: target) { $0[keyPath: key] = nil }
        })
    }

    private func updateGapSetting(for monitor: MonitorOverrideTarget, _ update: (inout MonitorGapSettings) -> Void) {
        var row = monitor.settings(in: settings.gaps.monitorOverrides) ?? MonitorGapSettings(monitorName: monitor.name)
        update(&row)
        monitor.store(row.hasOverrides ? row : nil, in: &settings.gaps.monitorOverrides)
        controller.updateMonitorGapSettings()
    }
}

extension SpacingSettingsPage {
    private func savedIdentifier(_ identifier: String) -> some View {
        Text(verbatim: identifier)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .help(identifier)
    }
}
