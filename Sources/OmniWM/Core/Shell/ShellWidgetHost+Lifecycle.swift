// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC
import OmniWMScriptHost

extension ShellWidgetHost {
    func start() {
        guard !started, !configurationCoordinator.packageAdmissionHeld else { return }
        do {
            try SettingsFileAccess.ensureDirectoryExists(at: widgetsDirectory)
        } catch {
            Log.shell.error("Failed to create widget directory \(widgetsDirectory.path): \(error.localizedDescription)")
            return
        }
        started = true
        resources.resourceImages = ShellResourceImages(store: resourceStore)
        joinTraceCapture()
        installAuthoringFiles()
        configProblems = []
        failedConfigHelpers = []
        var inputs = ShellConfig.SourceFiles(versions: [:])
        config = ShellConfig.resolve(shellDirectory: shellDirectory, problems: &configProblems, inputs: &inputs)
        configVersions = inputs.versions
        onConfigChange?(config)
        refreshPalettes()
        resources.shaders.onChange = { [weak self] in
            self?.shadersChanged(includingAssets: false)
        }
        resources.images.onAssetChange = { [weak self] url in
            self?.refreshAssets(at: url)
        }
        resources.shaders.onAssetChange = { [weak self] url in
            self?.refreshAssets(at: url)
        }
        resources.images.onLoad = { [weak self] in
            Task { @MainActor [weak self] in
                self?.watchFiles()
            }
        }
        outbox = ShellWidgetOutbox(
            problems: { [weak self] name, generation, problems in
                self?.receive(problems, from: generation, of: name)
            },
            drain: { [weak self] batch in self?.receive(batch) }
        )
        observation = ShellDirectoryObservation(
            watchLinks: true,
            settlesOwnWrites: { [weak self] in self?.settlesOwnWrites(at: $0) ?? false },
            onChange: { [weak self] in self?.sourceFilesChanged() }
        )
        observeSystem()
        rescan()
    }

    private func sourceFilesChanged() {
        guard started, !configurationCoordinator.packageAdmissionHeld else { return }
        onSourceFilesChanged?()
        scanSources()
    }

    func settlesOwnWrites(at paths: [String]) -> Bool {
        guard changesOnlyConfiguration(paths) else { return false }
        guard configurationCoordinator.isSaving else { return configVersions?.isCurrent == true }
        Task { [weak self, configurationCoordinator] in
            await configurationCoordinator.flush()
            guard let self, configVersions?.isCurrent != true else { return }
            sourceFilesChanged()
        }
        return true
    }

    private func changesOnlyConfiguration(_ paths: [String]) -> Bool {
        let files = Set((configVersions ?? [:]).keys.compactMap { try? SettingsFileAccess.canonicalURL(for: $0).path })
        let folders = Set(files.map { ($0 as NSString).deletingLastPathComponent })
        return paths.allSatisfy {
            files.contains($0) || folders.contains(($0 as NSString).deletingLastPathComponent)
                && !FileManager.default.fileExists(atPath: $0)
        }
    }

