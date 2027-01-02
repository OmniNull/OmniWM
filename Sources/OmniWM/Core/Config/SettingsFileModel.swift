// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SettingsFileModel: Codable, Equatable {
    var general: General
    var focus: SettingsExport.Focus
    var mouseWarp: SettingsExport.MouseWarp
    var routing: SettingsExport.Routing
    var monitors: Monitors?
    var gaps: SettingsExport.Gaps
    var niri: SettingsExport.Niri
    var dwindle: SettingsExport.Dwindle
    var borders: SettingsExport.Borders
    var overview: SettingsExport.Overview
    var windowSwitcher: SettingsExport.WindowSwitcher
    var keyboardModes: SettingsExport.KeyboardModes
    var workspaceBar: SettingsExport.WorkspaceBar
    var island: SettingsExport.Island
    var gestures: SettingsExport.Gestures
    var statusBar: SettingsExport.StatusBar
    var statusMenu: SettingsExport.StatusMenu
    var hiddenBar: SettingsExport.HiddenBar
    var launcher: LauncherConfiguration
    var commandPalette: SettingsExport.CommandPalette
    var clipboard: SettingsExport.Clipboard
    var quakeTerminal: SettingsExport.QuakeTerminal
    var appTheming: SettingsExport.AppTheming
    var scratchpads: SettingsExport.Scratchpads
    var appearance: Appearance
    var hotkeys: [HotkeyBinding]
    var workspaces: [WorkspaceConfiguration]
    var appRules: [AppRule]
    var monitorBarOverrides: [MonitorBarSettings]
    var monitorOrientationOverrides: [MonitorOrientationSettings]
    var monitorNiriOverrides: [MonitorNiriSettings]
    var monitorDwindleOverrides: [MonitorDwindleSettings]
    var monitorGapOverrides: [MonitorGapSettings]
    var monitorBorderOverrides: [MonitorBorderSettings]
    var shellPermissions: ShellPermissionDecisions

    struct General: Codable, Equatable {
        var hotkeysEnabled: Bool
        var hotkeySet: HotkeySet.Directions?
        var hotkeySetModifiers: HotkeySet.Hold?
        var hotkeySetLetters: KeyboardLetters?
        var capsLockTapEnabled: Bool?
        var systemHyperTrigger: SystemHyperTrigger
        var hyperKeyModifiers: HyperKeyModifiers
        var defaultLayoutType: LayoutType
        var preventSleepEnabled: Bool
        var updateChecksEnabled: Bool
        var tileSettingsWindow: Bool?
        var ipcEnabled: Bool
        var externalClaimsEnabled: Bool?
        var animationsEnabled: Bool
        var animationFeel: MotionFeel?
        var animationSpeed: Double?
        var slideWorkspaceSwitches: Bool?
        var workspaceSlideDirection: WorkspaceSlideDirection?
        var focusBorderFadeIn: Bool?
        var focusBorderFadeInDuration: Double?
        var pausePalettePasteDuringSecureInput: Bool?
        var showSecureInputExplanation: Bool?
        var workspaceAutoBackAndForth: Bool?
        var workspaceSwitchWrapAround: Bool?
        var restoreReopenedAppWindows: Bool?
    }

    struct Monitors: Codable, Equatable {
        var arrangeAutomatically: Bool?
        var ranking: [OutputId]?
        var unmanaged: [OutputId]?

        init?(arrangeAutomatically: Bool, ranking: [OutputId], unmanaged: [OutputId]) {
            guard arrangeAutomatically || !ranking.isEmpty || !unmanaged.isEmpty else { return nil }
            self.arrangeAutomatically = arrangeAutomatically ? true : nil
            self.ranking = ranking.isEmpty ? nil : ranking
            self.unmanaged = unmanaged.isEmpty ? nil : unmanaged
        }

        func apply(to export: inout SettingsExport) {
            export.arrangesMonitorsAutomatically = arrangeAutomatically ?? false
            export.monitorRanking = ranking ?? []
            export.unmanagedMonitors = unmanaged ?? []
        }
    }

    struct Appearance: Codable, Equatable {
        var tabRailAppIcons: Bool
        var tabRailMode: TabRailMode
        var tabRailPosition: TabRailPosition
    }
}

