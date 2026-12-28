// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct DwindleSettingsTab: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController

    @State private var selectedMonitor: MonitorOverrideTarget.ID?
    @State private var connectedMonitors: [Monitor] = Monitor.current()

    var body: some View {
        let choices = MonitorOverrideTarget.choices(
            monitors: connectedMonitors,
            layers: [settings.dwindle.monitorOverrides]
        )
        let selected = choices.first { $0.id == selectedMonitor }
        Form {
            MonitorScopeSection(
                selection: $selectedMonitor,
                choices: choices,
                rows: settings.dwindle.monitorOverrides,
                field: .monitorDwindleOverrides,
                reset: { monitor in
                    monitor.store(nil, in: &settings.dwindle.monitorOverrides)
                    controller.updateMonitorDwindleSettings()
                }
            )

            if let monitor = selected {
                MonitorDwindleSettingsSection(
                    settings: settings,
                    controller: controller,
                    monitor: monitor
                )
            } else {
                GlobalDwindleSettingsSection(
                    settings: settings,
                    controller: controller
                )
            }
        }
        .formStyle(.grouped)
        .onAppear { connectedMonitors = Monitor.current() }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            connectedMonitors = Monitor.current()
        }
    }
}

private struct GlobalDwindleSettingsSection: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController

    var body: some View {
        Section("Dwindle Layout") {
            Toggle("Smart Split", isOn: Bindable(settings.dwindle).smartSplit)
                .id("Smart Split")
                .settingsField(.dwindleSmartSplit)
                .onChange(of: settings.dwindle.smartSplit) { _, newValue in
                    controller.updateDwindleConfig(smartSplit: newValue)
                }
            SettingsCaption("Automatically choose split direction")

            Toggle("Move to Root: Stable", isOn: Bindable(settings.dwindle).moveToRootStable)
                .id("Move to Root: Stable")
                .settingsField(.dwindleMoveToRootStable)
            SettingsCaption("Keep window on same screen side when moving to root")

            SettingsSliderRow(
                field: .init(.dwindleDefaultSplitRatio),
                label: "Default Split Ratio",
                value: Bindable(settings.dwindle).defaultSplitRatio,
                range: 0.1 ... 1.9,
                step: 0.1,
                valueText: settings.dwindle.defaultSplitRatio.formatted(.number.precision(.fractionLength(1))),
                valueWidth: 40
            )
            .id("Default Split Ratio")
            .onChange(of: settings.dwindle.defaultSplitRatio) { _, newValue in
                controller.updateDwindleConfig(defaultSplitRatio: CGFloat(newValue))
            }
            SettingsCaption("1.0 = equal split, <1.0 = first smaller, >1.0 = first larger")

            SettingsSliderRow(
                field: .init(.dwindleSplitWidthMultiplier),
                label: "Split Width Multiplier",
                value: Bindable(settings.dwindle).splitWidthMultiplier,
                range: 0.5 ... 2.0,
                step: 0.1,
                valueText: settings.dwindle.splitWidthMultiplier.formatted(.number.precision(.fractionLength(1))),
                valueWidth: 40
            )
            .id("Split Width Multiplier")
            .onChange(of: settings.dwindle.splitWidthMultiplier) { _, newValue in
                controller.updateDwindleConfig(splitWidthMultiplier: CGFloat(newValue))
            }
            SettingsCaption("Affects when to prefer vertical vs horizontal splits")

            SingleWindowFitControls(
                label: "Single Window",
                field: .dwindleSingleWindowFit,
                fit: Binding(
                    get: { settings.dwindle.singleWindowFit },
                    set: {
                        settings.dwindle.singleWindowFit = $0
                        controller.updateDwindleConfig(singleWindowFit: $0)
                    }
                ),
                modes: SingleWindowFit.dwindleModes
            )
            SettingsCaption(
                "How a lone window is sized. Full Screen fills the work area. Width % takes a share of its width, centered at full height. Custom uses a fixed width × height."
            )

            Toggle("Use Global Gap Settings", isOn: Bindable(settings.dwindle).useGlobalGaps)
                .id("Use Global Gap Settings")
                .settingsField(.dwindleUseGlobalGaps)
                .onChange(of: settings.dwindle.useGlobalGaps) { _, _ in
                    controller.updateDwindleConfig()
                }
            SettingsCaption("When enabled, uses the gap values from General settings")

            LabeledContent("Resize Increment") {
                HStack {
                    TextField("Resize Increment", value: Bindable(settings.dwindle).resizeStepPercent, format: .number)
                        .id("Resize Increment")
                        .labelsHidden()
                        .textFieldStyle(.bordered)
                        .frame(width: 48)
                        .multilineTextAlignment(.trailing)
                    Text("%")
                        .foregroundStyle(.secondary)
                }
            }
            .settingsField(.dwindleResizeStepPercent)
        }
        .id("Dwindle Layout")
    }
}

