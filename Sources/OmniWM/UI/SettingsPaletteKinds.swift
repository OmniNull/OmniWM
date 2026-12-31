// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMLauncherSPI
import SwiftUI

struct SettingsPaletteKinds: View {
    let context: SettingsControlContext

    private var palette: CommandPaletteSettings {
        context.settings.commandPalette
    }

    private var ordered: [CommandPaletteMode] {
        palette.searchedModes + CommandPaletteMode.allCases.filter { !palette.searchedModes.contains($0) }
    }

    var body: some View {
        let isTogether = palette.unifiedSearch
        HStack {
            Text(isTogether ? "Drag to change the order." : "Choose what to include when searching everything.")
                .foregroundStyle(.secondary)
            Spacer()
            Text("Together").frame(width: 70)
            Text("On").frame(width: 70)
        }
        .font(.caption)
        ForEach(ordered, id: \.self, content: row)
        SettingsCaption(
            "Menu reads the menus of the app in front each time. Clipboard needs clipboard history, which you turn on in the palette."
        )
    }

    private func row(_ mode: CommandPaletteMode) -> some View {
        let index = palette.searchedModes.firstIndex(of: mode)
        let isOff = !palette.isModeEnabled(mode)
        let movable = index != nil && !isOff
        return HStack(spacing: 10) {
            if movable {
                SettingsGrip()
                    .frame(width: 22, height: 28)
                    .foregroundStyle(.tertiary)
                    .contentShape(.rect)
                    .draggable(mode.rawValue)
            } else {
                SettingsGrip().frame(width: 22, height: 28).hidden()
            }
            CommandPaletteModeIcon(mode: mode, pointSize: 13).frame(width: 20)
            Text(mode.localizedDisplayName)
            Spacer()
            Toggle("Together", isOn: Binding(
                get: { index != nil }, set: { setSearched($0, for: mode) }
            ))
            .disabled(isOff)
            .frame(width: 70)
            .settingsField(.commandPaletteSearchedModes, row: mode.rawValue)
            Toggle("On", isOn: Binding(get: { !isOff }, set: { setEnabled($0, for: mode) }))
                .frame(width: 70)
                .settingsField(.commandPaletteDisabledModes, row: mode.rawValue)
        }
        .settingsSwitch()
        .frame(minHeight: 30)
        .contentShape(.rect)
        .dropDestination(for: String.self, isEnabled: movable) { items, _ in
            guard let dragged = items.first.flatMap(CommandPaletteMode.init(rawValue:)),
                  palette.isModeEnabled(dragged) else { return }
            withAnimation(.snappy) { editSearch { palette.moveSearchedMode(dragged, toPositionOf: mode) } }
        }
        .dropConfiguration { .init(operation: $0.localSession == nil ? .forbidden : .move) }
        .contextMenu {
            if movable {
                Button("Move Up") { editSearch { palette.moveSearchedMode(mode, by: -1) } }
                    .disabled(index == 0)
                Button("Move Down") { editSearch { palette.moveSearchedMode(mode, by: 1) } }
                    .disabled(index == palette.searchedModes.count - 1)
            }
        }
    }

    func setEnabled(_ enabled: Bool, for mode: CommandPaletteMode) {
        let field = context.everywhere(palette, \.disabledModes, field: .init(.commandPaletteDisabledModes))
        guard palette.isModeEnabled(mode) != enabled else { return }
        context.change(field) {
            if enabled { palette.disabledModes.removeAll { $0 == mode } }
            else { palette.disabledModes.append(mode) }
        }
    }

    func setSearched(_ searched: Bool, for mode: CommandPaletteMode) {
        guard palette.isModeEnabled(mode) else { return }
        editSearch { palette.setMode(mode, searched: searched) }
    }

    private func editSearch(_ edit: () -> Void) {
        let field = context.everywhere(palette, \.searchedModes, field: .init(.commandPaletteSearchedModes))
        context.change(field, edit)
    }
}

struct CommandPaletteModeIcon: View {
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
