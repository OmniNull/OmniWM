// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor @Observable
final class ConfigScriptController {
    nonisolated static let fileName = "init.luau"

    private struct Input: Equatable {
        var versions: [URL: ConfigScriptFileVersion]
        var hyperMask: UInt32
    }

    @ObservationIgnored private(set) weak var wmController: WMController?
    @ObservationIgnored var eventObservers: ConfigScriptEventObservers?
    private let fileURL: URL
    let settings: SettingsStore
    let observation: SettingsFileObservation
    let loader: ConfigScriptLoader
    let timerSleep: ConfigScriptTimerSleep
    let timerNow: ConfigScriptTimerNow
    @ObservationIgnored var timerWorker: Task<Void, Never>?
    private let didChangeBindings: @MainActor (ConfigScriptShortcutResolution) -> Void
    @ObservationIgnored var onDiagnosticChanged: (@MainActor (String?) -> Void)?
    @ObservationIgnored var onRulesChanged: (@MainActor () -> Void)?
    @ObservationIgnored var onCommandsChanged: (@MainActor () -> Void)?
    @ObservationIgnored var onReloadProcessed: (@MainActor () -> Void)?
    @ObservationIgnored private var requested: Input?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored var launchJobs = ConfigScriptLaunchJobs()
    @ObservationIgnored var launchExpiry: (@MainActor () -> LauncherExpiry)?
    @ObservationIgnored var launchBurstNow: ConfigScriptTimerNow?
    #if OMNIWM_SCRIPT_ARC_AUDIT
        @ObservationIgnored var auditNextLaunchDelivery = false
    #endif
    private(set) var acceptedBindings: [ConfigScriptBinding] = []
    @ObservationIgnored private(set) var acceptedNamedModes: [ConfigScriptNamedMode] = []
    private(set) var acceptedRules: [ConfigScriptRule] = []
    private(set) var acceptedCommands: [ConfigScriptNamedCommand] = []
    @ObservationIgnored var widgetCommandFunctions: [String: Int] = [:]
    private(set) var maskedBindingChords: Set<KeyBinding> = []
    @ObservationIgnored private var acceptedFiles: Set<URL> = []
    @ObservationIgnored private var bindingConflict: String?
    @ObservationIgnored private var acceptedRuleConflict: String?
    @ObservationIgnored private(set) var acceptedMask: UInt32 = 0
    @ObservationIgnored private var loadError: String?
    @ObservationIgnored var callbackQueue: ConfigScriptCallbackQueue?
    @ObservationIgnored private var callbackError: String?
    let recipeStore: FlexRecipeStore?
    @ObservationIgnored var recipeRuntime = ConfigRecipeRuntime()
    @ObservationIgnored var joinedPressRoutes: [Int: ConfigScriptPressRoutes.Route]?
    @ObservationIgnored var joinedPressQueues = ConfigScriptPressRoutes.Queues(repeating: nil)
    @ObservationIgnored private(set) var userEvaluation: ConfigScriptEvaluation?
    @ObservationIgnored private var recipeSettingsRuleIDs: [UUID] = []
    var recipeDiagnostics: [String: String] = [:]
    var recipeStateRevision: UInt64 = 0
    @ObservationIgnored var onRecipeRegistryProcessed: (@MainActor () -> Void)?
    @ObservationIgnored var onRecipePreparationStarted: (@MainActor (String) -> Void)?
    @ObservationIgnored private(set) var diagnostic: String?
    @ObservationIgnored private var shortcutInputs: ShortcutInputs?
    @ObservationIgnored private var shortcutResolution = ConfigScriptShortcutResolution()

    var awaitingInitialUserLoad: Bool {
        requested != nil && !recipeRuntime.didStart
    }

    var effectiveBindings: [HotkeyBinding] {
        shortcutResolution.scriptBindings
    }

    struct ShortcutInputs: Equatable {
        let base: [HotkeyBinding]
        let hyperMask: UInt32
        let overviewEnabled: Bool
        let quakeEnabled: Bool

