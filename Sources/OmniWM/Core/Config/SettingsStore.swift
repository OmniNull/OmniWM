// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import OmniWMIPC

@MainActor @Observable
final class SettingsStore {
    nonisolated static let defaultExport = SettingsExport.defaults()
    let focus = FocusSettings()
    let pointer = PointerSettings()
    let monitors = MonitorConfigurationSettings()
    let gaps = GapSettings()
    let niri = NiriSettings()
    let dwindle: DwindlePreferences
    let gestures = GestureSettings()
    let workspaceBar = WorkspaceBarSettings()
    let island = IslandSettings()
    let shellPermissions = ShellPermissionSettings()
    let workspaces = WorkspaceSettings()

    private let persistence: SettingsFilePersistence
    let runtimeState: RuntimeStateStore
    private let autosaveEnabled: Bool
    private(set) var isApplyingExport = false
    @ObservationIgnored private var restoringFormulaDraft = false
    @ObservationIgnored var hasGroupedEdit: Bool?
    private var isApplyingRuntimeState = false
    @ObservationIgnored private var lastEffectiveTrackpadAvailability: Bool?
    @ObservationIgnored private(set) var layoutConfigurationRevision: UInt64 = 0

    var onIPCEnabledChanged: (@MainActor (Bool) -> Void)?
    var onSlideWorkspaceSwitchesChanged: (@MainActor () -> Void)?
    @ObservationIgnored var onPicturesWhileSlidingChanged: (@MainActor (Bool) -> Void)?
    var onShowSecureInputExplanationChanged: (@MainActor (Bool) -> Void)?
    var onExternalSettingsReloaded: (@MainActor () -> Void)?
    var onConfirmedSettingsEdit: (@MainActor () -> Void)?
    var onConfigNoticeChanged: (@MainActor () -> Void)?
    var onConfigScriptNoticeChanged: (@MainActor () -> Void)?
    var onTrackpadGestureAvailabilityChanged: (@MainActor (Bool) -> Void)?
    var onPointerSettingsChanged: (@MainActor () -> Void)?
    var onDynamicHotkeysChanged: (@MainActor () -> Void)?
    var liveWorkspaceNamesForHotkeys: (@MainActor () -> [String])?
    var liveShellNamesForHotkeys: (@MainActor () -> [String])?
    @ObservationIgnored var lastDynamicHotkeys: (inputs: DynamicHotkeyInputs, result: [HotkeyBinding])?
    private(set) var configNotice: SettingsConfigNotice?
    var tomlImportNotice: TOMLImportNotice?
    @ObservationIgnored var configScriptCallbackError: String?
    var configScriptLoadError: String?
    var configScriptShortcutConflicts: ConfigScriptShortcutConflicts?

    var hotkeysEnabled = SettingsStore.defaultExport.hotkeysEnabled {
        didSet { scheduleSave() }
    }

    var capsLockTapEnabled = SettingsStore.defaultExport.capsLockTapEnabled {
        didSet { scheduleSave() }
    }

    let borders = BorderSettings()
    let overview = OverviewSettings()
    let windowSwitcher = WindowSwitcherSettings()
    let keyboardModes = KeyboardModeSettings()
    let commandPalette = CommandPaletteSettings()
    let appTheming = AppThemingSettings()

    var hotkeyBindings = SettingsStore.defaultExport.hotkeyBindings {
        didSet {
            forgetTriggersThatLeftHyper()
            scheduleSave()
        }
    }

    var hotkeySet: HotkeySet? {
        didSet { scheduleSave() }
    }

    var systemHyperTrigger = SettingsStore.defaultExport.systemHyperTrigger {
        didSet { scheduleSave() }
    }

    var hyperKeyModifiersStorage = SettingsStore.defaultExport.hyperKeyModifiers
    @ObservationIgnored var triggersFollowingHyper: [String: HotkeyTrigger] = [:]

    var hyperKeyModifiers: HyperKeyModifiers {
        get { hyperKeyModifiersStorage }
        set { applyHyperKeyModifiers(newValue) }
    }

