// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct DesktopThemeSystemColorsSection: View {
    @Bindable var settings: SettingsStore
    let controller: WMController

    var body: some View {
        Section {
            row("Control Accent", .accent, \.accent, field: .appThemingSystemColorsAccent)
            row("Text Highlight", .highlight, \.highlight, field: .appThemingSystemColorsHighlight)
            row("Manage Icon, Widget and Folder Style", .icons, \.icons, field: .appThemingSystemColorsIcons)
            if controller.desktopThemeSystemColors.results.values.contains(where: {
                if case .failed = $0 { return true }
                return false
            }), let url = URL(string: "x-apple.systempreferences:com.apple.Appearance-Settings.extension") {
                Link("Open Appearance Settings", destination: url)
            }
        } header: {
            Text("macOS Colors")
        } footer: {
            SettingsCaption(
                "Controls use the closest system accent color. Choose the icon style in OmniWM’s Appearance settings."
            )
        }
    }

    @ViewBuilder
    private func row(
        _ title: LocalizedStringKey, _ control: DesktopThemeSystemColors.Control,
        _ path: WritableKeyPath<DesktopThemeSystemColorSettings, Bool>, field: SettingsFieldID
    ) -> some View {
        Toggle(title, isOn: Binding(
            get: { settings.appTheming.values.systemColors[keyPath: path] },
            set: { settings.appTheming.values.systemColors[keyPath: path] = $0 }
        ))
        .settingsField(field)
        if settings.appTheming.values.systemColors[keyPath: path] {
            switch controller.desktopThemeSystemColors.results[control] {
            case let .failed(message): SettingsCaption(message)
            case .applied: SettingsCaption("Applied")
            case nil: EmptyView()
            }
        }
    }
}
