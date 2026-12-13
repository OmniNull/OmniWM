// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMAutomation
import SwiftUI

struct InactiveWindowDimmingSection: View {
    @Bindable var borders: BorderSettings
    let controller: WMController
    @State private var connectedMonitors: [Monitor] = Monitor.current()

    var body: some View {
        Section("Dim Inactive Windows") {
            Toggle("Dim Inactive Windows", isOn: enabledBinding)
                .id("Dim Inactive Windows")
                .settingsField(.bordersInactiveWindowDimmingEnabled)
            if borders.inactiveWindowDimming.enabled {
                Picker("Dim Toward", selection: directionBinding) {
                    Text("Dark").tag(IPCInactiveDimmingDirection.dark)
                    Text("Light").tag(IPCInactiveDimmingDirection.light)
                }
                .pickerStyle(.segmented)
                .id("Dim Toward")
                .settingsField(.bordersInactiveWindowDimmingDirection)
                SettingsSliderRow(
                    field: .init(.bordersInactiveWindowDimmingStrength),
                    label: "Strength",
                    value: strengthBinding,
                    range: InactiveWindowDimming.strengthRange,
                    step: 0.01,
                    valueText: borders.inactiveWindowDimming.strength
                        .formatted(.percent.precision(.fractionLength(0))),
                    resetAction: { _ = controller.performInactiveDimming(.setStrength(defaultStrength)) }
                )
                .id("Strength")
                SettingsCaption(
                    "Moves every window except the focused one toward black or white. Native full screen, "
                        + "utility and Picture in Picture windows keep their brightness."
                )
                displayToggles
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            connectedMonitors = Monitor.current()
        }
    }

    @ViewBuilder
    private var displayToggles: some View {
        let choices = MonitorOverrideTarget.choices(monitors: connectedMonitors, layers: [borders.monitorOverrides])
        let labels = MonitorSettingsTabModel.displayLabels(for: connectedMonitors)
        ForEach(choices) { display in
            let row = display.settings(in: borders.monitorOverrides)?.id.uuidString
            Toggle(
                MonitorOverridePicker.label(for: display, in: choices, labels: labels),
                isOn: dimsBinding(display)
            )
            .settingsField(.monitorBorderOverrides, row: row, leaf: "inactiveWindowDimming")
        }
        SettingsCaption("Turn off a display to keep its windows at full brightness.")
    }

    private var defaultStrength: Double {
        InactiveWindowDimming.default.strength
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { borders.inactiveWindowDimming.enabled },
            set: { _ = controller.performInactiveDimming(.set(enabled: $0)) }
        )
    }

    private var directionBinding: Binding<IPCInactiveDimmingDirection> {
        Binding(
            get: { borders.inactiveWindowDimming.direction },
            set: { _ = controller.performInactiveDimming(.setDirection($0)) }
        )
    }

    private var strengthBinding: Binding<Double> {
        Binding(
            get: { borders.inactiveWindowDimming.strength },
            set: { _ = controller.performInactiveDimming(.setStrength($0)) }
        )
    }

    private func dimsBinding(_ display: MonitorOverrideTarget) -> Binding<Bool> {
        Binding(
            get: { borders.dimsInactiveWindows(on: display) },
            set: { dims in
                borders.setDimsInactiveWindows(dims, on: display)
                controller.borderSettingsChanged()
            }
        )
    }
}
