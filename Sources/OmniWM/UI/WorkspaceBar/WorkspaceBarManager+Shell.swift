// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMIPC

extension WorkspaceBarManager {
    func hasShellIsland(on monitor: Monitor) -> Bool {
        shellHost?.config.island?.includes(monitor) == true
    }

    func prepareShell(for bars: [DesiredBarSurface], settings: SettingsStore) {
        lastBars = bars
        if settings.workspaceBar.enabled || settings.island.enabled {
            startShellHostIfNeeded(settings: settings)
        } else {
            if shellHost != nil { stopShellHost() }
        }
        shellHost?.updateWorld()
        if let shellHost, let controller {
            let manager = controller.workspaceManager
            shellHost.updateDisplayScales(manager.monitors, revision: manager.monitorRevision)
        }
        shellHost?.updateBars()
    }

    func applyIslands(_ islands: [DesiredIslandSurface]) {
        guard let settings = controller?.settings else { return }
        lastIslands = settings.island.enabled ? islands : []
        let level = lastIslands.reduce(NSWindow.Level.mainMenu.rawValue + 3) { level, island in
            max(level, settings.workspaceBar.resolved(for: island.monitor).windowLevel.nsWindowLevel.rawValue + 1)
        }
        shellHost?.updateIslands(lastIslands, level: NSWindow.Level(rawValue: level))
    }

    func shellSnapshot(for bar: DesiredBarSurface) -> WorkspaceBarSnapshot {
        let slots: [WorkspaceBarShellWidget]
        if let barEditLayer, barEditLayer.monitor == bar.monitor.id, let shellHost {
            slots = barEditLayer.editingSlots(bar, host: shellHost)
        } else {
            slots = shellHost?.slots(for: bar.monitor.id) ?? []
        }
        var snapshot = bar.snapshot.replacingShellWidgets(slots)
        snapshot.barShader = shellHost?.config.barShader
        snapshot.shellFailures = shellHost?.failures ?? []
        return snapshot
    }

    private func applyShellProfile(_ config: ShellConfig) {
        guard let controller else { return }
        let bar = config.barOverride
        if controller.settings.workspaceBar.profileOverride != bar {
            controller.settings.workspaceBar.profileOverride = bar
            controller.updateWorkspaceBarSettings()
        }
        if controller.settings.hiddenBar.profileOverride != config.hiddenBarOverride {
            controller.settings.hiddenBar.profileOverride = config.hiddenBarOverride
            controller.updateHiddenBarSettings()
        }
    }

    func shellConfigurationSaved(_ config: ShellConfig) {
        guard !shellConfiguration.packageAdmissionHeld else { return }
        if let shellHost {
            shellHost.applyConfig(
                config, problems: shellConfiguration.configProblems, versions: shellConfiguration.configVersions
            )
        } else {
            applyShellProfile(config)
            commandPaletteConfigCache = nil
            updateShellTheme(config, needed: usesShellThemeWithoutHost)
            controller?.appThemeShellIsOff(
                theme: { [weak self] in self?.appThemeFallbackTheme() ?? .native },
                refresh: true
            )
        }
        if shellHost != nil || commandPaletteResources != nil {
            controller?.commandPaletteController.prewarmShell(from: self)
        }
    }

    func toggleShellSystemStats(preferring monitors: [Monitor]) -> Bool {
        guard let host = shellHost, let widget = host.systemStatsWidget else { return false }
        if host.popout?.widget == widget {
            host.closePopout()
            return true
        }
        let headless = host.config.barLane(of: widget) == nil ? monitors.first : nil
        guard let monitor = monitors.first(where: { host.shows(widget, on: $0.id) }) ?? headless else { return false }
        return host.togglePopout(of: widget, on: monitor.id)
    }

    func closeShellSystemStats(on monitorId: Monitor.ID) {
        guard let host = shellHost, let popout = host.popout, popout.widget == host.systemStatsWidget,
              popout.key.monitor == monitorId
        else {
            return
        }
        host.closePopout()
    }