        @MainActor
        init(base: [HotkeyBinding], settings: SettingsStore) {
            self.base = base.filter { !$0.command.isPresentationLocal }
            hyperMask = settings.hyperKeyModifiers.carbonMask
            overviewEnabled = settings.overview.enabled
            quakeEnabled = settings.quakeTerminal.enabled
        }
    }

    init(
        fileURL: URL,
        settings: SettingsStore,
        loader: ConfigScriptLoader = ConfigScriptLoader(),
        wmController: WMController? = nil,
        recipeStore: FlexRecipeStore? = nil,
        timerSleep: @escaping ConfigScriptTimerSleep = { try await Task.sleep(for: $0) },
        timerNow: @escaping ConfigScriptTimerNow = { ContinuousClock().now },
        didChangeBindings: @escaping @MainActor (ConfigScriptShortcutResolution) -> Void
    ) {
        self.wmController = wmController
        self.fileURL = fileURL.standardizedFileURL
        self.settings = settings
        self.loader = loader
        self.recipeStore = recipeStore
        self.timerSleep = timerSleep
        self.timerNow = timerNow
        self.didChangeBindings = didChangeBindings
        observation = SettingsFileObservation(
            directoryURL: self.fileURL.deletingLastPathComponent(),
            fileURL: self.fileURL
        )
    }

    isolated deinit {
        recipeRuntime.startup?.cancel()
        for recipe in recipeRuntime.accepted.values {
            recipe.observer?.stop()
            recipe.timerWorker?.cancel()
            recipe.queue?.retire()
        }
        launchJobs.retire()
        eventObservers?.stop()
        callbackQueue?.retire()
        timerWorker?.cancel()
    }

    func start() {
        guard requested == nil else { return }
        recipeRuntime.stopped = false
        observation.onPossibleChange = { [weak self] url in
            guard let self else { return }
            requestCurrent(changed: observation.filesAffected(by: url))
        }
        observation.start()
        requestCurrent()
    }

    func stop() {
        observation.onPossibleChange = nil
        observation.stop()
        job?.cancel()
        job = nil
        requested = nil
        stopRecipeRuntime()
        joinedPressRoutes = nil
        joinedPressQueues = .init(repeating: nil)
        userEvaluation = nil
        retireCallbacks()
        launchJobs.retire()
        acceptedNamedModes = []
        wmController?.initialPlacementPolicies = ConfigPlacementPolicies()
        wmController?.scriptFocusPolicies = []
        if let hotkeys = wmController?.hotkeys {
            hotkeys.retireHeldBindings()
            hotkeys.updateNamedKeyModes(NamedKeyModes())
        }
        if !acceptedCommands.isEmpty {
            acceptedCommands.removeAll()
            onCommandsChanged?()
        }
    }

    private func requestCurrent(changed: Set<URL>? = nil) {
        var versions = requested?.versions ?? [:]
        let affected = changed ?? [fileURL]
        for path in affected where path == fileURL || versions[path] != nil {
            versions[path] = ConfigScriptFileVersion(at: path)
        }
        observation.refresh(files: versions.mapValues(\.targetFingerprint))
        let input = Input(versions: versions, hyperMask: settings.hyperKeyModifiers.carbonMask)
        guard input != requested else { return }
        requested = input
        if job == nil { schedule(input) }
    }

    private func schedule(_ input: Input) {
        job = Task { [weak self, fileURL, loader] in
            let load = await loader.load(fileURL: fileURL, hyperMask: input.hyperMask)
            guard !Task.isCancelled else { return }
            self?.finish(load, input: input)
        }
    }

    private func finish(_ load: ConfigScriptLoad, input: Input) {
        job = nil
        guard let requested else { return }
        let paths = acceptedFiles.union(load.versions.keys)
        var current = Dictionary(uniqueKeysWithValues: paths.map { ($0, ConfigScriptFileVersion(at: $0)) })
        observation.refresh(files: current.mapValues(\.targetFingerprint))
        for path in paths { current[path] = ConfigScriptFileVersion(at: path) }
        let mask = settings.hyperKeyModifiers.carbonMask
        let updated = Input(versions: current, hyperMask: mask)
        self.requested = updated
        guard input == requested, input.hyperMask == mask,
              load.versions.allSatisfy({ current[$0.key] == $0.value })
        else {
            schedule(updated)
            return
        }
        if publish(load, hyperMask: mask) {
            acceptedFiles = Set(load.versions.keys)
            self.requested = Input(versions: load.versions, hyperMask: mask)
            if current.count != load.versions.count {
                observation.refresh(files: load.versions.mapValues(\.targetFingerprint))
            }
        }
        startRecipesAfterUserLoad()
        onReloadProcessed?()
    }