extension SettingsFileModel.General {
    fileprivate init(export: SettingsExport) {
        self.init(
            hotkeysEnabled: export.hotkeysEnabled,
            hotkeySet: export.hotkeySet?.directions,
            hotkeySetModifiers: export.hotkeySet?.hold,
            hotkeySetLetters: export.hotkeySet?.letters,
            capsLockTapEnabled: export.capsLockTapEnabled,
            systemHyperTrigger: export.systemHyperTrigger,
            hyperKeyModifiers: export.hyperKeyModifiers,
            defaultLayoutType: export.defaultLayoutType,
            preventSleepEnabled: export.preventSleepEnabled,
            updateChecksEnabled: export.updateChecksEnabled,
            tileSettingsWindow: export.tileSettingsWindow,
            ipcEnabled: export.ipcEnabled,
            externalClaimsEnabled: export.externalClaimsEnabled,
            animationsEnabled: export.animationsEnabled,
            animationFeel: export.animationFeel,
            animationSpeed: AnimationSpeed.normalized(export.animationSpeed),
            slideWorkspaceSwitches: export.slideWorkspaceSwitches,
            workspaceSlideDirection: export.workspaceSlideDirection,
            focusBorderFadeIn: export.focusBorderFadeIn,
            focusBorderFadeInDuration: FocusBorderFadeDuration.normalized(export.focusBorderFadeInDuration),
            pausePalettePasteDuringSecureInput: export.pausePalettePasteDuringSecureInput,
            showSecureInputExplanation: export.showSecureInputExplanation,
            workspaceAutoBackAndForth: export.workspaceAutoBackAndForth,
            workspaceSwitchWrapAround: export.workspaceSwitchWrapAround,
            restoreReopenedAppWindows: export.restoreReopenedAppWindows
        )
    }

    func applyWorkspaceBehavior(to export: inout SettingsExport) {
        export.hotkeySet = hotkeySet.map {
            HotkeySet(directions: $0, hold: hotkeySetModifiers ?? .controlOption, letters: hotkeySetLetters)
        }
        export.tileSettingsWindow = tileSettingsWindow ?? false
        export.externalClaimsEnabled = externalClaimsEnabled ?? SettingsStore.defaultExport.externalClaimsEnabled
        export.slideWorkspaceSwitches = slideWorkspaceSwitches ?? false
        export.workspaceSlideDirection = workspaceSlideDirection ?? .swipe
        export.workspaceAutoBackAndForth = workspaceAutoBackAndForth ?? false
        export.workspaceSwitchWrapAround = workspaceSwitchWrapAround ?? true
        export.restoreReopenedAppWindows = restoreReopenedAppWindows ?? false
        export.focusBorderFadeIn = focusBorderFadeIn ?? false
        export.focusBorderFadeInDuration = FocusBorderFadeDuration.normalized(
            focusBorderFadeInDuration ?? FocusBorderFadeDuration.defaultValue
        )
    }
}

extension SettingsFileModel.Appearance {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tabRailAppIcons = try container.decodeIfPresent(Bool.self, forKey: .tabRailAppIcons) ?? false
        tabRailMode = try container.decodeIfPresent(TabRailMode.self, forKey: .tabRailMode) ?? .reserved
        tabRailPosition = try container.decodeIfPresent(TabRailPosition.self, forKey: .tabRailPosition) ?? .left
    }

    func apply(to export: inout SettingsExport) {
        export.tabRailAppIcons = tabRailAppIcons
        export.tabRailMode = tabRailMode
        export.tabRailPosition = tabRailPosition
    }
}

