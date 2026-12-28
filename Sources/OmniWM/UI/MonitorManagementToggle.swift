// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MonitorManagementToggle: View {
    let settings: MonitorConfigurationSettings
    let monitor: Monitor
    let connectedMonitors: [Monitor]
    let onChange: () -> Void

    var body: some View {
        Toggle("Manage This Display", isOn: Binding(
            get: { settings.managedDisplays(in: connectedMonitors).contains { $0.id == monitor.id } },
            set: { managed in
                settings.setManaged(managed, for: monitor, among: connectedMonitors)
                onChange()
            }
        ))
        .id("Manage This Display")
        .settingsField(.monitorsUnmanaged)
        .disabled(monitor.isMain)
        SettingsCaption(
            monitor.isMain
                ? "OmniWM always manages the display with the macOS menu bar."
                : "Turn this off to leave the display alone, such as one an automation tool creates. It gets no workspaces, bar or tiling, and its workspaces and windows move to your other displays."
        )
    }
}
