// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum ChatGPTThemeLoadState: Equatable {
    case readyAtLaunch, matchesSavedSettings, needsRelaunch, launchedAfterSave

    init(running: Bool, launched: Date?, saved: Date?) {
        guard running else { self = .readyAtLaunch
            return
        }
        guard let saved else { self = .matchesSavedSettings
            return
        }
        if let launched, launched >= saved {
            self = .launchedAfterSave
        } else {
            self = .needsRelaunch
        }
    }

    var message: String {
        switch self {
        case .readyAtLaunch: String(localized: "Light and dark colors are saved for the next time ChatGPT opens.")
        case .matchesSavedSettings: String(localized: "ChatGPT’s saved appearance already matches.")
        case .needsRelaunch: String(
                localized: "Both variants are saved. Choose Apply to Open ChatGPT to update the current window."
            )
        case .launchedAfterSave: String(localized: "ChatGPT started after the theme was saved.")
        }
    }
}

@MainActor
enum ChatGPTThemeRelaunch {
    enum Failure: LocalizedError {
        case didNotQuit

        var errorDescription: String? {
            String(localized: "ChatGPT is still open. Your theme is saved.")
        }
    }

    static func afterQuit(
        timeout: Duration = .seconds(8),
        requestQuit: () -> Bool,
        hasTerminated: () -> Bool,
        reopen: () async throws -> Void
    ) async throws {
        guard requestQuit() else { throw Failure.didNotQuit }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !hasTerminated() {
            try await Task.sleep(until: min(ContinuousClock.now + .milliseconds(100), deadline), clock: .continuous)
            guard ContinuousClock.now < deadline else { throw Failure.didNotQuit }
        }
        try await reopen()
    }
}

@MainActor @Observable
final class DesktopThemeApps {
    @MainActor final class ChatGPTWindowSession {
        let target: NSRunningApplication
        private(set) var applied: [Bool: String] = [:]

        init(_ target: NSRunningApplication) {
            self.target = target
        }

        func apply(dark: Bool, digest: String, update: () async throws -> Void) async throws {
            guard applied[dark] != digest else { return }
            try Task.checkCancellation()
            try await update()
            applied[dark] = digest
        }
    }