extension SettingsFileModel {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        general = try container.decode(General.self, forKey: .general)
        KeySymbolMapper.setHyperKeyModifiers(general.hyperKeyModifiers)
        focus = try container.decode(SettingsExport.Focus.self, forKey: .focus)
        focus.edgeNavigationInterval = FocusSettings.normalizedEdgeNavigationInterval(focus.edgeNavigationInterval)
        mouseWarp = try container.decode(SettingsExport.MouseWarp.self, forKey: .mouseWarp)
        routing = try container.decode(SettingsExport.Routing.self, forKey: .routing)
        monitors = try container.decodeIfPresent(Monitors.self, forKey: .monitors)
        gaps = try container.decode(SettingsExport.Gaps.self, forKey: .gaps)
        niri = try container.decode(SettingsExport.Niri.self, forKey: .niri)
        niri.edgeGaps = niri.edgeGaps ?? true
        niri.moveWindowStacksIntoColumn = niri.moveWindowStacksIntoColumn ?? true
        dwindle = try container.decode(SettingsExport.Dwindle.self, forKey: .dwindle)
        borders = try container.decode(SettingsExport.Borders.self, forKey: .borders)
        overview = try container.decode(SettingsExport.Overview.self, forKey: .overview)
        windowSwitcher = try Self.decodeOptionalTable(.windowSwitcher, from: container) ?? .init()
        keyboardModes = try Self.decodeOptionalTable(.keyboardModes, from: container) ?? .init()
        workspaceBar = try container.decode(SettingsExport.WorkspaceBar.self, forKey: .workspaceBar)
        island = try container.decodeIfPresent(SettingsExport.Island.self, forKey: .island) ?? .defaults()
        gestures = try container.decode(SettingsExport.Gestures.self, forKey: .gestures)
        statusBar = try container.decode(SettingsExport.StatusBar.self, forKey: .statusBar)
        statusMenu = try Self.decodeStatusMenu(from: container)
        hiddenBar = try container.decode(SettingsExport.HiddenBar.self, forKey: .hiddenBar)
        launcher = try container.decodeIfPresent(LauncherConfiguration.self, forKey: .launcher) ?? .init()
        commandPalette = try Self.decodeOptionalTable(.commandPalette, from: container) ?? .init()
        clipboard = try container.decode(SettingsExport.Clipboard.self, forKey: .clipboard)
        quakeTerminal = try container.decode(SettingsExport.QuakeTerminal.self, forKey: .quakeTerminal)
        appTheming = try Self.decodeOptionalTable(.appTheming, from: container) ?? .init()
        scratchpads = try container.decode(SettingsExport.Scratchpads.self, forKey: .scratchpads)
        appearance = try container.decode(Appearance.self, forKey: .appearance)
        hotkeys = try Self.decodeHotkeys(from: container)
        workspaces = try container.decode([WorkspaceConfiguration].self, forKey: .workspaces)
        appRules = try container.decode([AppRule].self, forKey: .appRules)
        monitorBarOverrides = try container
            .decodeIfPresent([MonitorBarSettings].self, forKey: .monitorBarOverrides) ?? []
        monitorOrientationOverrides = try container.decodeIfPresent(
            [MonitorOrientationSettings].self,
            forKey: .monitorOrientationOverrides
        ) ?? []
        monitorNiriOverrides = try container
            .decodeIfPresent([MonitorNiriSettings].self, forKey: .monitorNiriOverrides) ?? []
        monitorDwindleOverrides = try container.decodeIfPresent(
            [MonitorDwindleSettings].self,
            forKey: .monitorDwindleOverrides
        ) ?? []
        monitorGapOverrides = try container
            .decodeIfPresent([MonitorGapSettings].self, forKey: .monitorGapOverrides) ?? []
        monitorBorderOverrides = try Self.decodeOptionalTable(.monitorBorderOverrides, from: container) ?? []
        shellPermissions = try container
            .decodeIfPresent(ShellPermissionDecisions.self, forKey: .shellPermissions) ?? ShellPermissionDecisions()
    }
}