    private(set) var scratchpadLabels = SettingsStore.normalizedScratchpadLabels(
        SettingsStore.defaultExport.scratchpads.labels
    ) {
        didSet { scheduleSave() }
    }

    var scratchpadAutoHide = SettingsStore.defaultExport.scratchpads.autoHide {
        didSet { scheduleSave() }
    }

    var scratchpadsUntracked: (autoHide: Bool, backdrop: ScratchpadBackdropSettings) {
        (_scratchpadAutoHide, _scratchpadBackdrop)
    }

    var scratchpadBackdrop = ScratchpadBackdropSettings.default {
        didSet { scheduleSave() }
    }

    private static let defaultRuleSet = EffectiveAppRules(configured: SettingsStore.defaultExport.appRules)
    @ObservationIgnored private(set) var ruleSet = SettingsStore.defaultRuleSet

    var appRules = SettingsStore.defaultExport.appRules {
        didSet {
            if appRules != oldValue { ruleSet.setConfiguredRules(appRules) }
            scheduleSave()
        }
    }

    @discardableResult
    func setScriptAppRules(_ rules: [AppRule]) -> Bool {
        ruleSet.setScriptRules(rules, configured: appRules)
    }

    var preventSleepEnabled = SettingsStore.defaultExport.preventSleepEnabled {
        didSet { scheduleSave() }
    }

    var updateChecksEnabled = SettingsStore.defaultExport.updateChecksEnabled {
        didSet { scheduleSave() }
    }

    var tileSettingsWindow = SettingsStore.defaultExport.tileSettingsWindow {
        didSet { scheduleSave() }
    }

    @ObservationIgnored var onExternalClaimsChanged: (@MainActor () -> Void)?
    var externalClaimsEnabled = SettingsStore.defaultExport.externalClaimsEnabled {
        didSet {
            saveChange(\.externalClaimsEnabled, from: oldValue) { _ in
                if !isApplyingExport { onExternalClaimsChanged?() }
            }
        }
    }

    var ipcEnabled = SettingsStore.defaultExport.ipcEnabled {
        didSet { saveChange(\.ipcEnabled, from: oldValue) { onIPCEnabledChanged?($0) } }
    }

    let statusBar = StatusBarSettings()
    let statusMenu = StatusMenuSettings()

    let hiddenBar = HiddenBarSettings()

    var commandPaletteLastMode = RuntimeStateStore.defaultCommandPaletteLastMode {
        didSet { runtimeState.commandPaletteLastMode = commandPaletteLastMode }
    }

    var animationsEnabled = SettingsStore.defaultExport.animationsEnabled {
        didSet { scheduleSave() }
    }

    var animationFeel = SettingsStore.defaultExport.animationFeel {
        didSet { if animationFeel != oldValue { scheduleSave() } }
    }

    var animationSpeed = SettingsStore.defaultExport.animationSpeed {
        didSet {
            let normalized = AnimationSpeed.normalized(animationSpeed)
            guard animationSpeed == normalized else {
                animationSpeed = normalized
                return
            }
            scheduleSave()
        }
    }

    var slideWorkspaceSwitches = SettingsStore.defaultExport.slideWorkspaceSwitches {
        didSet { saveChange(\.slideWorkspaceSwitches, from: oldValue) { _ in onSlideWorkspaceSwitchesChanged?() } }
    }

    var slideWorkspaceSwitchesUntracked: Bool {
        _slideWorkspaceSwitches
    }

    var workspaceSlideDirection = SettingsStore.defaultExport.workspaceSlideDirection {
        didSet { scheduleSave() }
    }

    var pausePalettePasteDuringSecureInput = SettingsStore.defaultExport.pausePalettePasteDuringSecureInput {
        didSet { scheduleSave() }
    }

    var showSecureInputExplanation = SettingsStore.defaultExport.showSecureInputExplanation {
        didSet {
            saveChange(\.showSecureInputExplanation, from: oldValue) { onShowSecureInputExplanationChanged?($0) }
        }
    }

    var launcher = LauncherConfiguration() {
        didSet {
            if launcher.entries != oldValue.entries { reconcileDynamicHotkeys() }
            scheduleSave()
        }
    }