    @discardableResult
    func apply(_ load: ConfigScriptLoad, hyperMask: UInt32) -> Bool {
        guard load.versions.allSatisfy({ ConfigScriptFileVersion(at: $0.key) == $0.value }) else { return false }
        _ = publish(load, hyperMask: hyperMask)
        return true
    }

    struct UnpublishedRefusal: Error {
        let diagnostic: String
        var recipeName: String?
    }

    static func enqueue(
        _ function: Int, from script: inout ConfigScriptController?, controller: WMController
    ) throws(UnpublishedRefusal) -> ExternalCommandResult {
        guard let script else { return .notFound }
        if let routes = script.joinedPressRoutes {
            guard let route = routes[function] else { return .notFound }
            let result = script.enqueueJoined(function, route: route, controller: controller)
            if result == .windowActionFailed, let queue = script.joinedPressQueues[route.slot],
               let diagnostic = queue.declarations[function]?.fullQueueDiagnostic
            {
                throw UnpublishedRefusal(diagnostic: diagnostic, recipeName: script.recipeName(for: queue))
            }
            return result
        }
        let result = ConfigScriptCallbackQueue.enqueue(function, in: &script.callbackQueue, controller: controller)
        if result == .windowActionFailed,
           let message = script.callbackQueue?.declarations[function]?.fullQueueDiagnostic,
           script.callbackError != message
        {
            throw UnpublishedRefusal(diagnostic: message)
        }
        return result
    }

    func publishCallbackDiagnostic(_ message: String) {
        guard callbackError != message else { return }
        callbackError = message
        publishDiagnostics()
    }

    @inline(__always)
    func publishEnqueueRefusal(_ error: UnpublishedRefusal) {
        if let name = error.recipeName {
            if recipeDiagnostics[name] != error.diagnostic { recipeDiagnostics[name] = error.diagnostic }
        } else {
            publishCallbackDiagnostic(error.diagnostic)
        }
    }

    func reportCallbackError(_ error: ConfigScriptError) {
        publishCallbackDiagnostic(description(source: error.source, line: error.line, message: error.message))
    }

    private func ruleConflict(_ rules: [ConfigScriptRule]) -> String? {
        guard !rules.isEmpty, !settings.appRules.isEmpty else { return nil }
        let baseIDs = Set(settings.appRules.map(\.id))
        guard let row = rules.first(where: { baseIDs.contains($0.rule.id) }) else { return nil }
        return description(
            source: row.source,
            line: row.line,
            message: "Rule ID \(row.rule.id) conflicts with Settings."
        )
    }

    func description(source: String, line: Int?, message: String) -> String {
        let path = source.hasPrefix("/") ? source : fileURL.deletingLastPathComponent().appendingPathComponent(source)
            .path
        let location = line.map { ":\($0)" } ?? ""
        return "\(path)\(location): \(message)"
    }

    private func updateDiagnostic(_ value: String?) {
        guard diagnostic != value else { return }
        diagnostic = value
        if let value { Log.config.error(value) }
        onDiagnosticChanged?(value)
    }
}

extension ConfigScriptController {
    private func replaceCallbackQueue(
        _ evaluation: ConfigScriptEvaluation?, bindings: [ConfigScriptBinding], commands: [ConfigScriptNamedCommand]
    ) {
        let controller = wmController
        if joinedPressRoutes != nil {
            let ids = Set(effectiveBindings.lazy.filter { $0.id.hasPrefix("script:") }.map(\.id))
            let modes = Set(userEvaluation?.namedModes.map(\.id) ?? [])
            controller?.hotkeys.retireHeldBindings(bindingIDs: ids, namedModeIDs: modes)
        } else {
            controller?.hotkeys.retireHeldBindings()
        }
        retireCallbacks()
        for command in commands where command.fromWidgets {
            widgetCommandFunctions[command.name] = command.function
        }
        callbackQueue = evaluation?.generation.map { ConfigScriptCallbackQueue(
            generation: $0, bindings: bindings, commands: commands, events: evaluation?.events ?? [],
            fullQueueDiagnostic: { source, line in
                description(
                    source: source,
                    line: line,
                    message: "Callback queue is full. This press was dropped."
                )
            }
        ) }
        let timerSetup = installTimers(evaluation?.timers ?? [])
        callbackQueue?.activate(owner: self, controller: controller, timerSetup: timerSetup)
    }