extension SettingsFileModel {
    init(export: SettingsExport) {
        general = General(export: export)
        focus = export.focus
        focus.edgeNavigationInterval = FocusSettings.normalizedEdgeNavigationInterval(focus.edgeNavigationInterval)
        mouseWarp = export.mouseWarp
        routing = export.routing
        monitors = Monitors(
            arrangeAutomatically: export.arrangesMonitorsAutomatically,
            ranking: export.monitorRanking, unmanaged: export.unmanagedMonitors
        )
        gaps = export.gaps
        niri = export.niri
        dwindle = export.dwindle
        borders = export.borders
        overview = export.overview
        windowSwitcher = export.windowSwitcher
        keyboardModes = export.keyboardModes
        workspaceBar = export.workspaceBar
        island = export.island
        gestures = export.gestures
        statusBar = export.statusBar
        statusMenu = export.statusMenu
        hiddenBar = export.hiddenBar
        launcher = export.launcher
        commandPalette = export.commandPalette
        clipboard = export.clipboard
        quakeTerminal = export.quakeTerminal
        scratchpads = export.scratchpads
        appearance = Appearance(
            tabRailAppIcons: export.tabRailAppIcons,
            tabRailMode: export.tabRailMode,
            tabRailPosition: export.tabRailPosition
        )
        hotkeys = export.hotkeyBindings
        workspaces = export.workspaceConfigurations
        appRules = export.appRules
        monitorBarOverrides = export.monitorBarSettings
        monitorOrientationOverrides = export.monitorOrientationSettings
        monitorNiriOverrides = export.monitorNiriSettings
        monitorDwindleOverrides = export.monitorDwindleSettings
        monitorGapOverrides = export.monitorGapSettings
        monitorBorderOverrides = export.monitorBorderSettings
        shellPermissions = export.shellPermissions
        appTheming = export.appTheming
    }

    func toSettingsExport() -> SettingsExport {
        var export = SettingsExport(
            hotkeysEnabled: general.hotkeysEnabled, capsLockTapEnabled: general.capsLockTapEnabled ?? true,
            focus: focus,
            mouseWarp: mouseWarp,
            routing: routing,
            gaps: gaps,
            niri: niri,
            workspaceConfigurations: workspaces,
            defaultLayoutType: general.defaultLayoutType,
            borders: borders,
            overview: overviewForExport(),
            windowSwitcher: windowSwitcher,
            keyboardModes: keyboardModes,
            hotkeyBindings: hotkeys,
            systemHyperTrigger: general.systemHyperTrigger,
            hyperKeyModifiers: general.hyperKeyModifiers,
            workspaceBar: workspaceBar,
            island: island,
            scratchpads: scratchpads,
            monitorBarSettings: monitorBarOverrides,
            appRules: appRules,
            monitorOrientationSettings: monitorOrientationOverrides,
            monitorNiriSettings: monitorNiriOverrides,
            dwindle: dwindle,
            monitorDwindleSettings: monitorDwindleOverrides,
            monitorGapSettings: monitorGapOverrides,
            monitorBorderSettings: monitorBorderOverrides,
            preventSleepEnabled: general.preventSleepEnabled,
            updateChecksEnabled: general.updateChecksEnabled,
            ipcEnabled: general.ipcEnabled,
            gestures: gesturesForExport(),
            statusBar: statusBarForExport(),
            statusMenu: statusMenuForExport(),
            hiddenBar: hiddenBar,
            animationsEnabled: general.animationsEnabled,
            animationFeel: general.animationFeel ?? .balanced,
            animationSpeed: AnimationSpeed.normalized(general.animationSpeed ?? 1),
            pausePalettePasteDuringSecureInput: general.pausePalettePasteDuringSecureInput ?? true,
            showSecureInputExplanation: general.showSecureInputExplanation ?? true,
            launcher: launcher,
            commandPalette: commandPalette,
            clipboard: clipboard,
            quakeTerminal: quakeTerminal,
            appTheming: appTheming,
            shellPermissions: shellPermissions
        )
        monitors?.apply(to: &export)
        general.applyWorkspaceBehavior(to: &export)
        appearance.apply(to: &export)
        return export
    }