    private func observeSystem() {
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.shadersChanged()
            }
        }
        systemColorsObserver = NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.appearanceDidChange()
            }
        }
    }

    func stop() {
        started = false
        stopScanning()
        removeBarShaders()
        if let focusedSurface { releaseShellFocus(from: focusedSurface, restore: true) }
        stopConfiguration()
        feed?.stop()
        feed = nil
        latestData.reset()
        observation?.cancel()
        observation = nil
        if let systemColorsObserver {
            NotificationCenter.default.removeObserver(systemColorsObserver)
            self.systemColorsObserver = nil
        }
        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
            self.powerStateObserver = nil
        }
        displaysAsleep = false
        outbox = nil
        closePopout()
        finishClosing()
        closeDrawer(animated: false)
        tooltip.hide()
        for state in widgets.values {
            retire(state)
        }
        closeIslands()
        if let images = resources.resourceImages {
            resources.resourceImages = nil
            let id = ObjectIdentifier(images)
            let metrics = retireTraceImages(images)
            Self.retiringTasks[id] = Task {
                await metrics?.value
                await images.close()
                Self.retiringTasks.removeValue(forKey: id)
            }
        }
        desiredIslands = []
        islandData = [:]
        widgets.removeAll()
        missingWidgets = []
        linkApprovals = []
        publishHostDemands(0)
        publishStatusItemsDemand()
        publishToggleNames()
        bars = [:]
        hasBarComponentPackages = false
        clearSlots()
        clearPermissionApprovals()
    }

    private func clearPermissionApprovals() {
        networkApprovals = [:]
        hiddenBarMenuProgramKeys = []
        hiddenBarMenuHosts = []
        hiddenBarMenuNetworkSubject = nil
        providerApprovals = [:]
    }

    func setBarColors(accent: SettingsColor?, foreground: SettingsColor?) {
        guard barColors.accent != accent || barColors.foreground != foreground else { return }
        barColors = (accent, foreground)
        guard started else { return }
        if config.themeName == "native" {
            appearanceDidChange()
        } else {
            onPaletteChange?(Self.paletteTheme(config: config, accent: accent, foreground: foreground))
        }
    }

    static func paletteTheme(config: ShellConfig, accent: SettingsColor?, foreground: SettingsColor?) -> ShellTheme {
        var theme = config.theme
        let profile = config.barOverride
        let accent = profile?.accentColor ?? (profile?.usesThemeColors == true ? nil : accent)
        let foreground = profile?.textColor ?? (profile?.usesThemeColors == true ? nil : foreground)
        for (role, color) in [(ShellRole.accent, accent), (.foreground, foreground)] {
            guard let color else { continue }
            let resolved = NSColor(deviceRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
            theme.light[role.rawValue] = resolved
            theme.dark[role.rawValue] = resolved
        }
        return theme
    }

    private func refreshPalettes() {
        let theme = Self.paletteTheme(config: config, accent: barColors.accent, foreground: barColors.foreground)
        let previousContrast = resources.transparentBarPalette.barContrast
        resources.refreshPalettes(theme: theme)
        onPaletteChange?(theme)
        if config.desktopThemeName != nil, previousContrast != resources.transparentBarPalette.barContrast {
            syncBarPalettes()
            onLayoutChange()
        }
    }

    func appearanceDidChange() {
        refreshPalettes()
        refreshBarShaders()
        resources.devices.appearance.refresh()
        iconsDidChange()
    }

    func iconsDidChange() {
        closePopout()
        redrawInstances()
    }

    private func redrawInstances() {
        for state in widgets.values {
            for instance in state.instances.values {
                instance.redraw(text: state.text)
            }
        }
    }

    func rescan(reloadConfiguration: Bool = true, barSnapshot: [ShellBarKey: ShellBarData]? = nil) {
        guard started, outbox != nil, !configurationCoordinator.packageAdmissionHeld else { return }
        if reloadConfiguration, configVersions?.isCurrent != true, reloadConfig() { return }
        let scan = scanning.prepared ?? ShellSourceScan(scanRequest(barSnapshot: barSnapshot))
        scanning.prepared = nil
        scanning.revision &+= 1
        ownWidgets = scan.ownWidgets
        adopt(missingWidgets: scan.missingWidgets)
        for name in scan.retriedTrips { trips[name] = nil }
        let packages = scan.packages.mapValues(\.sourceURL)
        hasBarComponentPackages = packages.values.contains { $0.lastPathComponent == ShellComponentCatalog.sourceName }
        let barSnapshot = packages.isEmpty && scan.missingWidgets.isEmpty ? [:] : barSnapshot ?? barData()
        let found = if barSnapshot.isEmpty, hasBarComponentPackages {
            packages.filter { $0.value.lastPathComponent != ShellComponentCatalog.sourceName }
        } else {
            packages
        }
        syncDiscoveredPackages(found)
        syncBars(barSnapshot)
        for name in found.keys {
            guard let state = widgets[name], let package = scan.packages[name] else { continue }
            place(state)
            if package.fingerprint != state.fingerprint {
                state.fingerprint = package.fingerprint
                if state.isBarComponent || name == config.island?.root,
                   state.package != nil, state.loadingPackage == nil, !missesPictures(state)
                {
                    syncComponents(of: state, from: package)
                } else {
                    load(state, from: package)
                }
            }
        }
        reconcileIslandWindows()
        watchedPaths = scan.watchedPaths
        updateFeed()
        resources.shaders.refresh()
        resources.images.refresh()
        retryMissingFiles()
        showFailures()
        shadersChanged(includingAssets: false)
        refreshSlots()
        refreshConfigurationCatalog()
        publishToggleNames()
    }

    private func syncDiscoveredPackages(_ found: [String: URL]) {
        for (name, state) in widgets where found[name] != state.sourceURL {
            if popout?.widget == name {
                closePopout()
            }
            if drawer?.sections.contains(where: { $0.widget == name }) == true {
                closeDrawer()
            }
            if let removed = widgets.removeValue(forKey: name) { retire(removed) }
        }
        for (name, sourceURL) in found where widgets[name] == nil {
            let state = WidgetState(name: name, sourceURL: sourceURL)
            if let trip = trips[name], trip.source != sourceURL {
                state.fallback = trip.failure
            }
            widgets[name] = state
        }
        refreshHiddenBarMenuHosts()
        pruneApprovals()
    }

    func folders(of state: WidgetState) -> [URL] {
        [state.sourceURL.deletingLastPathComponent()] + config.directories
    }

    func refreshShaders() {
        guard started else { return }
        shadersChanged()
    }

    func watchFiles() {
        var paths = watchedPaths + resources.shaders.files + resources.images.files + configurationMetadataPaths
        if !config.helperFiles.isEmpty || !failedConfigHelpers.isEmpty {
            paths += ShellConfigurationInputs.helperPaths(config.helperFiles.union(failedConfigHelpers))
                .sorted { $0.path < $1.path }
        }
        guard let observation, observation.paths != paths else { return }
        observation.sync(paths: paths, recursivePaths: paths)
    }

    private func shadersChanged(includingAssets: Bool = true) {
        refreshBarShaders()
        watchFiles()
        for state in widgets.values {
            for instance in state.instances.values {
                instance.surface?.refreshShaders(includingAssets: includingAssets)
            }
        }
        popout?.surface.refreshShaders(includingAssets: includingAssets)
        for section in drawer?.sections ?? [] {
            section.surface.refreshShaders(includingAssets: includingAssets)
        }
        let previous = placedSlots
        refreshSlots()
        if placedSlots != previous {
            onLayoutChange()
        }
    }

    private func installAuthoringFiles() {
        let luaurc = shellDirectory.appendingPathComponent(".luaurc")
        let definitions = shellDirectory.appendingPathComponent("omniwm.d.luau")
        do {
            if !FileManager.default.fileExists(atPath: luaurc.path) {
                try Data(#"{"lint": {"FunctionUnused": false}}\#n"#.utf8).write(to: luaurc, options: .atomic)
            }
            guard let source = Self.definitionsURL else {
                Log.shell.error("The bundled omniwm.d.luau type definitions are missing")
                return
            }
            let contents = try Data(contentsOf: source)
            guard (try? Data(contentsOf: definitions)) != contents else { return }
            try contents.write(to: definitions, options: .atomic)
        } catch {
            Log.shell
                .error(
                    "Failed to write widget authoring files in \(shellDirectory.path): \(error.localizedDescription)"
                )
        }
    }

    private func updateFeed() {
        defer { publishDemand() }
        if widgets.isEmpty {
            feed?.stop()
            feed = nil
            latestData.reset()
        } else if feed == nil {
            let feed = ShellDataFeed(
                permissions: permissions,
                stats: resources.stats,
                appVolumes: resources.appVolumes,
                media: resources.media,
                calendar: resources.calendar,
                devices: resources.devices,
                notifications: resources.notifications,
                onBadgesDemandChange: { [weak self] in self?.onBadgesDemandChange?($0) },
                deliver: { [weak self] data in
                    self?.broadcast(data)
                }
            )
            self.feed = feed
            feed.setWorld(world())
            feed.setVars(vars())
            feed.setWeatherLocation(config.weather)
            feed.calendar?.setHiddenCalendars(config.hiddenCalendars)
            feed.setPaused(isPaused)
            feed.start()
        }
    }

    var isPaused: Bool {
        locked || displaysAsleep
    }

    func setLocked(_ locked: Bool) {
        self.locked = locked
        feed?.setPaused(isPaused)
        pauseBarShaders()
        publishStatusItemsDemand()
    }

    func setDisplaysAsleep(_ asleep: Bool) {
        displaysAsleep = asleep
        feed?.setPaused(isPaused)
        pauseBarShaders()
        publishStatusItemsDemand()
    }
}

extension ShellWidgetHost.InstanceState {
    func reset(text: ShellTextStore) {
        nodes = []
        if let surface {
            surface.scene.holdCommits()
            surface.reset(text: text)
        } else {
            unmountedLayout?.reset(text: text)
        }
    }

    func redraw(text: ShellTextStore) {
        guard !nodes.isEmpty, let surface else { return }
        surface.scene.holdCommits()
        defer { surface.scene.releaseCommits() }
        surface.reset(text: text)
        surface.sequence = sequences[ShellWidgetView.bar.rawValue]
        surface.apply(nodes, text: text)
    }
}