    private func retireCallbacks() {
        if let callbackQueue { launchJobs.retire(generation: callbackQueue.ruleApplyGeneration) }
        timerWorker?.cancel()
        timerWorker = nil
        eventObservers?.stop()
        eventObservers = nil
        callbackQueue?.retire()
        callbackQueue = nil
        widgetCommandFunctions.removeAll()
    }
}

extension ConfigScriptController {
    private func publish(_ load: ConfigScriptLoad, hyperMask: UInt32) -> Bool {
        switch load.result {
        case let .failure(error):
            loadError = description(source: error.source, line: error.line, message: error.message)
        case let .success(evaluation):
            let declarations = evaluation?.bindings ?? []
            let rules = evaluation?.rules ?? []
            let inputs = ShortcutInputs(base: settings.hotkeyBindings, settings: settings)
            let validated = ConfigScriptValidatedShortcuts(
                declarations,
                parsedWith: hyperMask,
                hyperMask: inputs.hyperMask
            )
            let conflict = bindingDiagnostic(validated.error)
                ?? (rules == acceptedRules ? acceptedRuleConflict : ruleConflict(rules))
            if let conflict {
                loadError = conflict
            } else {
                publishUser(evaluation, validated: validated, inputs: inputs, hyperMask: hyperMask)
                return true
            }
        }
        publishDiagnostics()
        return false
    }

    private func publishUser(
        _ evaluation: ConfigScriptEvaluation?, validated: ConfigScriptValidatedShortcuts,
        inputs: ShortcutInputs, hyperMask: UInt32
    ) {
        let declarations = evaluation?.bindings ?? []
        let commands = evaluation?.namedCommands ?? []
        let rules = evaluation?.rules ?? []
        replaceCallbackQueue(evaluation, bindings: declarations, commands: commands)
        callbackError = nil
        userEvaluation = evaluation
        acceptedMask = hyperMask
        acceptedRuleConflict = nil
        loadError = nil
        if joinedPressRoutes != nil {
            acceptedNamedModes = evaluation?.namedModes ?? []
            if let evaluation, evaluation.readsMonitorFrames, let controller = wmController {
                callbackQueue?.prepareMonitorFrames(for: controller)
            }
            let events = evaluation?.events ?? []
            installEvents(events, deliverReloaded: false)
            reconcileRecipes()
            if let controller = wmController {
                publishReloaded(events.contains { $0.kind == .configReloaded }, controller: controller)
            }
            return
        }
        (acceptedBindings, acceptedNamedModes) = (declarations, evaluation?.namedModes ?? [])
        acceptedRules = rules
        wmController?.initialPlacementPolicies = ConfigPlacementPolicies(evaluation?.placements ?? [])
        wmController?.scriptFocusPolicies = evaluation?.focusPolicies ?? []
        let commandsChanged = commands != acceptedCommands
        if commandsChanged { acceptedCommands = commands }
        let rulesChanged = settings.setScriptAppRules(rules.map(\.rule))
        let previous = shortcutResolution
        let resolved = resolve(validated, inputs: inputs)
        if let evaluation, evaluation.readsMonitorFrames, let controller = wmController {
            callbackQueue?.prepareMonitorFrames(for: controller)
        }
        if rulesChanged { onRulesChanged?() }
        if previous.scriptBindings != resolved.scriptBindings || previous.namedModes != resolved.namedModes
            || previous.overrides != resolved.overrides || previous.commandLabels != resolved.commandLabels
        {
            didChangeBindings(resolved)
        }
        if commandsChanged { onCommandsChanged?() }
        publishDiagnostics(overrides: resolved.overrides)
        installEvents(evaluation?.events ?? [])
    }

