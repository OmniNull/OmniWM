// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MonitorOverridePicker: View {
    let title: String
    let allDisplays: String
    let choices: [MonitorOverrideTarget]
    @Binding var selection: MonitorOverrideTarget.ID?

    var body: some View {
        let labels = MonitorSettingsTabModel.displayLabels(for: choices.compactMap(\.monitor))
        Picker(title, selection: $selection) {
            Text(allDisplays).tag(nil as MonitorOverrideTarget.ID?)
            if !choices.isEmpty { Divider() }
            ForEach(choices) { choice in
                Text(Self.label(for: choice, in: choices, labels: labels)).tag(Optional(choice.id))
            }
        }
        .onChange(of: choices.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
    }

    static func label(
        for choice: MonitorOverrideTarget,
        in choices: [MonitorOverrideTarget],
        labels: [Monitor.ID: MonitorDisplayLabel]
    ) -> String {
        if let monitor = choice.monitor {
            let name = labels[monitor.id]?.badgeText.map { "\(monitor.name) \($0)" } ?? monitor.name
            return monitor.isMain ? "\(name) (Main)" : name
        }
        var name = choice.name
        if let identity = choice.savedIdentifier,
           choices.contains(where: { $0.id != choice.id && $0.monitor == nil && $0.name == name })
        {
            name += " · " + identity
        }
        return "\(name) (Disconnected)"
    }
}
