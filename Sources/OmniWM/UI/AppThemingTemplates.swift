// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct AppThemingTemplates: View {
    @Bindable var settings: AppThemingSettings
    let controller: WMController
    let paths: [String: [String]]
    @Binding var editing: SettingsExport.AppTheming.Custom?
    let onReplace: (SettingsExport.AppTheming.Custom) -> Void

    var body: some View {
        Group {
            SettingsCaption(
                "A template becomes one file in ~/.config or ~/Library/Application Support, with the colors filled in."
            )
            ForEach(settings.values.custom) { custom in
                Divider()
                row(custom)
            }
            Button("Add a Template…") {
                editing = SettingsExport.AppTheming.Custom(name: "", template: "", output: "")
            }
            .settingsField(.appThemingCustom)
            AppThemingPlaceholderHelp()
        }
    }

    private func row(_ custom: SettingsExport.AppTheming.Custom) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle(isOn: enabled(custom.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: custom.name)
                        SettingsCaption(reloadText(custom))
                    }
                }
                .settingsField(.appThemingCustom, row: custom.id, leaf: "enabled")
                Button("Edit…") { editing = custom }
                    .settingsField(.appThemingCustom, row: custom.id)
                Button(role: .destructive) {
                    settings.values.custom.removeAll { $0.id == custom.id }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(Text("Remove"))
                .settingsField(.appThemingCustom, row: custom.id)
            }
            HStack(spacing: 6) {
                Image(systemName: "text.page").foregroundStyle(.secondary)
                Text(verbatim: custom.template).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
            }
            AppThemingPaths(paths: paths[custom.targetID] ?? [])
            if custom.enabled {
                AppThemingStatus(result: controller.appThemeService?.results[custom.targetID]) { onReplace(custom) }
            }
        }
        .padding(.vertical, 2)
    }

    private func reloadText(_ custom: SettingsExport.AppTheming.Custom) -> String {
        switch custom.reload {
        case .none: "Writes the file only"
        case .ghostty: "Then reloads Ghostty"
        case .kitty: "Then reloads kitty"
        }
    }

    private func enabled(_ id: String) -> Binding<Bool> {
        Binding(
            get: { settings.values.custom.first { $0.id == id }?.enabled ?? false },
            set: { value in
                guard let index = settings.values.custom.firstIndex(where: { $0.id == id }) else { return }
                settings.values.custom[index].enabled = value
            }
        )
    }
}