    let clipboard = ClipboardSettings()

    let quakeTerminal = QuakeTerminalSettings()

    var quakeTerminalUseCustomFrame = RuntimeStateStore.defaultQuakeTerminalUseCustomFrame {
        didSet {
            if !quakeTerminalUseCustomFrame, quakeTerminalCustomFrameStorage != nil {
                quakeTerminalCustomFrameStorage = nil
            }
            syncQuakeTerminalCustomFrameToRuntimeState()
        }
    }

    private var quakeTerminalCustomFrameStorage: NSRect? {
        didSet { syncQuakeTerminalCustomFrameToRuntimeState() }
    }

    var quakeTerminalCustomFrame: NSRect? {
        get { quakeTerminalCustomFrameStorage }
        set {
            if let frame = QuakeTerminalGeometryPolicy.normalizedCustomFrame(newValue) {
                quakeTerminalCustomFrameStorage = frame
            } else {
                quakeTerminalCustomFrameStorage = nil
                quakeTerminalUseCustomFrame = false
            }
        }
    }

    var tabRailAppIcons = SettingsStore.defaultExport.tabRailAppIcons {
        didSet { scheduleSave() }
    }

    var tabRailMode = SettingsStore.defaultExport.tabRailMode {
        didSet { scheduleSave() }
    }

    var tabRailModeUntracked: TabRailMode {
        _tabRailMode
    }

    var tabRailPosition = SettingsStore.defaultExport.tabRailPosition {
        didSet { scheduleSave() }
    }

    var tabRailPositionUntracked: TabRailPosition {
        _tabRailPosition
    }

    var monitorSetupStatus = RuntimeStateStore.defaultMonitorSetupStatus {
        didSet { runtimeState.monitorSetupStatus = monitorSetupStatus }
    }

    init(
        persistence: SettingsFilePersistence = SettingsFilePersistence(),
        runtimeState: RuntimeStateStore = RuntimeStateStore(),
        autosaveEnabled: Bool = true
    ) {
        dwindle = DwindlePreferences(gaps: gaps)
        self.persistence = persistence
        self.runtimeState = runtimeState
        self.autosaveEnabled = autosaveEnabled
        commandPaletteLastMode = runtimeState.commandPaletteLastMode
        monitorSetupStatus = runtimeState.monitorSetupStatus
        isApplyingRuntimeState = true
        quakeTerminalCustomFrameStorage = QuakeTerminalGeometryPolicy.normalizedCustomFrame(
            runtimeState.quakeTerminalCustomFrame
        )
        quakeTerminalUseCustomFrame = runtimeState.quakeTerminalUseCustomFrame && quakeTerminalCustomFrameStorage != nil
        isApplyingRuntimeState = false
        syncQuakeTerminalCustomFrameToRuntimeState()

        focus.onChange = { [weak self] in self?.scheduleSave() }
        pointer.onChange = { [weak self] in self?.pointerSettingsDidChange() }
        monitors.onChange = { [weak self] in self?.scheduleSave() }
        gaps.onChange = { [weak self] in self?.layoutConfigurationDidChange() }
        observeNiriSettings()
        dwindle.onChange = { [weak self] in self?.scheduleSave() }
        gestures.onChange = { [weak self] in
            self?.pointerSettingsDidChange()
            self?.notifyTrackpadAvailabilityIfChanged()
        }
        workspaceBar.onChange = { [weak self] in self?.layoutConfigurationDidChange() }
        workspaceBar.onNotificationBadgesChange = { [weak self] in self?.scheduleSave() }
        island.onChange = { [weak self] in self?.scheduleSave() }
        shellPermissions.onChange = { [weak self] in self?.scheduleSave() }
        appTheming.onChange = { [weak self] in self?.scheduleSave() }
        workspaces.onChange = { [weak self] in self?.workspacesDidChange(configuredNamesChanged: $0) }
        borders.onChange = { [weak self] in self?.layoutConfigurationDidChange() }
        overview.onChange = { [weak self] in
            self?.scheduleSave()
            self?.notifyTrackpadAvailabilityIfChanged()
        }
        scheduleSaveOnPlainTableChanges()
        lastEffectiveTrackpadAvailability = effectiveTrackpadGesturesEnabled

        let outcome = persistence.loadOutcome()
        transitionConfigNotice(to: outcome.notice)
        applyExport(outcome.export ?? SettingsExport.defaults())
        shellPermissions.loadLocalApprovals(in: runtimeState.directoryURL, matching: outcome.export?.shellPermissions)
        persistence.recordAppliedExport(toExport())
        connectFormulaEdits(to: persistence)
        persistence.setExternalChangeHandler { [weak self] outcome in
            self?.handleExternalReload(outcome)
        }
        persistence.setSaveNoticeHandler { [weak self] notice in
            self?.transitionConfigNotice(to: notice)
        }
    }

