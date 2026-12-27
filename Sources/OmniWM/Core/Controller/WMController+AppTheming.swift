// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor @Observable
final class AppThemingHost {
    let desktopApps = DesktopThemeApps()
    @ObservationIgnored let desktopThemes = DesktopThemeCoordinator()
    @ObservationIgnored let desktopThemeSystemColors = DesktopThemeSystemColors()
    fileprivate var desktopBorderThemeName: String?
    fileprivate var desktopBorderGradient: BorderGradient?
    var service: AppThemeService?
    @ObservationIgnored lazy var engine: AppThemeEngine = .live
    @ObservationIgnored var makeService: @MainActor (AppThemingSettings, AppThemeEngine, Bool)
        -> AppThemeService = { settings, engine, reloadsEnabledApps in
            AppThemeService(settings: settings, engine: engine, reloadsEnabledApps: reloadsEnabledApps)
        }

    @ObservationIgnored var pendingApprovals: [AppThemeChange] = []
}

extension WMController {
    var desktopThemes: DesktopThemeCoordinator {
        appTheming.desktopThemes
    }

    var desktopThemeSystemColors: DesktopThemeSystemColors {
        appTheming.desktopThemeSystemColors
    }

    var desktopBorderThemeName: String? {
        appTheming.desktopBorderThemeName
    }

    var desktopBorderGradient: BorderGradient? {
        appTheming.desktopBorderGradient
    }

    func updateThemeLockState() {
        workspaceBarManager.setShellLocked(isLockScreenActive)
        desktopThemes.refreshWallpaperPlayback()
    }

    var appThemeService: AppThemeService? {
        get { appTheming.service }
        set { appTheming.service = newValue }
    }

    var appThemeEngine: AppThemeEngine {
        get { appTheming.engine }
        set { appTheming.engine = newValue }
    }

    var makeAppThemeService: @MainActor (AppThemingSettings, AppThemeEngine, Bool) -> AppThemeService {
        get { appTheming.makeService }
        set { appTheming.makeService = newValue }
    }

    private var pendingAppThemeApprovals: [AppThemeChange] {
        get { appTheming.pendingApprovals }
        set { appTheming.pendingApprovals = newValue }
    }

    func configureAppTheming() {
        settings.appTheming.onValuesChange = { [weak self] in
            self?.appThemingSettingsDidChange()
        }
    }

    func startAppTheming() {
        updateAppThemeService(reloadsEnabledApps: false)
    }

    func appThemingSettingsDidChange() {
        appTheming.desktopApps.settingsDidChange(settings.appTheming.values)
        desktopThemes.refreshIntegrations()
        if let appThemeService, settings.appTheming.values.anyEnabled {
            appThemeService.settingsDidChange()
        } else {
            updateAppThemeService(reloadsEnabledApps: true)
        }
    }

    func updateDesktopThemeBorder(name: String?, gradient: BorderGradient?) {
        appTheming.desktopBorderThemeName = gradient == nil ? nil : name
        guard desktopBorderGradient != gradient else { return }
        appTheming.desktopBorderGradient = gradient
        cachedBorderConfig = nil
        surfaceReconciler.noteBorderChanged()
        updateOverviewSettings()
    }

    func updateDesktopThemeApps(name: String, theme: ShellTheme, isDark: Bool) {
        appTheming.desktopApps.update(
            name: name,
            theme: theme,
            dark: isDark,
            settings: settings.appTheming.values,
            engine: appThemeEngine
        )
    }

    func clearDesktopThemeApps() {
        appTheming.desktopApps.clear()
    }

    private func updateAppThemeService(reloadsEnabledApps: Bool) {
        guard settings.appTheming.values.anyEnabled else {
            let wasEnabled = appThemeService != nil
            appThemeService?.stop()
            appThemeService = nil
            pendingAppThemeApprovals = []
            if wasEnabled { workspaceBarManager.stopShellThemeObservationIfUnused() }
            return
        }
        guard appThemeService == nil else { return }
        let service = makeAppThemeService(settings.appTheming, appThemeEngine, reloadsEnabledApps)
        service.onGhosttyThemesChanged = { [weak self] in
            self?.reloadQuakeTerminalThemes()
        }
        service.approve(pendingAppThemeApprovals)
        pendingAppThemeApprovals = []
        workspaceBarManager.offerAppTheme(to: service)
        appThemeService = service
        service.start()
        service.settingsDidChange()
    }

    var appThemePreview: AppThemePreview {
        if let appThemeService { return appThemeService.preview }
        let values = settings.appTheming.values
        return AppThemePreview(
            engine: appThemeEngine,
            dark: AppThemeService.liveSystemIsDark()
        ) { [weak self] in
            self
                .map { AppThemePalette(theme: $0.workspaceBarManager.appTheme(), terminalColors: values.terminalColors)
                }
        }
    }

    func turnOnAppTheme(_ app: AppThemeBuiltIn, approving changes: [AppThemeChange]) {
        if let appThemeService {
            appThemeService.confirm(changes, enabling: app)
            return
        }
        pendingAppThemeApprovals = changes
        settings.appTheming.values.setEnabled(app, true)
    }

    func appThemePaletteDidChange(_ theme: ShellTheme) {
        appThemeService?.paletteDidChange(theme)
    }

    func appThemeShellIsOff(theme: @escaping @MainActor () -> ShellTheme, refresh: Bool = false) {
        appThemeService?.useThemeWhileShellIsOff(theme, refresh: refresh)
    }

    private func reloadQuakeTerminalThemes() {
        guard appliedQuakeTerminalSelection == .ghostty else { return }
        quakeTerminalController.reloadOpacityConfig()
    }
}
