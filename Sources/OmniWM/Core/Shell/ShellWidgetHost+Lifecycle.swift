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
        outbox = ShellWidgetOutbox { [weak self] batch in
            self?.receive(batch)
        }
        observation = ShellDirectoryObservation(watchLinks: true) { [weak self] in
            guard let self, !configurationCoordinator.packageAdmissionHeld else { return }
            onSourceFilesChanged?()
            rescan()
        }
        observeSystem()
        rescan(reusing: inputs.versions)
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
        displaySleepObservers = [
            (NSWorkspace.screensDidSleepNotification, true),
            (NSWorkspace.screensDidWakeNotification, false)
        ].map { name, asleep in
            NSWorkspace.shared.notificationCenter
                .addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.setDisplaysAsleep(asleep)
                    }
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
        removeBarShaders()
        if let focusedSurface { releaseShellFocus(from: focusedSurface, restore: true) }
        stopConfiguration()
        feed?.stop()
        feed = nil
        latestData.publish(ShellWidgetData())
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
        displaySleepObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        displaySleepObservers = []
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
        linkApprovals = []
        publishHostDemands(0)
        publishToggleNames()
        bars = [:]
        hasBarComponentPackages = false
        placedSlots = [:]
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
        resources.refreshPalettes(theme: theme)
        onPaletteChange?(theme)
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

    func rescan(
        reloadConfiguration: Bool = true, reusing inputs: SettingsFileVersions? = nil,
        barSnapshot: [ShellBarKey: ShellBarData]? = nil
    ) {
        guard started, outbox != nil, !configurationCoordinator.packageAdmissionHeld else { return }
        let (packages, directories) = discoverPackages()
        hasBarComponentPackages = packages.values.contains { $0.lastPathComponent == ShellComponentCatalog.sourceName }
        let barSnapshot = packages.isEmpty ? [:] : barSnapshot ?? barData()
        let found = if barSnapshot.isEmpty, hasBarComponentPackages {
            packages.filter { $0.value.lastPathComponent != ShellComponentCatalog.sourceName }
        } else {
            packages
        }
        syncDiscoveredPackages(found)
        syncBars(barSnapshot)
        for (name, sourceURL) in found {
            guard let state = widgets[name] else { continue }
            place(state)
            let fingerprint = fingerprint(of: sourceURL)
            if fingerprint != state.fingerprint {
                state.fingerprint = fingerprint
                if state.isBarComponent || name == config.island?.root,
                   state.package != nil, state.loadingPackage == nil
                {
                    syncComponents(of: state)
                } else {
                    load(state)
                }
            }
        }
        reconcileIslandWindows()
        watchedPaths = configPaths() + directories
            + found.values.flatMap { packageFiles(of: $0).map(\.url) + packageDirectories(of: $0) }
        updateFeed()
        resources.shaders.refresh()
        if resources.images.refresh() {
            redrawInstances()
        }
        shadersChanged(includingAssets: false)
        refreshSlots()
        if reloadConfiguration, inputs?.isCurrent != true { reloadConfig() }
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
        }
        observation?.sync(paths: paths, recursivePaths: paths)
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

    private func configPaths() -> [URL] {
        config.directories.flatMap { directory -> [URL] in
            let themes = directory.appendingPathComponent("themes", isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(
                at: themes,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            return [
                directory,
                directory.appendingPathComponent("shell.luau"),
                directory.appendingPathComponent("widgets", isDirectory: true),
                directory.appendingPathComponent("shaders", isDirectory: true),
                directory.appendingPathComponent("fonts", isDirectory: true),
                themes
            ] + files.filter { $0.pathExtension == "luau" }
        }
    }

    private func discoverPackages() -> ([String: URL], [URL]) {
        var packages: [String: URL] = [:]
        var directories: [URL] = []
        ownWidgets = []
        for layer in config.directories {
            for entry in ShellConfig.widgetFolders(in: layer) {
                directories.append(entry)
                let source = entry.appendingPathComponent("init.luau")
                if layer == shellDirectory, FileManager.default.fileExists(atPath: source.path) {
                    packages[entry.lastPathComponent] = source
                    ownWidgets.insert(entry.lastPathComponent)
                }
            }
        }
        for name in config.widgetReferences where packages[name] == nil {
            packages[name] = config.resolvedWidget(name)
            if packages[name] == nil, reportedMissing.insert(name).inserted {
                Log.shell.error("shell.luau names a widget \(name) that is not in any widgets folder")
            }
        }
        for (name, trip) in trips {
            guard packages[name] == trip.source, fingerprint(of: trip.source) == trip.fingerprint else {
                trips[name] = nil
                continue
            }
            if let builtIn = config.builtInWidget(name, replacing: trip.source) {
                packages[name] = builtIn
            }
        }
        return (packages, directories)
    }

    private func updateFeed() {
        defer { publishDemand() }
        if widgets.isEmpty {
            feed?.stop()
            feed = nil
            latestData.publish(ShellWidgetData())
        } else if feed == nil {
            let feed = ShellDataFeed(
                permissions: permissions,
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
    }

    private func setDisplaysAsleep(_ asleep: Bool) {
        displaysAsleep = asleep
        feed?.setPaused(isPaused)
        pauseBarShaders()
    }
}