    var fieldSources: SettingsFieldSources {
        persistence.fieldSources
    }

    var settingsFileURL: URL {
        persistence.fileURL
    }

    var formulaConfirmation: SettingsFormulaConfirmation {
        persistence.confirmation
    }

    var settingsWritesBlocked: Bool {
        persistence.settingsWritesBlocked
    }
}

extension SettingsStore {
    func permitsWorkspaceLayoutEdit(for id: UUID) -> Bool {
        persistence.permitsEdit(of: .workspaces, inRow: id, leaves: ["layoutType"])
    }

    func permitsCenterFocusedColumnEdit() -> Bool {
        !settingsWritesBlocked && persistence.permitsEdit(of: .niriCenterFocusedColumn)
    }

    func recordFailedIPCStart() {
        persistence.retainFailedIPCState()
        ipcEnabled = false
    }

    func ensureSettingsFileAvailable() throws {
        if let outcome = try persistence.createSettingsFileIfMissing() {
            handleExternalReload(outcome)
        }
    }

    func commitSettingsDraft(_ draft: SettingsExport, verifyUnchanged: Bool = false) throws {
        let changesSettings = draft != toExport()
        guard changesSettings || verifyUnchanged else { return }
        try persistence.saveImmediately(draft, staged: true)
        guard changesSettings else { return }
        transitionConfigNotice(to: nil)
        applyExport(draft)
        persistence.recordAppliedExport(toExport())
        onConfirmedSettingsEdit?()
    }

    func flushNow() {
        if autosaveEnabled {
            persistence.flushNow()
        } else {
            persistence.save(toExport())
        }
        runtimeState.flushNow()
    }

    private func syncQuakeTerminalCustomFrameToRuntimeState() {
        guard !isApplyingRuntimeState else { return }
        if let quakeTerminalCustomFrameStorage, quakeTerminalUseCustomFrame {
            runtimeState.quakeTerminalCustomFrame = quakeTerminalCustomFrameStorage
            runtimeState.quakeTerminalUseCustomFrame = true
        } else {
            runtimeState.quakeTerminalUseCustomFrame = false
            runtimeState.quakeTerminalCustomFrame = nil
        }
    }

    private func handleExternalReload(_ outcome: SettingsFileLoadOutcome) {
        transitionConfigNotice(to: outcome.notice)
        guard let export = outcome.export else { return }
        applyExport(export)
        persistence.recordAppliedExport(toExport())
        onExternalSettingsReloaded?()
    }

    private func transitionConfigNotice(to notice: SettingsConfigNotice?) {
        guard notice != configNotice else { return }
        configNotice = notice
        onConfigNoticeChanged?()
    }

    func editList(at path: [String], keeping indices: [Int?], _ change: () -> Void) {
        persistence.editList(at: path, keeping: indices, change)
    }

    private func saveChange(_ setting: KeyPath<SettingsStore, Bool>, from oldValue: Bool, _ onChange: (Bool) -> Void) {
        let enabled = self[keyPath: setting]
        guard oldValue != enabled else { return }
        scheduleSave()
        if self[keyPath: setting] == enabled, !restoringFormulaDraft { onChange(enabled) }
    }

    private func observeNiriSettings() {
        niri.onChange = { [weak self] in self?.scheduleSave() }
        niri.onPicturesWhileSlidingEdit = { [weak self] oldValue in
            guard let self else { return }
            saveChange(\.niri.picturesWhileSliding, from: oldValue) { onPicturesWhileSlidingChanged?($0) }
        }
    }