    func resolveBindings(for base: [HotkeyBinding]) -> ConfigScriptShortcutResolution {
        let inputs = ShortcutInputs(base: base, settings: settings)
        if let requested, requested.hyperMask != inputs.hyperMask {
            requestCurrent()
        }
        if inputs == shortcutInputs { return shortcutResolution }
        if joinedPressRoutes != nil {
            reconcileRecipes(base: base, notifyBindings: false)
            return shortcutResolution
        }
        let validated = ConfigScriptValidatedShortcuts(
            acceptedBindings, parsedWith: acceptedMask, hyperMask: inputs.hyperMask
        )
        return resolve(validated, inputs: inputs)
    }

    private func resolve(
        _ validated: ConfigScriptValidatedShortcuts, inputs: ShortcutInputs
    ) -> ConfigScriptShortcutResolution {
        let resolved = validated.resolve(base: inputs.base, modes: acceptedNamedModes, settings: settings)
        shortcutInputs = inputs
        shortcutResolution = resolved
        if maskedBindingChords != validated.masked { maskedBindingChords = validated.masked }
        bindingConflict = bindingDiagnostic(validated.error)
        return resolved
    }

    private func bindingDiagnostic(_ error: ConfigScriptError?) -> String? {
        error.map { description(source: $0.source, line: $0.line, message: $0.message) }
    }

    func refreshRuleConflicts() {
        acceptedRuleConflict = ruleConflict(userEvaluation?.rules ?? [])
        if joinedPressRoutes != nil, recipeSettingsRuleIDs != settings.appRules.map(\.id) {
            reconcileRecipes()
        } else {
            publishDiagnostics()
        }
    }

    private var loadDiagnostic: String? {
        loadError ?? bindingConflict ?? acceptedRuleConflict
    }

    func publishDiagnostics(overrides: [ConfigScriptShortcutOverride]? = nil) {
        let configError = loadDiagnostic
        if let configError, let callbackError {
            updateDiagnostic("\(configError)\n\(callbackError)")
        } else {
            updateDiagnostic(configError ?? callbackError)
        }
        settings.publishConfigScriptErrors(load: configError, callback: callbackError, overrides: overrides)
    }

    func applyRecipePublication(
        _ publication: ConfigScriptRecipePublication, base: [HotkeyBinding]? = nil, notifyBindings: Bool = true
    ) {
        let previous = shortcutResolution
        let resolved = publication.shortcuts
        let commandsChanged = publication.commands != acceptedCommands
        let routes = recipeRoutes()
        joinedPressRoutes = routes?.lookup
        joinedPressQueues = routes?.queues ?? .init(repeating: nil)
        widgetCommandFunctions = Dictionary(uniqueKeysWithValues: publication.commands.compactMap {
            $0.fromWidgets ? ($0.name, $0.function) : nil
        })
        shortcutInputs = ShortcutInputs(base: base ?? settings.hotkeyBindings, settings: settings)
        shortcutResolution = resolved
        wmController?.initialPlacementPolicies = ConfigPlacementPolicies(publication.placements)
        wmController?.scriptFocusPolicies = publication.focusPolicies
        recipeSettingsRuleIDs = settings.appRules.map(\.id)
        if let recipeStore {
            ConfigScriptEventObservers.orderRecipes(
                recipeStore.recipes.compactMap { recipeRuntime.accepted[$0.name]?.observer }
            )
        }
        if commandsChanged { acceptedCommands = publication.commands }
        if acceptedBindings != publication.bindings { acceptedBindings = publication.bindings }
        if acceptedRules != publication.rules { acceptedRules = publication.rules }
        if maskedBindingChords != publication.userMasked { maskedBindingChords = publication.userMasked }
        bindingConflict = bindingDiagnostic(publication.userError)
        let rulesChanged = settings.setScriptAppRules(publication.rules.map(\.rule))
        if rulesChanged { onRulesChanged?() }
        if notifyBindings, previous != resolved { didChangeBindings(resolved) }
        if commandsChanged { onCommandsChanged?() }
        publishDiagnostics(overrides: resolved.overrides)
    }
}