    private func overviewForExport() -> SettingsExport.Overview {
        var overview = overview
        overview.enabled = overview.enabled ?? true
        overview.matchFocusBorder = overview.matchFocusBorder ?? true
        overview.invertScrollDirection = overview.invertScrollDirection ?? false
        overview.mouseScrollSpeed = overview.mouseScrollSpeed ?? 1
        return overview
    }

    private static func decodeHotkeys(
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> [HotkeyBinding] {
        let persisted = try container.decode([PersistedHotkeyBinding].self, forKey: .hotkeys)
        return try HotkeyBindingRegistry.resolve(persisted)
    }

    private static func decodeStatusMenu(
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> SettingsExport.StatusMenu {
        try container.decodeIfPresent(SettingsExport.StatusMenu.self, forKey: .statusMenu) ?? .defaults()
    }

    private static func decodeOptionalTable<Table: Decodable>(
        _ key: CodingKeys,
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> Table? {
        try container.decodeIfPresent(Table.self, forKey: key)
    }

    private func statusMenuForExport() -> SettingsExport.StatusMenu {
        var statusMenu = statusMenu
        let defaults = SettingsExport.StatusMenu.defaults()
        statusMenu.showControls = statusMenu.showControls ?? defaults.showControls
        statusMenu.showControlHelp = statusMenu.showControlHelp ?? defaults.showControlHelp
        statusMenu.showMenuItems = statusMenu.showMenuItems ?? defaults.showMenuItems
        statusMenu.hiddenControls = statusMenu.hiddenControls ?? defaults.hiddenControls
        statusMenu.hiddenMenuItems = statusMenu.hiddenMenuItems ?? defaults.hiddenMenuItems
        statusMenu.tiles = statusMenu.tiles ?? defaults.tiles
        return statusMenu
    }

    private func statusBarForExport() -> SettingsExport.StatusBar {
        var statusBar = statusBar
        statusBar.showIcon = statusBar.showIcon ?? true
        statusBar.showLayout = statusBar.showLayout ?? false
        statusBar.enabled = statusBar.enabled ?? true
        statusBar.pillStyle = statusBar.pillStyle ?? false
        statusBar.showAllMonitors = statusBar.showAllMonitors ?? false
        statusBar.showStateBadges = statusBar.showStateBadges ?? true
        return statusBar
    }

    private func gesturesForExport() -> SettingsExport.Gestures {
        var gestures = gestures
        gestures.workspaceSwipeEdgeBehavior = gestures.workspaceSwipeEdgeBehavior ?? .cycle
        gestures.workspaceSwipeSensitivity = gestures.workspaceSwipeSensitivity ?? SettingsExport.Gestures
            .defaultWorkspaceSwipeSensitivity
        gestures.overviewGestureEnabled = gestures.overviewGestureEnabled ?? false
        gestures.overviewGestureFingerCount = gestures.overviewGestureFingerCount ?? .four
        gestures.windowMoveEnabled = gestures.windowMoveEnabled ?? false
        gestures.windowMoveFingerCount = gestures.windowMoveFingerCount ?? .four
        gestures.windowResizeEnabled = gestures.windowResizeEnabled ?? false
        gestures.windowResizeFingerCount = gestures.windowResizeFingerCount ?? .three
        gestures.windowMoveSensitivity = gestures.windowMoveSensitivity ?? SettingsExport.Gestures
            .defaultMoveSensitivity
        gestures.windowGestureSensitivity = gestures.windowGestureSensitivity ?? SettingsExport.Gestures
            .defaultResizeSensitivity
        gestures.dwindleGroupDragAcrossDisplays = gestures.dwindleGroupDragAcrossDisplays ?? .group
        gestures.titleBarDoubleClick = gestures.titleBarDoubleClick ?? true
        gestures.mouseMoveModifier = gestures.mouseMoveModifier ?? .off
        gestures.mouseResizeModifier = gestures.mouseResizeModifier ?? .off
        return gestures
    }
}