    func scheduleSave() {
        guard autosaveEnabled, !isApplyingExport else { return }
        guard hasGroupedEdit == nil else { return hasGroupedEdit = true }
        persistence.scheduleSave(toExport())
    }
}

extension SettingsStore {
    private func layoutConfigurationDidChange() {
        layoutConfigurationRevision &+= 1
        scheduleSave()
    }

    func applyExport(_ export: SettingsExport, restoringDraft: Bool = false) {
        let trackpadGesturesWereAvailable = effectiveTrackpadGesturesEnabled
        isApplyingExport = true
        restoringFormulaDraft = restoringDraft
        defer {
            restoringFormulaDraft = false
            isApplyingExport = false
            let trackpadGesturesAreAvailable = effectiveTrackpadGesturesEnabled
            lastEffectiveTrackpadAvailability = trackpadGesturesAreAvailable
            if !restoringDraft, trackpadGesturesWereAvailable != trackpadGesturesAreAvailable {
                onTrackpadGestureAvailabilityChanged?(trackpadGesturesAreAvailable)
            }
        }

        hotkeysEnabled = export.hotkeysEnabled
        capsLockTapEnabled = export.capsLockTapEnabled
        focus.apply(export.focus)
        pointer.apply(export.mouseWarp)
        monitors.routingMode = export.routing.mode
        monitors.arrangements = export.routing.arrangements
        monitors.ranking = MonitorRanking.normalized(export.monitorRanking)
        monitors.unmanaged = MonitorRanking.normalized(export.unmanagedMonitors)
        monitors.arrangesAutomatically = export.arrangesMonitorsAutomatically
        gaps.apply(export.gaps)
        niri.apply(export.niri, baseline: SettingsStore.defaultExport.niri)

        workspaces.configurations = WorkspaceSettings.normalizedConfigurations(export.workspaceConfigurations)
        workspaces.defaultLayoutType = export.defaultLayoutType
        workspaces.applyBehavior(from: export)

        borders.apply(export.borders)
        overview.apply(export.overview, baseline: SettingsStore.defaultExport.overview)
        windowSwitcher.apply(export.windowSwitcher)
        keyboardModes.apply(export.keyboardModes)
        hyperKeyModifiersStorage = export.hyperKeyModifiers
        KeySymbolMapper.setHyperKeyModifiers(export.hyperKeyModifiers)
        hotkeySet = export.hotkeySet
        hotkeyBindings = withDynamicHotkeys(export.hotkeyBindings)
        systemHyperTrigger = export.systemHyperTrigger

        workspaceBar.applyIdentity(export.workspaceBar)
        island.apply(export.island)
        scratchpadLabels = SettingsStore.normalizedScratchpadLabels(export.scratchpads.labels)
        scratchpadAutoHide = export.scratchpads.autoHide
        scratchpadBackdrop = (export.scratchpads.backdrop ?? .default).validated
        workspaceBar.applyAppearance(export.workspaceBar, monitorOverrides: export.monitorBarSettings)

        appRules = export.appRules
        monitors.orientationOverrides = export.monitorOrientationSettings
        niri.monitorOverrides = export.monitorNiriSettings
        dwindle.apply(export.dwindle)
        dwindle.monitorOverrides = export.monitorDwindleSettings
        gaps.monitorOverrides = export.monitorGapSettings.filter(\.hasOverrides)
        borders.monitorOverrides = export.monitorBorderSettings.filter(\.hasOverrides)
        applyServiceSettings(export)
    }

    private func pointerSettingsDidChange() {
        scheduleSave()
        if !restoringFormulaDraft { onPointerSettingsChanged?() }
    }

    private func notifyTrackpadAvailabilityIfChanged() {
        guard !isApplyingExport else { return }
        let available = effectiveTrackpadGesturesEnabled
        guard available != lastEffectiveTrackpadAvailability else { return }
        lastEffectiveTrackpadAvailability = available
        onTrackpadGestureAvailabilityChanged?(available)
    }
}
