// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SavedBarOverridesSection: View {
    let title: String
    let row: MonitorBarSettings
    var shared = false
    let reset: (String?, (@MainActor (inout MonitorBarSettings) -> Void)?) -> Void

    var body: some View {
        Section(title) {
            ForEach(MonitorBarSettings.flagKeys, id: \.key) { key, path in
                setting(key, path) { $0 ? String(localized: "On") : String(localized: "Off") }
            }
            ForEach(MonitorBarSettings.numberKeys, id: \.key) { entry in
                setting(entry.key, entry.path) { $0.formatted() }
            }
            setting("notchMode", \.notchMode) { $0.displayName }
            setting("fillLeftOfNotchWidth", \.fillLeftOfNotchWidth) { $0.displayName }
            setting("fullWidthNotchMode", \.fullWidthNotchMode) { $0.displayName }
            setting("position", \.position) { $0.displayName }
            setting("windowLevel", \.windowLevel) { $0.displayName }
            Button("Reset Display Overrides") { reset(nil, nil) }
                .settingsField(shared ? .init(.monitorBarOverrides, row: row.id.uuidString) : nil)
        }
    }

    @ViewBuilder private func setting<Value>(
        _ key: String,
        _ path: WritableKeyPath<MonitorBarSettings, Value?>,
        format: (Value) -> String
    ) -> some View {
        if let value = row[keyPath: path] {
            let label = ShellDesktopWriteTitle.setting(key)
            LabeledContent {
                HStack {
                    Text(format(value))
                    ResetIconButton(title: String(localized: "Reset \(label)")) {
                        reset(key) { $0[keyPath: path] = nil }
                    }
                }
            } label: { Text(label) }
                .settingsField(shared ? .init(.monitorBarOverrides, row: row.id.uuidString, leaf: key) : nil)
        }
    }
}
