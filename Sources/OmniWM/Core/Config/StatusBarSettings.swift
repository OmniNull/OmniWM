// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

@MainActor @Observable
final class StatusBarSettings {
    private nonisolated static let defaults = SettingsExport.StatusBar.defaults()
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private(set) var workspaceBadgesEnabled =
        (StatusBarSettings.defaults.enabled ?? true) && (StatusBarSettings.defaults.pillStyle ?? false)
            && (StatusBarSettings.defaults.showStateBadges ?? true)

    var showWorkspaceName = StatusBarSettings.defaults.showWorkspaceName {
        didSet { onChange?() }
    }

    var showAppNames = StatusBarSettings.defaults.showAppNames {
        didSet { onChange?() }
    }

    var useWorkspaceId = StatusBarSettings.defaults.useWorkspaceId {
        didSet { onChange?() }
    }

    var showIcon = StatusBarSettings.defaults.showIcon ?? true {
        didSet { onChange?() }
    }

    var showLayout = StatusBarSettings.defaults.showLayout ?? false {
        didSet { onChange?() }
    }

    var enabled = StatusBarSettings.defaults.enabled ?? true {
        didSet { updateWorkspaceBadges() }
    }

    var pillStyle = StatusBarSettings.defaults.pillStyle ?? false {
        didSet { updateWorkspaceBadges() }
    }

    var showAllMonitors = StatusBarSettings.defaults.showAllMonitors ?? false {
        didSet { onChange?() }
    }

    var showStateBadges = StatusBarSettings.defaults.showStateBadges ?? true {
        didSet { updateWorkspaceBadges() }
    }

    var showsWorkspace: Bool {
        pillStyle || showWorkspaceName
    }

    private func updateWorkspaceBadges() {
        workspaceBadgesEnabled = enabled && pillStyle && showStateBadges
        onChange?()
    }

    func export() -> SettingsExport.StatusBar {
        SettingsExport.StatusBar(
            showWorkspaceName: showWorkspaceName,
            showAppNames: showAppNames,
            useWorkspaceId: useWorkspaceId,
            showIcon: showIcon,
            showLayout: showLayout,
            enabled: enabled,
            pillStyle: pillStyle,
            showAllMonitors: showAllMonitors,
            showStateBadges: showStateBadges
        )
    }

    func apply(_ values: SettingsExport.StatusBar) {
        showWorkspaceName = values.showWorkspaceName
        showAppNames = values.showAppNames
        useWorkspaceId = values.useWorkspaceId
        showIcon = values.showIcon ?? true
        showLayout = values.showLayout ?? false
        enabled = values.enabled ?? true
        pillStyle = values.pillStyle ?? false
        showAllMonitors = values.showAllMonitors ?? false
        showStateBadges = values.showStateBadges ?? true
    }
}
