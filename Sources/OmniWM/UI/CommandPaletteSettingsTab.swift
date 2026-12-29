// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMLauncherSPI
import SwiftUI

struct CommandPaletteSettingsTab: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section("Opening") {
                Toggle("Show Results on Open", isOn: Bindable(settings.commandPalette).openExpanded)
                    .settingsField(.commandPaletteOpenExpanded)
                SettingsCaption(
                    "The palette opens with its results showing, so you can pick one with the arrow keys without typing first."
                )
            }

            Section("Available Modes") {
                ForEach(CommandPaletteMode.allCases, id: \.self) { mode in
                    Toggle(mode.localizedDisplayName, isOn: Binding(
                        get: { !settings.commandPalette.disabledModes.contains(mode) },
                        set: { enabled in
                            if enabled {
                                settings.commandPalette.disabledModes.removeAll { $0 == mode }
                            } else if !settings.commandPalette.disabledModes.contains(mode) {
                                settings.commandPalette.disabledModes.append(mode)
                            }
                        }
                    ))
                    .settingsField(.commandPaletteDisabledModes, row: mode.rawValue)
                }
            }

            Section("Clipboard") {
                Toggle("Paste on Enter", isOn: Bindable(settings.commandPalette).clipboardPasteOnEnter)
                    .settingsField(.commandPaletteClipboardPasteOnEnter)
                SettingsCaption(
                    "For clipboard results in Clipboard mode and Unified Search, Enter pastes into the previous app and Shift+Enter copies. A row click still copies, and the row’s Paste button still pastes."
                )
            }

            Section("Unified Search") {
                Toggle("Enable Unified Search", isOn: Bindable(settings.commandPalette).unifiedSearch)
                    .settingsField(.commandPaletteUnifiedSearch)
                SettingsCaption(
                    "Open Command Palette searches several palette modes at once and shows up to three top hits above the results. Each mode’s own Command Palette shortcut still opens just that mode."
                )
            }

            Section("Searched Modes") {
                ForEach(orderedModes, id: \.self) { mode in
                    modeRow(mode)
                        .disabled(settings.commandPalette.disabledModes.contains(mode))
                        .settingsField(.commandPaletteSearchedModes, row: mode.rawValue)
                }
                SettingsCaption(
                    "Results are grouped in this order. Menu reads the frontmost app’s menus each time the palette opens. Clipboard needs clipboard history."
                )
            }

            Section("Top Hits") {
                Button("Clear Pick History") {
                    settings.clearUnifiedSearchPickHistory()
                }
                SettingsCaption(
                    "Top hits learn from the results you pick in unified search, and from apps and files you open with the Launcher. Clear Pick History forgets windows, commands, and menu items; the Launcher keeps its launch history. Clipboard picks are never remembered."
                )
            }
        }
        .formStyle(.grouped)
    }

    private var orderedModes: [CommandPaletteMode] {
        let searched = settings.commandPalette.searchedModes
        return searched + CommandPaletteMode.allCases.filter { !searched.contains($0) }
    }

    private func modeRow(_ mode: CommandPaletteMode) -> some View {
        let searched = settings.commandPalette.searchedModes
        let index = searched.firstIndex(of: mode)
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .contentShape(Rectangle())
                .opacity(index == nil ? 0 : 1)
                .draggable(mode.rawValue)
                .disabled(index == nil)
                .accessibilityHidden(true)
            Toggle(isOn: Binding(
                get: { index != nil },
                set: { settings.commandPalette.setMode(mode, searched: $0) }
            )) {
                Label {
                    Text(mode.localizedDisplayName)
                } icon: {
                    CommandPaletteModeIcon(mode: mode, pointSize: 13)
                        .frame(width: 20)
                }
            }
            .toggleStyle(.checkbox)
            Spacer()
            Button {
                settings.commandPalette.moveSearchedMode(mode, by: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(index == nil || index == 0)
            .accessibilityLabel("Move \(mode.localizedDisplayName) Up")
            Button {
                settings.commandPalette.moveSearchedMode(mode, by: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(index.map { $0 == searched.count - 1 } ?? true)
            .accessibilityLabel("Move \(mode.localizedDisplayName) Down")
        }
        .buttonStyle(.borderless)
        .dropDestination(for: String.self, isEnabled: index != nil) { items, _ in
            guard let dragged = items.first.flatMap(CommandPaletteMode.init(rawValue:)) else { return }
            settings.commandPalette.moveSearchedMode(dragged, toPositionOf: mode)
        }
        .dropConfiguration { .init(operation: $0.localSession == nil ? .forbidden : .move) }
    }
}

private struct CommandPaletteModeIcon: View {
    @MainActor private static let applicationImage = omniwm_launcher_private_symbol("appstore")

    let mode: CommandPaletteMode
    let pointSize: CGFloat

    var body: some View {
        if mode == .applications, let image = Self.applicationImage {
            Image(nsImage: image.withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium)) ?? image)
                .renderingMode(.template)
        } else {
            Image(systemName: mode.symbolName)
        }
    }
}
