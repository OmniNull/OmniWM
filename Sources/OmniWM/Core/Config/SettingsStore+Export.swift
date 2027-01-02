// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SettingsStore {
    private var exportedScratchpads: SettingsExport.Scratchpads {
        .init(
            labels: scratchpadLabels, autoHide: scratchpadAutoHide,
            backdrop: scratchpadBackdrop == .default ? nil : scratchpadBackdrop
        )
    }

    func toExport() -> SettingsExport {
        var export = SettingsExport(
            hotkeysEnabled: hotkeysEnabled, capsLockTapEnabled: capsLockTapEnabled,
            focus: focus.export(),
            mouseWarp: pointer.export(),
            routing: monitors.export(),
            gaps: gaps.export(),
            niri: niri.export(),
            workspaceConfigurations: workspaces.configurations,
            defaultLayoutType: workspaces.defaultLayoutType,
            borders: borders.export(),
            overview: overview.export(),
            windowSwitcher: windowSwitcher.export(),
            keyboardModes: keyboardModes.export(),
            hotkeyBindings: hotkeyBindings,
            systemHyperTrigger: systemHyperTrigger,
            hyperKeyModifiers: hyperKeyModifiers,
            workspaceBar: workspaceBar.export(),
            island: island.export(),
            scratchpads: exportedScratchpads,
            monitorBarSettings: workspaceBar.monitorOverrides,
            appRules: appRules,
            monitorOrientationSettings: monitors.orientationOverrides,
            monitorNiriSettings: niri.monitorOverrides,
            dwindle: dwindle.export(),
            monitorDwindleSettings: dwindle.monitorOverrides,
            monitorGapSettings: gaps.monitorOverrides.filter(\.hasOverrides),
            monitorBorderSettings: borders.monitorOverrides,
            preventSleepEnabled: preventSleepEnabled,
            updateChecksEnabled: updateChecksEnabled,
            ipcEnabled: ipcEnabled,
            gestures: gestures.export(),
            statusBar: statusBar.export(),
            statusMenu: statusMenu.export(),
            hiddenBar: hiddenBar.export(),
            animationsEnabled: animationsEnabled,
            animationFeel: animationFeel,
            animationSpeed: animationSpeed,
            pausePalettePasteDuringSecureInput: pausePalettePasteDuringSecureInput,
            showSecureInputExplanation: showSecureInputExplanation,
            launcher: launcher,
            commandPalette: commandPalette.export(),
            clipboard: clipboard.export(),
            quakeTerminal: quakeTerminal.export(),
            appTheming: appTheming.export(),
            shellPermissions: shellPermissions.export()
        )
        monitors.exportDisplays(into: &export)
        workspaces.exportBehavior(into: &export)
        exportWindowBehavior(into: &export)
        return export
    }

    private func exportWindowBehavior(into export: inout SettingsExport) {
        export.hotkeySet = hotkeySet
        export.tabRailAppIcons = tabRailAppIcons
        export.tabRailMode = tabRailMode
        export.tabRailPosition = tabRailPosition
        export.tileSettingsWindow = tileSettingsWindow
        export.externalClaimsEnabled = externalClaimsEnabled
        export.slideWorkspaceSwitches = slideWorkspaceSwitches
        export.workspaceSlideDirection = workspaceSlideDirection
    }

    func applyServiceSettings(_ export: SettingsExport) {
        preventSleepEnabled = export.preventSleepEnabled
        updateChecksEnabled = export.updateChecksEnabled
        tileSettingsWindow = export.tileSettingsWindow
        ipcEnabled = export.ipcEnabled
        externalClaimsEnabled = export.externalClaimsEnabled
        gestures.apply(export.gestures)
        statusBar.apply(export.statusBar)
        statusMenu.apply(export.statusMenu)
        hiddenBar.apply(export.hiddenBar)
        animationsEnabled = export.animationsEnabled
        animationFeel = export.animationFeel
        animationSpeed = export.animationSpeed
        slideWorkspaceSwitches = export.slideWorkspaceSwitches
        workspaceSlideDirection = export.workspaceSlideDirection
        pausePalettePasteDuringSecureInput = export.pausePalettePasteDuringSecureInput
        showSecureInputExplanation = export.showSecureInputExplanation
        clipboard.apply(export.clipboard)
        launcher = export.launcher
        commandPalette.apply(export.commandPalette)

        quakeTerminal.apply(export.quakeTerminal, baseline: SettingsStore.defaultExport.quakeTerminal)

        tabRailAppIcons = export.tabRailAppIcons
        tabRailMode = export.tabRailMode
        tabRailPosition = export.tabRailPosition
        shellPermissions.apply(export.shellPermissions)
        appTheming.apply(export.appTheming)
    }
}