    func stopShellHost() {
        controller?.settings.workspaceBar.profileOverride = nil
        controller?.settings.hiddenBar.profileOverride = nil
        let host = shellHost
        shellHost = nil
        lastBars = []
        shellBarContents = [:]
        lastIslands = []
        notificationBadges.onLabelsChange = nil
        host?.stop()
        if let host {
            updateShellTheme(host.config, needed: usesShellThemeWithoutHost)
        }
        controller?.appThemeShellIsOff { [weak self] in self?.appThemeFallbackTheme() ?? .native }
        setShellBadgeDemand(false)
        stopStatusItems()
        controller?.mouseEventHandler.reconcileMouseMoveSubscription()
    }

    func flushShellForQuit() async {
        isQuittingShell = true
        shellConfiguration.stopObserving(for: .shellTheme)
        stopWallpaperPalette()
        shellHost?.stop()
        await shellConfiguration.flush()
        await ShellWidgetHost.flushRetiredWork()
    }

    func toggleShell(_ name: String) -> Bool {
        let monitor = controller?.workspaceManager.interactionMonitorId ?? lastBars.first?.monitor.id
        return monitor.flatMap { shellHost?.toggle(name, on: $0) } == true
    }

    var needsShellEdgeMouseMoves: Bool {
        shellHost?.drawers.contains { $0.hover || $0.closesOnLeave } == true
    }

    func handleShellEdgeHover(at pointer: CGPoint) {
        guard needsShellEdgeMouseMoves, let host = shellHost, let controller else { return }
        switch shellEdgeHover.update(
            pointer: pointer,
            drawers: host.drawers,
            monitors: controller.workspaceManager.monitors,
            buttonsDown: NSEvent.pressedMouseButtons != 0,
            open: host.openDrawer,
            islandDragging: host.islandDragging
        ) {
        case let .open(drawer, monitor)?: _ = host.toggleDrawer(drawer, on: monitor)
        case .close?: host.closeDrawer()
        case nil: break
        }
    }

    func startShellHostIfNeeded(settings: SettingsStore) {
        guard shellHost == nil else { return }
        let configDirectory = settings.settingsFileURL.deletingLastPathComponent()
        let backups = ShellDefaults.sync(into: ShellWidgetHost.shellDirectory(in: configDirectory))
        if !backups.isEmpty {
            Self.presentReplacedShellDefaults(backups)
        }
        let host = makeShellHost(configDirectory: configDirectory)
        observeShellHost(host)
        shellHost = host
        host.onSourceFilesChanged = { [weak self, weak settings] in
            guard let settings else { return }
            self?.refreshShellPermissionStyleReceipts(settings.shellPermissions)
        }
        host.onBadgesDemandChange = { [weak self] in self?.setShellBadgeDemand($0) }
        configureStatusItemBridge(for: host)
        host.onBarWindowLayoutDemandChange = { [weak self] demanded in
            guard let controller = self?.controller else { return }
            controller.barWindowLayoutDemanded = demanded
            controller.surfaceReconciler.noteBordersAndBarsChanged()
        }
        host.onVisibleContainersDemandChange = { [weak self] demanded in
            guard let controller = self?.controller else { return }
            controller.visibleContainersDemanded = demanded
            controller.surfaceReconciler.noteBordersAndBarsChanged()
        }
        notificationBadges.onLabelsChange = { [weak self] in
            guard let self else { return }
            if notificationBadges.mode != .off { shellHost?.updateBars() }
            publishShellBadges()
        }
        host.onFlexCommand = { [weak self] name in
            self?.controller?.enqueueWidgetFlexCommand(name) ?? .unavailable
        }
        host.setBarColors(accent: settings.workspaceBar.accentColor, foreground: settings.workspaceBar.textColor)
        host.onPaletteChange = { [weak self] theme in
            self?.controller?.appThemePaletteDidChange(theme)
        }
        host.desktopPrompts = shellPermissionPrompts
        shellPermissionPrompts?.observe(host)
        setShellLocked(controller?.isLockScreenActive == true)
        host.setDisplaysAsleep(controller?.displaysAsleep == true)
        host.start()
        controller?.commandPaletteController.prewarmShell(from: self)
    }

