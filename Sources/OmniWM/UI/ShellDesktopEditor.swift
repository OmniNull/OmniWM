// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation

@MainActor
@Observable
final class ShellDesktopEditor {
    struct StyleCard: Identifiable, Equatable {
        let name: String
        let title: String
        let summary: String
        let active: Bool

        var id: String {
            name
        }
    }

    let configuration: ShellConfigurationCoordinator
    let settings: SettingsStore
    let writes = ShellSettingsWriteQueue()
    let saves: ShellSaves
    @ObservationIgnored let controller: WMController

    private(set) var selectedStyle: String
    private(set) var snapshot: ShellEditorSnapshot?
    private(set) var barSettings = WorkspaceBarSettings()
    private(set) var monitors: [Monitor] = Monitor.current()
    var problem: String?
    var weather: ShellWeatherChoice?

    init(configuration: ShellConfigurationCoordinator, settings: SettingsStore, controller: WMController) {
        self.configuration = configuration
        self.settings = settings
        self.controller = controller
        saves = ShellSaves(configuration)
        selectedStyle = configuration.config.profile
        barSettings = settings.workspaceBar.isolated(profileOverride: configuration.config.barOverride)
    }

    var activeStyle: String {
        configuration.config.profile
    }

    var cards: [StyleCard] {
        configuration.profiles.map {
            StyleCard(
                name: $0, title: configuration.styleTitle($0), summary: configuration.styleSummary($0),
                active: $0 == activeStyle
            )
        }
    }

    func reload() async {
        let style = selectedStyle
        do {
            try await configuration.ensureLoaded()
            let next = try await configuration.editorSnapshot(profile: style)
            guard style == selectedStyle else { return }
            snapshot = next
            barSettings = settings.workspaceBar.isolated(profileOverride: next.config.barOverride)
        } catch is CancellationError {
        } catch {
            guard style == selectedStyle else { return }
            problem = error.localizedDescription
        }
    }

    func follow() async {
        if selectedStyle != activeStyle {
            _ = await writes.drain()
            selectedStyle = activeStyle
            snapshot = nil
        }
        await reload()
    }

    func refreshMonitors(_ current: [Monitor] = Monitor.current()) {
        monitors = current
    }
}
