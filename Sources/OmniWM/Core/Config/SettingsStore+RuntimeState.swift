// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension SettingsStore {
    var runtimeStateDirectory: URL {
        runtimeState.directoryURL
    }

    var commandPaletteApplicationsViewStyle: LauncherViewStyle {
        get { runtimeState.commandPaletteViewStyle(for: .applications) }
        set { runtimeState.setCommandPaletteViewStyle(newValue, for: .applications) }
    }

    var commandPaletteFilesViewStyle: LauncherViewStyle {
        get { runtimeState.commandPaletteViewStyle(for: .files) }
        set { runtimeState.setCommandPaletteViewStyle(newValue, for: .files) }
    }

    func recordLauncherLaunch(targetID: String, query: String, displayName: String? = nil) {
        runtimeState.recordLauncherLaunch(
            targetID: targetID,
            displayName: displayName ?? URL(fileURLWithPath: targetID).lastPathComponent,
            query: query
        )
    }

    func launcherShortcutTarget(for query: String) -> String? {
        runtimeState.launcherShortcutTarget(for: query)
    }

    func launcherLaunches(for targetID: String) -> [LauncherLaunch] {
        runtimeState.launcherLaunches(for: targetID)
    }

    var launcherLaunchesSnapshot: [String: [LauncherLaunch]] {
        runtimeState.launcherLaunchesSnapshot
    }

    func recordUnifiedSearchPick(query: String, key: UnifiedSearchPickKey) {
        runtimeState.recordUnifiedSearchPick(query: query, key: key)
    }

    func unifiedSearchLearnedPicks(for query: String) -> [UnifiedSearchPickKey] {
        runtimeState.unifiedSearchLearnedPicks(for: query)
    }

    func clearUnifiedSearchPickHistory() {
        runtimeState.clearUnifiedSearchPickHistory()
    }

    var launcherHiddenSuggestions: Set<String> {
        get { runtimeState.launcherHiddenSuggestions }
        set { runtimeState.launcherHiddenSuggestions = newValue }
    }

    func loadPersistedWindowRestoreCatalog() -> PersistedWindowRestoreCatalog {
        runtimeState.windowRestoreCatalog ?? .empty
    }

    func savePersistedWindowRestoreCatalog(_ catalog: PersistedWindowRestoreCatalog) {
        runtimeState.windowRestoreCatalog = catalog.entries.isEmpty ? nil : catalog
    }

    var appVolumes: [String: AppVolumeSetting] {
        get { runtimeState.appVolumes }
        set { runtimeState.appVolumes = newValue }
    }
}

extension SettingsStore {
    func hasAnsweredDisplayArrangement(for desk: [DisplayPosition]) -> Bool {
        runtimeState.hasAnsweredDisplayArrangement(desk.signature)
    }

    func answerDisplayArrangement(for desk: [DisplayPosition]) {
        runtimeState.answerDisplayArrangement(desk.signature)
    }
}