    private func makeShellHost(configDirectory: URL) -> ShellWidgetHost {
        ShellWidgetHost(
            configDirectory: configDirectory,
            configurationCoordinator: shellConfiguration,
            resources: makeShellResources(),
            desktopPresentations: shellDesktopPresentations,
            focusPolicyEngine: controller?.focusPolicyEngine,
            sessionToken: shellSessionToken,
            permissions: shellPermissions,
            world: { [weak self] in
                self?.controller?.shellWorld() ?? ShellWorldData()
            },
            vars: { [weak self] in
                self?.shellVars ?? [:]
            },
            bars: { [weak self] in
                self?.shellBars() ?? [:]
            },
            onLayoutChange: { [weak self] in
                self?.apply(self?.lastBars ?? [])
            },
            onCommand: { [weak self] request, origin in
                self?.performShellRequest(request, origin: origin)
            },
            onMenu: { [weak self] request in
                self?.showShellMenu(request)
            },
            onPreview: { [weak self] request in
                self?.shellPreviewChanged(request)
            },
            onDrag: { [weak self] request in
                self?.shellDragChanged(request)
            },
            onPopoutChange: { [weak self] in
                self?.refreshAutoHide()
            },
            onTitleDemandChange: { demands in
                AppAXContextRegistry.setWindowTitleNotifications(demands)
            }
        )
    }

    func makeShellResources() -> ShellResources {
        controller?.calendarController.explainBlockedQuestion = { [weak self] in
            self?.controller?.statusBarController?.openSettings(section: .network, anchor: MacPermissionRows.anchor)
        }
        return ShellResources(
            motion: motionPolicy,
            appVolumes: controller?.appVolumeMixer,
            media: controller?.mediaController,
            calendar: controller?.calendarController,
            notifications: ShellNotificationsController(menuBarAccess: { [weak self] active in
                self?.menuBarHold?.setMenuAccess(active, for: .notifications) ?? false
            }),
            windowIcon: { [weak self] id in self?.shellItemIcons[id] },
            iconOverride: { [weak self] bundleId in
                self?.controller?.workspaceBarIconResolver.image(for: bundleId)
            },
            keepAwake: { [weak self] command in self?.controller?.performKeepAwake(command) }
        )
    }

    private func observeShellHost(_ host: ShellWidgetHost) {
        shellConfiguration.onLoad = { [weak host] in await host?.adopt($0) }
        host.isPreviewing = { [weak self] in
            guard let self, let key = shellPreview?.key else { return false }
            return hoverPreview?.isPreviewing(key) == true
        }
        host.onToggleNamesChange = { [weak self] in
            self?.controller?.settings.reconcileDynamicHotkeys()
        }
        host.onWidgetsChange = { [weak self] in
            NotificationCenter.default.post(name: .shellWidgetsDidChange, object: nil)
            guard let bridge = self?.controller?.ipcApplicationBridge else { return }
            Task {
                await bridge.publishEvent(.shellWidgets)
            }
        }
        host.onWidgetMenu = { [weak self] request in
            self?.showWidgetMenu(request)
        }
        host.onConfigChange = { [weak self] config in
            self?.shellConfiguration.adopt(config)
            self?.statusItemBridge?.updateTargets(from: config)
            self?.updateShellTheme(config)
            NotificationCenter.default.post(name: .shellConfigDidChange, object: nil)
            self?.applyShellProfile(config)
            self?.applyIslands(self?.lastIslands ?? [])
            if self?.controller?.settings.island.enabled == true {
                self?.controller?.surfaceReconciler.noteWorldChanged()
            }
            self?.controller?.mouseEventHandler.reconcileMouseMoveSubscription()
            self?.controller?.commandPaletteController.prewarmShell(from: self)
        }
    }

    func updateShellPermissions(_ settings: SettingsStore, reloadingManagedPolicy: Bool = false) {
        guard shellPermissions.update(
            decisions: settings.shellPermissions.effectiveDecisions,
            managed: reloadingManagedPolicy ? ShellManagedPolicy.current() : nil
        ) else { return }
        refreshShellPermissionConsumers()
    }