private struct MonitorDwindleSettingsSection: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    let monitor: MonitorOverrideTarget

    private func updateSetting(_ update: (inout MonitorDwindleSettings) -> Void) {
        var ms = monitor
            .settings(in: settings.dwindle.monitorOverrides) ?? MonitorDwindleSettings(monitorName: monitor.name)
        update(&ms)
        monitor.store(ms.hasOverrides ? ms : nil, in: &settings.dwindle.monitorOverrides)
        controller.updateMonitorDwindleSettings()
    }

    var body: some View {
        let existing = monitor.settings(in: settings.dwindle.monitorOverrides)
        let row = existing?.id.uuidString
        let ms = existing ?? MonitorDwindleSettings(monitorName: monitor.name)
        let usesGlobalGaps = ms.useGlobalGaps ?? settings.dwindle.useGlobalGaps

        Section("Dwindle Layout") {
            OverridableToggle(
                field: .init(.monitorDwindleOverrides, row: row, leaf: "smartSplit"),
                label: "Smart Split",
                value: ms.smartSplit,
                globalValue: settings.dwindle.smartSplit,
                onChange: { newValue in updateSetting { $0.smartSplit = newValue } },
                onReset: { updateSetting { $0.smartSplit = nil } }
            )
            SettingsCaption("Automatically choose split direction")

            OverridableSlider(
                field: .init(.monitorDwindleOverrides, row: row, leaf: "defaultSplitRatio"),
                label: "Default Split Ratio",
                value: ms.defaultSplitRatio,
                globalValue: settings.dwindle.defaultSplitRatio,
                range: 0.1 ... 1.9,
                step: 0.1,
                formatter: { $0.formatted(.number.precision(.fractionLength(1))) },
                onChange: { newValue in updateSetting { $0.defaultSplitRatio = newValue } },
                onReset: { updateSetting { $0.defaultSplitRatio = nil } }
            )
            SettingsCaption("1.0 = equal split, <1.0 = first smaller, >1.0 = first larger")

            OverridableSlider(
                field: .init(.monitorDwindleOverrides, row: row, leaf: "splitWidthMultiplier"),
                label: "Split Width Multiplier",
                value: ms.splitWidthMultiplier,
                globalValue: settings.dwindle.splitWidthMultiplier,
                range: 0.5 ... 2.0,
                step: 0.1,
                formatter: { $0.formatted(.number.precision(.fractionLength(1))) },
                onChange: { newValue in updateSetting { $0.splitWidthMultiplier = newValue } },
                onReset: { updateSetting { $0.splitWidthMultiplier = nil } }
            )
            SettingsCaption("Affects when to prefer vertical vs horizontal splits")

            SingleWindowFitControls(
                label: "Single Window",
                field: .monitorDwindleOverrides,
                row: row,
                fit: Binding(
                    get: {
                        monitor.settings(in: settings.dwindle.monitorOverrides)?.singleWindowFit
                            ?? settings.dwindle.singleWindowFit
                    },
                    set: { newValue in updateSetting { $0.singleWindowFit = newValue } }
                ),
                modes: SingleWindowFit.dwindleModes,
                isOverridden: ms.singleWindowFit != nil,
                onReset: { updateSetting { $0.singleWindowFit = nil } }
            )

            OverridableToggle(
                field: .init(.monitorDwindleOverrides, row: row, leaf: "useGlobalGaps"),
                label: "Use Global Gap Settings",
                value: ms.useGlobalGaps,
                globalValue: settings.dwindle.useGlobalGaps,
                onChange: { newValue in updateSetting { $0.useGlobalGaps = newValue } },
                onReset: { updateSetting { $0.useGlobalGaps = nil } }
            )
            SettingsCaption("When enabled, uses the gap values from General settings")
        }
        .id("Dwindle Layout")

        if !usesGlobalGaps || (monitor.monitor == nil && ms.innerGap != nil) {
            Section("Dwindle Gaps") {
                OverridableSlider(
                    field: .init(.monitorDwindleOverrides, row: row, leaf: "innerGap"),
                    label: "Inner Gap",
                    value: ms.innerGap,
                    globalValue: settings.gaps.size,
                    range: 0 ... 32,
                    step: 1,
                    formatter: { "\(Int($0)) px" },
                    onChange: { newValue in updateSetting { $0.innerGap = newValue } },
                    onReset: { updateSetting { $0.innerGap = nil } }
                )
            }
            .id("Dwindle Gaps")
        }
    }
}