    @MainActor struct ChatGPTAccess {
        var defaults: UserDefaults = .standard
        var bundleURL: ()
            -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: DesktopThemeApp.chatGPT.bundleID) }
        var runningWindow: (URL) -> (app: NSRunningApplication?, matchesBundle: Bool) = { bundle in
            let instances = DesktopThemeApps.runningChatGPTApplications()
            let app = instances.first
            return (
                app,
                instances.count == 1 && app?.bundleURL?.resolvingSymlinksInPath() == bundle.resolvingSymlinksInPath()
            )
        }

        var importTheme: (NSRunningApplication, Bool, String) async throws -> Void = ChatGPTLiveAppearance.apply
    }

    private let chatGPT: ChatGPTAccess

    init(chatGPT: ChatGPTAccess = .init()) {
        self.chatGPT = chatGPT
    }

    private(set) var selection: DesktopThemeSelection?
    private(set) var status: [DesktopThemeApp: String] = [:]
    private(set) var fileConflicts: [DesktopThemeApp: [String]] = [:]
    private(set) var terminalConflict = false
    private(set) var chatGPTConflict = false
    private(set) var canRelaunchChatGPT = false
    private(set) var canApplyToOpenChatGPT = false
    @ObservationIgnored private var engine: AppThemeEngine?
    @ObservationIgnored private var enabled: Set<DesktopThemeApp> = []
    @ObservationIgnored private var tasks: [DesktopThemeApp: Task<Void, Never>] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var termColors = AppThemeTerminalColors.palette
    @ObservationIgnored private var theme: ShellTheme?
    @ObservationIgnored private var obsidianVault: String?
    @ObservationIgnored private var liveApps: Set<DesktopThemeApp> = []
    @ObservationIgnored private var fileGates: [DesktopThemeApp: AppThemeEnabledTargets] = [:]
    @ObservationIgnored private var waitingForLaunch: Set<DesktopThemeApp> = []
    private var savedChatGPTBundle: URL?
    @ObservationIgnored private var liveChatGPT: ChatGPTWindowSession?
    @ObservationIgnored private var applyingToOpenChatGPT = false
    @ObservationIgnored private var relaunchingChatGPT = false
    private static let chatGPTManagedDigest = "desktopTheme.chatGPTManagedDigest"
    private static let chatGPTLastWrite = "desktopTheme.chatGPTLastWrite"

    var canCopyChatGPTTheme: Bool {
        savedChatGPTBundle != nil
    }

    func update(
        name: String,
        theme: ShellTheme,
        dark: Bool,
        settings: SettingsExport.AppTheming,
        engine: AppThemeEngine
    ) {
        guard DesktopThemeApp.allCases.contains(where: { settings[keyPath: $0.setting].enabled }) else {
            clear()
            return
        }
        let cached = self.theme == theme && termColors == settings.terminalColors ? selection?.palette : nil
        self.engine = engine
        self.theme = theme
        termColors = settings.terminalColors
        let next = DesktopThemeSelection(
            name: name,
            palette: cached ?? AppThemePalette(theme: theme, terminalColors: termColors),
            dark: dark
        )
        let prior = selection
        selection = next
        let previousEnabled = enabled
        settingsDidChange(settings)
        let paletteChanged = prior?.name != next.name || prior?.palette != next.palette
        for app in enabled.intersection(previousEnabled) {
            if paletteChanged || prior?.dark != dark { apply(app) }
        }
    }

    func settingsDidChange(_ settings: SettingsExport.AppTheming) {
        let next = Set(DesktopThemeApp.allCases.filter { settings[keyPath: $0.setting].enabled })
        for app in enabled.subtracting(next) {
            tasks[app]?.cancel()
            status[app] = nil
            waitingForLaunch.remove(app)
            fileConflicts[app] = nil
            fileGates.removeValue(forKey: app)?.set([])
        }
        if !next.contains(.chatGPT) {
            liveChatGPT = nil
            savedChatGPTBundle = nil
            applyingToOpenChatGPT = false
            canApplyToOpenChatGPT = false
            canRelaunchChatGPT = false
            chatGPTConflict = false
        }
        var changed = next.subtracting(enabled)
        enabled = next
        let nextLive = Set([.xcode, .chrome].filter { app in
            next.contains(app) && (app == .xcode ? settings.liveXcode : settings.liveChrome)
        })
        changed.formUnion(nextLive.symmetricDifference(liveApps).intersection(next))
        liveApps = nextLive
        if obsidianVault != settings.obsidianVault {
            obsidianVault = settings.obsidianVault
            if next.contains(.obsidian) { changed.insert(.obsidian) }
        }
        if let theme, let current = selection, termColors != settings.terminalColors {
            termColors = settings.terminalColors
            selection = DesktopThemeSelection(
                name: current.name,
                palette: AppThemePalette(theme: theme, terminalColors: termColors),
                dark: current.dark
            )
            changed.formUnion(next.subtracting([.chatGPT]))
        }
        guard selection != nil else { return }
        observeLaunches()
        for app in changed { apply(app) }
    }

    func clear() {
        for task in tasks.values { task.cancel() }
        for gate in fileGates.values { gate.set([]) }
        fileGates = [:]
        waitingForLaunch = []
        liveApps = []
        status = [:]
        fileConflicts = [:]
        terminalConflict = false
        chatGPTConflict = false
        savedChatGPTBundle = nil
        liveChatGPT = nil
        applyingToOpenChatGPT = false
        canApplyToOpenChatGPT = false
        canRelaunchChatGPT = false
        enabled = []
        selection = nil
        theme = nil
        stopObserving()
    }

    private func observeLaunches() {
        if enabled.isEmpty {
            stopObserving()
        } else if observers.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            observers = [
                NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification
            ].map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    let bundle = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                        .bundleIdentifier
                    MainActor.assumeIsolated {
                        guard let self, let app = DesktopThemeApp.allCases.first(where: { $0.bundleID == bundle }),
                              self.enabled.contains(app) else { return }
                        let launched = name == NSWorkspace.didLaunchApplicationNotification
                        if launched, self.waitingForLaunch.contains(app) {
                            self.apply(app)
                        } else if app == .chatGPT {
                            if self.liveChatGPT?.target.isTerminated == true {
                                self.cancelLiveChatGPTUpdate()
                                self.liveChatGPT = nil
                            }
                            self.updateChatGPTStatus()
                        }
                    }
                }
            }
        }
    }

    private func stopObserving() {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
    }

    func cancelLiveChatGPTUpdate() {
        guard applyingToOpenChatGPT else { return }
        applyingToOpenChatGPT = false
        tasks[.chatGPT]?.cancel()
        liveChatGPT = nil
        if savedChatGPTBundle != nil {
            updateChatGPTStatus()
        } else {
            status[.chatGPT] = nil
        }
    }

    func apply(_ app: DesktopThemeApp, approvals: [String: String] = [:], replaceChatGPTColors: Bool = false) {
        guard enabled.contains(app), let selection, let engine else { return }
        let previous = tasks[app]
        previous?.cancel()
        waitingForLaunch.remove(app)
        if app == .appleTerminal { terminalConflict = false }
        if app == .chatGPT {
            chatGPTConflict = false
            savedChatGPTBundle = nil
            applyingToOpenChatGPT = false
            canApplyToOpenChatGPT = false
            canRelaunchChatGPT = false
        }
        fileConflicts[app] = nil
        fileGates.removeValue(forKey: app)?.set([])
        let installed = app == .chatGPT ? chatGPT.bundleURL() : NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: app.bundleID)
        guard let bundle = installed else {
            status[app] = String(localized: "\(app.name) is not installed.")
            waitingForLaunch.insert(app)
            return
        }
        status[app] = String(localized: "Applying \(selection.name)…")
        let gate = AppThemeEnabledTargets([])
        if app.usesThemeFile { fileGates[app] = gate }
        tasks[app] = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, let self else { return }
            do {
                switch app {
                case .iTerm2,
                     .vsCode,
                     .cursor,
                     .antigravity,
                     .zed,
                     .obsidian,
                     .lattice,
                     .xcode,
                     .chrome:
                    try await applyFileTheme(
                        app, bundle: bundle, selection: selection, engine: engine, gate: gate, approvals: approvals
                    )
                case .appleTerminal:
                    try await applyAppleTerminal(selection, engine: engine)
                case .chatGPT:
                    try await applyChatGPT(selection, bundle: bundle, replaceColors: replaceChatGPTColors)
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { status[app] = error.localizedDescription }
            }
        }
    }

    private func applyFileTheme(
        _ app: DesktopThemeApp,
        bundle: URL,
        selection: DesktopThemeSelection,
        engine: AppThemeEngine,
        gate: AppThemeEnabledTargets,
        approvals: [String: String]
    ) async throws {
        guard let (target, engine) = try filePlan(app, bundle: bundle, selection: selection, engine: engine) else {
            status[app] = String(localized: "Choose an initialized Obsidian vault to generate the CSS snippet.")
            return
        }
        gate.set(targets: [target])
        var job = AppThemeJob(
            palette: selection.palette,
            dark: selection.dark,
            targets: [target]
        )
        job.takeOver = approvals
        job.enabled = gate
        let result = await Task.detached { [job] in engine.run(job).results[target.id] }.value
        try Task.checkCancellation()
        if result?.outcome == .conflict { fileConflicts[app] = result?.conflictPaths }
        if app == .lattice, result?.outcome == .updated || result?.outcome == .unchanged {
            status[app] = String(localized: "Both palettes saved. Lattice reloads its selection automatically.")
        } else {
            status[app] = result?.message
        }
        if liveApps.contains(app), result?.outcome == .updated || result?.outcome == .unchanged {
            if app == .xcode, !DesktopXcodeTheme.supportsWorkspaceThemes(in: bundle) {
                status[app] = String(localized: "Live theme sync requires Xcode 27 or later.")
                return
            }
            try await applyLiveTheme(app, selection: selection, engine: engine)
        }
    }

    private func applyLiveTheme(
        _ app: DesktopThemeApp, selection: DesktopThemeSelection, engine: AppThemeEngine
    ) async throws {
        guard let running = running(app) else { return }
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        guard instances.count == 1, let instance = instances.first, instance.processIdentifier == running else {
            throw DesktopThemeLiveAppearance.Failure.controls
        }
        let request: DesktopThemeLiveAppearance.Request
        var temporaryDirectory: URL?
        defer {
            if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
        }
        switch app {
        case .xcode:
            let scheme = selection.palette.scheme(dark: selection.dark)
            let file = try DesktopXcodeTheme.liveImport(scheme)
            let directory = AppThemeOutputPolicy.resolve(FileManager.default.temporaryDirectory)
                .appendingPathComponent("omniwm-xcode-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            temporaryDirectory = directory
            let url = directory.appendingPathComponent(file.name + ".xccolortheme")
            try file.data.write(to: url, options: .atomic)
            request = .xcode(name: file.name, source: url)
        case .chrome:
            let manifest = try engine.policy.destination(for: DesktopChromeTheme.directory + "/manifest.json")
            let folder = URL(fileURLWithPath: manifest.deletingLastPathComponent().path, isDirectory: true)
            request = .chrome(folder: folder)
        default: return
        }
        try await DesktopThemeLiveAppearance.apply(request, to: instance)
        try Task.checkCancellation()
        status[app] = String(localized: "Updated the theme in open \(app.name).")
    }

    private func applyAppleTerminal(_ selection: DesktopThemeSelection, engine: AppThemeEngine) async throws {
        guard running(.appleTerminal) != nil else { return }
        let colors = DesktopTerminalProfile.appleColors(selection.palette.scheme(dark: selection.dark))
        let previous = UserDefaults.standard.array(forKey: "desktopTheme.terminalManagedColors") as? [Int]
        let script = DesktopTerminalProfile.appleScript(colors: colors, previous: previous)
        let result = await Task.detached {
            engine.environment.run("/usr/bin/osascript", ["-e", script], 12)
        }.value
        if result.status == 0, result.output == "applied" {
            UserDefaults.standard.set(colors, forKey: "desktopTheme.terminalManagedColors")
        }
        try Task.checkCancellation()
        switch (result.status, result.output) {
        case (0, "applied"):
            status[.appleTerminal] = String(localized: "Updated the OmniWM Desktop profile and its tabs.")
        case (0, "closed"):
            deferUntilLaunch(.appleTerminal)
        case (0, "missing"):
            status[.appleTerminal] =
                String(
                    localized: "In Terminal → Settings → Profiles, duplicate your preferred profile and name it OmniWM Desktop. Then click Apply."
                )
        case (0, "changed"):
            terminalConflict = true
            status[.appleTerminal] =
                String(
                    localized: "The profile colors were edited in Terminal. Choose Use OmniWM Colors to replace them."
                )
        default:
            status[.appleTerminal] = result.output
                .isEmpty ? String(localized: "Terminal did not apply its profile.") : result.output
        }
    }

    private func applyChatGPT(
        _ selection: DesktopThemeSelection,
        bundle: URL,
        replaceColors: Bool
    ) async throws {
        let defaults = chatGPT.defaults
        let expected = replaceColors ? nil : defaults.string(forKey: Self.chatGPTManagedDigest)
        let result: DesktopChatGPTConfig.Result
        do {
            result = try await DesktopChatGPTConfig.apply(
                selection, home: chatGPTHome, chatGPTBundle: bundle, expectedManagedDigest: expected
            )
            // A newer selection waits for this task. Record committed writes even when it has been superseded.
            defaults.set(result.managedDigest, forKey: Self.chatGPTManagedDigest)
            if result.changed { defaults.set(Date(), forKey: Self.chatGPTLastWrite) }
        } catch DesktopChatGPTConfig.Failure.conflict {
            try Task.checkCancellation()
            chatGPTConflict = true
            status[.chatGPT] =
                String(localized: "ChatGPT’s colors have changed. Choose Use OmniWM Colors to replace them.")
            return
        }
        try Task.checkCancellation()
        savedChatGPTBundle = bundle
        updateChatGPTStatus()
    }

    func applyToOpenChatGPT() {
        guard canApplyToOpenChatGPT, let selection, let bundle = savedChatGPTBundle,
              let digest = chatGPT.defaults.string(forKey: Self.chatGPTManagedDigest) else { return }
        let window = chatGPT.runningWindow(bundle)
        guard window.matchesBundle, let target = window.app else {
            updateChatGPTStatus()
            return
        }
        let session = ChatGPTWindowSession(target)
        liveChatGPT = session
        applyingToOpenChatGPT = true
        updateChatGPTStatus()
        let previous = tasks[.chatGPT]
        tasks[.chatGPT] = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            var failure: String?
            defer {
                if self.liveChatGPT === session, self.applyingToOpenChatGPT {
                    self.applyingToOpenChatGPT = false
                    self.updateChatGPTStatus()
                    if let failure { self.status[.chatGPT] = failure }
                }
            }
            do {
                guard self.selection == selection, !target.isTerminated else { return }
                let text = try self.chatGPTImportText(dark: selection.dark)
                try await session.apply(dark: selection.dark, digest: digest) {
                    try await self.chatGPT.importTheme(target, selection.dark, text)
                }
            } catch {
                if !Task.isCancelled {
                    failure = String(localized: "ChatGPT’s colors are saved. \(error.localizedDescription)")
                }
            }
        }
    }

    @discardableResult
    private func updateChatGPTStatus() -> NSRunningApplication? {
        guard let savedChatGPTBundle else { return nil }
        if applyingToOpenChatGPT || relaunchingChatGPT {
            canApplyToOpenChatGPT = false
            canRelaunchChatGPT = false
            status[.chatGPT] = applyingToOpenChatGPT
                ? String(localized: "Updating the open ChatGPT window…") : String(localized: "Relaunching ChatGPT…")
            return nil
        }
        let window = chatGPT.runningWindow(savedChatGPTBundle)
        let running = window.app
        canApplyToOpenChatGPT = running != nil && window.matchesBundle
        if canApplyToOpenChatGPT, let session = liveChatGPT, let running, session.target == running,
           let dark = selection?.dark, let digest = chatGPT.defaults.string(forKey: Self.chatGPTManagedDigest),
           session.applied[dark] == digest
        {
            canRelaunchChatGPT = false
            status[.chatGPT] = String(localized: "Updated the open ChatGPT window.")
            return nil
        }
        let saved = chatGPT.defaults.object(forKey: Self.chatGPTLastWrite) as? Date
        let state = ChatGPTThemeLoadState(running: running != nil, launched: running?.launchDate, saved: saved)
        status[.chatGPT] = state.message
        canRelaunchChatGPT = state == .needsRelaunch && canApplyToOpenChatGPT && running?.launchDate != nil
        return canRelaunchChatGPT ? running : nil
    }

    private static func runningChatGPTApplications() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: DesktopThemeApp.chatGPT.bundleID)
            .filter { !$0.isTerminated }
    }

    func chatGPTImportText(dark: Bool) throws -> String {
        guard savedChatGPTBundle != nil, let selection,
              let receipt = chatGPT.defaults.string(forKey: Self.chatGPTManagedDigest)
        else { throw ChatGPTDesktopTheme.ReadFailure.appearance }
        return try ChatGPTDesktopTheme.importText(
            for: selection, dark: dark, in: chatGPTHome, expectedManagedDigest: receipt
        )
    }

    func relaunchChatGPT() async throws {
        guard let target = updateChatGPTStatus(), let url = target.bundleURL else { return }
        relaunchingChatGPT = true
        updateChatGPTStatus()
        defer {
            relaunchingChatGPT = false
            updateChatGPTStatus()
        }
        try await ChatGPTThemeRelaunch.afterQuit(
            requestQuit: { target.terminate() }, hasTerminated: { target.isTerminated }
        ) {
            // Load the newest selection if a write started while ChatGPT was quitting.
            while let pending = self.tasks[.chatGPT] {
                await pending.value
                if self.tasks[.chatGPT] == pending { break }
            }
            guard Self.runningChatGPTApplications().isEmpty else { return }
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func running(_ app: DesktopThemeApp) -> pid_t? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first {
            return running.processIdentifier
        }
        deferUntilLaunch(app)
        return nil
    }

    private func deferUntilLaunch(_ app: DesktopThemeApp) {
        waitingForLaunch.insert(app)
        status[app] = String(localized: "Waiting for \(app.name) to open.")
    }

    func adoptColors(_ app: DesktopThemeApp) {
        guard enabled.contains(app), selection != nil else { return }
        switch app {
        case .chatGPT where chatGPTConflict:
            apply(app, replaceChatGPTColors: true)
            return
        case .appleTerminal where terminalConflict:
            UserDefaults.standard.removeObject(forKey: "desktopTheme.terminalManagedColors")
        default: return
        }
        apply(app)
    }

    private var chatGPTHome: URL {
        if let path = engine?.environment.variables["CODEX_HOME"],
           path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return (engine?.policy.home ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(".codex")
    }

    private func filePlan(
        _ app: DesktopThemeApp, bundle: URL, selection: DesktopThemeSelection, engine: AppThemeEngine
    ) throws -> (AppThemeTarget, AppThemeEngine)? {
        let scheme = selection.palette.scheme(dark: selection.dark)
        if let path = app.editorSettingsPath {
            return (try DesktopCodeEditorTheme.target(app: app, path: path, scheme: scheme), engine)
        }
        var scopedEngine = engine
        switch app {
        case .iTerm2:
            return (try DesktopTerminalProfile.iTermTarget(scheme: scheme), engine)
        case .zed:
            return try DesktopZedTheme.plan(palette: selection.palette, engine: engine)
        case .lattice:
            guard DesktopLatticeTheme.supportsLiveReload(in: bundle) else {
                throw DesktopLatticeTheme.Failure.unsupportedVersion
            }
            return try DesktopLatticeTheme.plan(palette: selection.palette, engine: engine)
        case .obsidian:
            guard let obsidianVault, obsidianVault.hasPrefix("/"),
                  let directory = DesktopObsidianTheme.configDirectory(in: URL(fileURLWithPath: obsidianVault))
            else {
                return nil
            }
            scopedEngine.policy = engine.policy.restricted(to: directory)
            return (DesktopObsidianTheme.target(configDirectory: directory, palette: selection.palette), scopedEngine)
        case .xcode:
            let home = AppThemeOutputPolicy.resolve(engine.policy.home)
            let directory = home.appendingPathComponent("Library/Developer/Xcode/UserData/FontAndColorThemes")
            scopedEngine.policy = engine.policy.restricted(to: directory)
            let target = try DesktopXcodeTheme.target(
                directory: directory, scheme: scheme, dark: selection.dark,
                modern: DesktopXcodeTheme.supportsWorkspaceThemes(in: bundle)
            )
            return (target, scopedEngine)
        case .chrome:
            return (try DesktopChromeTheme.target(scheme: scheme), engine)
        default: return nil
        }
    }

    func fileReview(_ app: DesktopThemeApp) throws -> AppThemingReview? {
        guard let engine, let selection, enabled.contains(app), let paths = fileConflicts[app],
              let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID),
              let (target, fileEngine) = try filePlan(app, bundle: bundle, selection: selection, engine: engine)
        else {
            return nil
        }
        let preview = AppThemePreview(engine: fileEngine, dark: selection.dark) { selection.palette }
        let changes = try preview.changes(for: target, onlyExisting: true).filter { paths.contains($0.display) }
        guard !changes.isEmpty else { return nil }
        let approvals = Dictionary(uniqueKeysWithValues: changes.compactMap { change in
            change.beforeDigest.map { (change.url.path, $0) }
        })
        let message = switch app {
        case .iTerm2: String(localized: "The existing profile will be backed up before replacement.")
        case .lattice: String(
                localized: "OmniWM will back up the listed files and select its palette in Lattice. Other Lattice settings won’t change."
            )
        case .zed,
             .obsidian,
             .xcode,
             .chrome:
            String(localized: "The existing theme file will be backed up before replacement.")
        default:
            String(localized: "Your \(app.name) settings will be backed up before the color entries are updated.")
        }
        return AppThemingReview(
            title: app == .iTerm2
                ? String(localized: "Replace iTerm2 Profile")
                : String(localized: "Replace \(app.name) Colors"),
            message: message,
            confirmTitle: String(localized: "Back Up and Replace"),
            changes: changes
        ) { [weak self] in
            self?.apply(app, approvals: approvals)
        }
    }
}