    func shellPermissionTitle(of principal: ShellWidgetPrincipal) -> String? {
        controller?.shellAppWindowManager.permissionTitle(of: principal) ?? shellHost?.title(of: principal)
    }

    func setShellLocked(_ locked: Bool) {
        shellHost?.setLocked(locked)
        shellPermissionPrompts?.setSuspended(locked)
    }

    private func keepsShellInstance(_ bar: DesiredBarSurface) -> Bool {
        guard !bar.isRetained else { return true }
        guard let controller else { return false }
        return controller.isWorkspaceBarEnabled(
            on: bar.monitor,
            resolved: controller.settings.workspaceBar.resolved(for: bar.monitor)
        )
    }

    private func shellBars() -> [ShellBarKey: ShellBarData] {
        var result: [ShellBarKey: ShellBarData] = [:]
        var icons: [String: NSImage] = [:]
        shellCompactedScratchpads = [:]
        guard let controller else { return result }
        let settings = controller.settings.workspaceBar
        let showsLayout = controller.settings.statusBar.showLayout
        for bar in lastBars where keepsShellInstance(bar) {
            let resolved = settings.resolved(for: bar.monitor)
            var style = ShellBarStyle(
                resolved, settings: settings, snapshot: bar.snapshot, menuBarHidden: menuBarHiddenByShellBars
            )
            style.dark = usesDarkPalette(resolved, on: bar.monitor)
            let contents = shellBarContents(of: bar)
            if icons.isEmpty { icons = contents.icons } else { icons.merge(contents.icons) { current, _ in current } }
            var data = contents.data
            data.style = style
            data.drag = ShellBarDrag(shellDrag, snapshot: bar.snapshot, sessionToken: shellSessionToken)
            if showsLayout, let workspaceId = controller.workspaceManager.visibleWorkspaceId(on: bar.monitor.id) {
                data.layout = controller.workspaceManager.activeLayoutKind(for: workspaceId)
            }
            if controller.visibleContainersDemanded {
                data.visibleContainers = controller.settings.niri.visibleContainerCountUntracked(for: bar.monitor)
            }
            let geometry = WorkspaceBarGeometry.resolve(monitor: bar.monitor, resolved: resolved, isVisible: true)
            let islands: [WorkspaceBarIslandSlice] = WorkspaceBarInstance.splits(
                bar.snapshot,
                geometry: geometry,
                monitor: bar.monitor,
                resolved: resolved
            ) ? [.active, .secondary] : [.all]
            for island in islands {
                data.island = island
                if island != .active {
                    compactScratchpads(in: &data, bar: bar, geometry: geometry, resolved: resolved)
                }
                data.workspacesRoom = island == .all
                    ? workspacesRoom(for: bar, geometry: geometry, resolved: resolved)
                    : nil
                result[ShellBarKey(monitor: bar.monitor.id, island: island)] = data
            }
        }
        shellItemIcons = icons
        if shellBarContents.count > lastBars.count {
            shellBarContents = shellBarContents.filter { id, _ in lastBars.contains { $0.monitor.id == id } }
        }
        return result
    }

    private func compactScratchpads(
        in data: inout ShellBarData,
        bar: DesiredBarSurface,
        geometry: WorkspaceBarGeometry,
        resolved: ResolvedBarSettings
    ) {
        guard !data.scratchpads.isEmpty, !bar.snapshot.orientation.isVertical, let shellHost else { return }
        let compact = Self.compactScratchpads(
            bar.snapshot,
            beside: shellHost.slots(for: bar.monitor.id).filter { $0.island == data.island },
            availableWidth: WorkspaceBarInstance.scratchpadWidth(
                on: data.island,
                geometry: geometry,
                monitor: bar.monitor,
                resolved: resolved
            ),
            icons: shellHost.config.scratchpadIcons
        )
        for index in data.scratchpads.indices {
            let isCompact = compact.contains(data.scratchpads[index].id)
            if data.scratchpads[index].compact != isCompact { data.scratchpads[index].compact = isCompact }
        }
        shellCompactedScratchpads[bar.monitor.id] = compact
    }

