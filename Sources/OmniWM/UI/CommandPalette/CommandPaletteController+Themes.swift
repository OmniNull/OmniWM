// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension CommandPaletteController {
    func refreshThemePreviews() {
        guard isVisible, let wmController,
              isUnifiedSearch ? unifiedSearchedModes.contains(.themes) : selectedMode == .themes
        else { return }
        let choices = environment.desktopThemeChoices(wmController)
        guard choices != themeChoices else { return }
        finishShellFileIconDemand([])
        themeChoices = choices
        filterInputDidChange()
        publishShellData()
    }

    var matchingThemes: [DesktopThemeChoice] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return themeChoices }
        return themeChoices.filter {
            $0.title.localizedStandardContains(query) || $0.id.localizedStandardContains(query)
        }
    }

    var filteredThemes: [DesktopThemeChoice] {
        guard case let .themes(items) = filteredItems else { return [] }
        return items
    }

    func themeRows(into data: inout ShellCommandPaletteData, limit: Float) {
        let items = filteredThemes
        let ids = items.map { shellRowKey(.theme($0.id)) }
        let selected = selectedItemID.flatMap { ids.firstIndex(of: shellRowKey($0)) }
        let thumbnailPoints: CGFloat = 56
        for index in sliceRows(ids: ids, selectedIndex: selected, limit: limit, into: &data) {
            var row = themeRow(items[index], thumbnailPoints: thumbnailPoints)
            row.selected = index == selected
            data.rows.append(row)
        }
        finishShellFileIconDemand(data.rows, points: thumbnailPoints)
    }

    func themeRow(_ item: DesktopThemeChoice, thumbnailPoints: CGFloat) -> ShellCommandPaletteData.Row {
        let selection = CommandPaletteSelectionID.theme(item.id)
        let credit = item.wallpaperArtist ?? ""
        var row = shellLauncherRow(selection, kind: .theme, title: item.title, subtitle: credit, symbol: "paintpalette")
        row.swatches = item.swatches
        if item.isSelected {
            row.badges = [.init(text: String(localized: "Active"), tone: .accent, symbol: "checkmark")]
        }
        if let wallpaper = item.wallpaper {
            shellFileIcon(
                LauncherFileResult(fileURL: wallpaper, displayName: item.title),
                selection: selection,
                points: thumbnailPoints,
                scale: presentation.panel?.backingScaleFactor ?? 1,
                into: &row
            )
        }
        return row
    }
}