    private func workspacesRoom(
        for bar: DesiredBarSurface,
        geometry: WorkspaceBarGeometry,
        resolved: ResolvedBarSettings
    ) -> Double? {
        guard !bar.snapshot.orientation.isVertical, let shellHost else { return nil }
        let frame = geometry.frame(fittingLength: 0, monitor: bar.monitor, resolved: resolved)
        guard let zones = geometry.zones(frame: frame, monitor: bar.monitor, resolved: resolved) else { return nil }
        let compact = shellCompactedScratchpads[bar.monitor.id]
        return Self.workspacesRoom(
            beside: shellHost.slots(for: bar.monitor.id).filter { $0.island == .all },
            length: frame.width,
            zones: zones,
            scratchpads: compact.map { compact in
                WorkspaceBarScratchpadLayout.estimatedWidth(
                    of: bar.snapshot.scratchpads.map {
                        $0.presented(as: compact.contains($0.index) ? .compact : .expanded)
                    },
                    barHeight: bar.snapshot.barHeight,
                    icons: shellHost.config.scratchpadIcons
                )
            }
        )
    }

    enum ShellBarClick: Equatable {
        case focusWindow(WindowToken)
        case focusWorkspace(rawName: String)
        case toggleScratchpad(ScratchpadIndex)
    }
}

extension WorkspaceBarManager {
    func appTheme() -> ShellTheme {
        guard let shellHost else { return appThemeFallbackTheme() }
        return ShellWidgetHost.paletteTheme(config: shellHost.config, accent: shellHost.barColors.accent)
    }

    func offerAppTheme(to service: AppThemeService) {
        if shellHost != nil {
            service.setTheme(appTheme())
        } else {
            updateShellTheme(commandPaletteConfig)
            service.setFallbackTheme { [weak self] in self?.appThemeFallbackTheme() ?? .native }
        }
    }

    func stopShellThemeObservationIfUnused() {
        guard shellHost == nil, !usesShellThemeWithoutHost else { return }
        shellConfiguration.stopObserving(for: .shellTheme)
        stopWallpaperPalette()
    }

    func appThemeFallbackTheme() -> ShellTheme {
        ShellWidgetHost.paletteTheme(
            config: commandPaletteConfig, accent: controller?.settings.workspaceBar.accentColor
        )
    }

    func updateShellTheme(_ config: ShellConfig, needed: Bool = true) {
        guard !isQuittingShell else { return }
        if needed, shellHost == nil {
            shellConfiguration.startObserving(for: .shellTheme)
        } else {
            shellConfiguration.stopObserving(for: .shellTheme)
        }
        guard needed, config.themeName == ShellWallpaperPalette.themeName else {
            stopWallpaperPalette()
            return
        }
        if let wallpaperPalette {
            wallpaperPalette.setScheme(config.wallpaperScheme)
            return
        }
        let destination = shellConfiguration.shellDirectory
            .appendingPathComponent("themes/\(ShellWallpaperPalette.themeName).luau")
        let writer = makeWallpaperPalette(destination, config.wallpaperScheme) { [weak self] problem in
            guard let self else { return }
            if let shellHost {
                guard !shellHost.configProblems.contains(problem) else { return }
                ShellConfig.report(problem, &shellHost.configProblems)
                shellHost.publishToggleNames()
            } else {
                Log.shell.error(problem)
            }
        }
        writer.onWrite = { [weak self] in
            guard let self else { return }
            if let shellHost {
                shellHost.reloadConfig()
            } else {
                shellConfiguration.requestRefresh()
            }
        }
        wallpaperPalette = writer
        writer.start()
    }

    private var usesShellThemeWithoutHost: Bool {
        commandPaletteResources != nil || controller?.appThemeService != nil
    }

    private func stopWallpaperPalette() {
        wallpaperPalette?.onWrite = nil
        wallpaperPalette?.stop()
        wallpaperPalette = nil
    }
}
