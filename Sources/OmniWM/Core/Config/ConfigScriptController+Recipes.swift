// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ConfigRecipeRuntime {
    struct Accepted {
        let prepared: PreparedFlexRecipe
        var queue: ConfigScriptCallbackQueue?
        var observer: ConfigScriptEventObservers?
        var timerWorker: Task<Void, Never>?
    }

    struct Generation {
        weak var value: ConfigScriptGeneration?
    }

    var accepted: [String: Accepted] = [:]
    var queues: [UInt64: ConfigScriptCallbackQueue] = [:]
    var generations: [Generation] = []
    weak var prepared: PreparedFlexRecipe?
    var preparing: String?
    var preparationRevision: UInt64 = 0
    var didStart = false
    var startup: Task<Void, Never>?
    var stopped = false
}

@MainActor
struct ConfigScriptPressRoutes {
    typealias Queues = InlineArray<9, ConfigScriptCallbackQueue?>

    struct Route {
        let slot: Int
        let reads: ConfigScriptReads
    }

    private(set) var queues = Queues(repeating: nil)
    private(set) var lookup: [Int: Route] = [:]

    mutating func add(_ queue: ConfigScriptCallbackQueue, at slot: Int) {
        queues[slot] = queue
        for (function, declaration) in queue.declarations {
            lookup[function] = Route(slot: slot, reads: declaration.reads)
        }
    }
}

extension ConfigScriptController {
    func prepareRecipe(_ recipe: FlexRecipe) async throws -> PreparedFlexRecipe {
        do {
            return try await prepareInstalledRecipe(recipe)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            recipeDiagnostics[recipe.name] = error.localizedDescription
            throw error
        }
    }

    private func prepareInstalledRecipe(_ recipe: FlexRecipe, restoring: Bool = false) async throws
        -> PreparedFlexRecipe
    {
        guard !awaitingInitialUserLoad, restoring || recipeRuntime.startup == nil else {
            throw FlexRecipeStore.Failure("Wait for OmniFlex to finish restoring the configuration.")
        }
        guard let recipeStore, !recipeRuntime.stopped else {
            throw FlexRecipeStore.Failure("\(recipe.name) is not installed.")
        }
        let installed = try installedRecipe(in: recipeStore, matching: recipe)
        recipeRuntime.generations.removeAll { $0.value == nil }
        guard recipeRuntime.preparing == nil, recipeRuntime.prepared == nil,
              recipeRuntime.generations.count <= FlexRecipeStore.maximumEnabled
        else { throw FlexRecipeStore.Failure("Another OmniFlex generation is pending. Try again when it finishes.") }
        let revision = recipeRuntime.preparationRevision
        recipeRuntime.preparing = recipe.name
        defer { recipeRuntime.preparing = nil }
        let scriptStore = recipeRuntime.accepted[recipe.name]?.prepared.store
            ?? ConfigScriptStore(fileURL: recipeStore.storeURL(for: recipe.name))
        let root = try ConfigScriptRoot(recipe: recipe, store: scriptStore)
        let mask = settings.hyperKeyModifiers.carbonMask
        let load = await loader.load(root: root, hyperMask: mask)
        try Task.checkCancellation()
        guard revision == recipeRuntime.preparationRevision else { throw CancellationError() }
        let evaluation: ConfigScriptEvaluation
        switch load.result {
        case let .success(value?):
            evaluation = value
        case let .failure(error):
            let url = error.source.hasPrefix("/") ? error.source : recipe.folder.appending(path: error.source).path
            let line = error.line.map { ":\($0)" } ?? ""
            throw FlexRecipeStore.Failure("\(recipe.name): \(url)\(line): \(error.message)")
        case .success(nil):
            throw FlexRecipeStore.Failure("\(recipe.name): The recipe entry is missing.")
        }
        if let generation = evaluation.generation {
            recipeRuntime.generations.append(.init(value: generation))
        }
        let prepared = PreparedFlexRecipe(
            recipe: recipe, installed: installed, evaluation: evaluation, versions: load.versions, hyperMask: mask,
            store: scriptStore
        )
        try checkRecipe(prepared, requirePreviewMask: !restoring)
        _ = try joinedRecipePublication(replacing: prepared)
        recipeRuntime.prepared = prepared
        return prepared
    }

    private func installedRecipe(in recipeStore: FlexRecipeStore, matching recipe: FlexRecipe) throws -> FlexRecipe {
        guard let installed = recipeStore.recipes.first(where: { $0.name == recipe.name })
        else { throw FlexRecipeStore.Failure("\(recipe.name) is not installed.") }
        guard recipe.version == installed.version || installed.enabled else {
            throw FlexRecipeStore.Failure("Turn on \(recipe.name) before preparing its runtime update.")
        }
        let expectedFolder = recipeStore.folder(for: recipe.name, version: recipe.version)
            .resolvingSymlinksInPath().standardizedFileURL
        let rootFolder = recipeStore.root.resolvingSymlinksInPath().standardizedFileURL
        guard recipe.folder == expectedFolder, expectedFolder.path.hasPrefix(rootFolder.path + "/"),
              recipe.receipt.version == recipe.version,
              try ShellStyleInstaller.receipt(in: recipe.folder) == recipe.receipt,
              installed.receipt.origin == recipe.receipt.origin, installed.receipt.source == recipe.receipt.source
        else { throw FlexRecipeStore.Failure("\(recipe.name) changed. Prepare it again.") }
        return installed
    }

    func turnOnRecipe(_ prepared: PreparedFlexRecipe) throws {
        guard prepared.recipe == prepared.installed,
              recipeRuntime.accepted[prepared.recipe.name] == nil
        else { throw prepared.failure("The recipe changed. Prepare it again.") }
        _ = try commitRecipe(prepared, replacingVersion: false)
    }

    @discardableResult
    func switchRecipe(_ prepared: PreparedFlexRecipe) throws -> URL {
        guard prepared.installed.enabled, let oldVersion = ReleaseVersion(prepared.installed.version),
              let newVersion = ReleaseVersion(prepared.recipe.version), oldVersion < newVersion,
              recipeRuntime.accepted[prepared.recipe.name] != nil
        else { throw prepared.failure("The enabled version changed. Prepare the update again.") }
        return try commitRecipe(prepared, replacingVersion: true)
    }

    func userRecipePublication(base: [HotkeyBinding]? = nil) -> ConfigScriptRecipePublication {
        let inputs = ShortcutInputs(base: base ?? settings.hotkeyBindings, settings: settings)
        let bindings = userEvaluation?.bindings ?? []
        let modes = userEvaluation?.namedModes ?? []
        let validated = ConfigScriptValidatedShortcuts(bindings, parsedWith: acceptedMask, hyperMask: inputs.hyperMask)
        let resolved = validated.resolve(base: inputs.base, modes: modes, settings: settings)
        var publication = ConfigScriptRecipePublication(
            shortcuts: resolved, user: userEvaluation, preservingRegistrations: true
        )
        publication.userMasked = validated.masked
        publication.userError = validated.error
        return publication
    }

    func discardRecipe(_ prepared: PreparedFlexRecipe) {
        guard recipeRuntime.prepared === prepared else { return }
        recipeRuntime.prepared = nil
    }

    func turnOffRecipe(_ name: String) throws {
        guard let recipeStore else { throw FlexRecipeStore.Failure("\(name) is not installed.") }
        try saveRecipeChange(in: recipeStore) {
            try recipeStore.setEnabled(name, false)
        } publish: {
            if self.recipeRuntime.preparing == name { self.recipeRuntime.preparationRevision &+= 1 }
            if self.recipeRuntime.prepared?.recipe.name == name { self.recipeRuntime.prepared = nil }
            if self.retireRecipe(name) {
                self.reconcileRecipes()
            }
            self.recipeDiagnostics[name] = nil
        }
    }

    private func checkRecipe(_ prepared: PreparedFlexRecipe, requirePreviewMask: Bool) throws {
        let recipe = prepared.recipe
        guard !recipeRuntime.stopped, !awaitingInitialUserLoad,
              !requirePreviewMask || prepared.hyperMask == settings.hyperKeyModifiers.carbonMask,
              recipeStore?.recipes.first(where: { $0.name == recipe.name }) == prepared.installed,
              try ShellStyleInstaller.receipt(in: recipe.folder) == recipe.receipt,
              prepared.versions.allSatisfy({ ConfigScriptFileVersion(at: $0.key) == $0.value })
        else { throw prepared.failure("The recipe changed. Prepare it again.") }
    }

    private func commitRecipe(
        _ prepared: PreparedFlexRecipe, replacingVersion: Bool, requirePreviewMask: Bool = true
    ) throws -> URL {
        guard let recipeStore, recipeRuntime.prepared === prepared,
              let index = recipeStore.recipes.firstIndex(where: { $0.name == prepared.recipe.name })
        else { throw prepared.failure("The recipe changed. Prepare it again.") }
        guard recipeRuntime.accepted[prepared.recipe.name] != nil
            || recipeRuntime.accepted.count < FlexRecipeStore.maximumEnabled
        else { throw prepared.failure("At most \(FlexRecipeStore.maximumEnabled) OmniFlex recipes can be on at once.") }
        try checkRecipe(prepared, requirePreviewMask: requirePreviewMask)
        let publication = try joinedRecipePublication(replacing: prepared)
        var recipes = recipeStore.recipes
        recipes[index] = prepared.recipe
        recipes[index].enabled = true
        try saveRecipeChange(in: recipeStore) {
            if replacingVersion {
                try recipeStore.replace(recipes)
            } else {
                try recipeStore.setEnabled(prepared.recipe.name, true)
            }
        } publish: {
            self.recipeRuntime.prepared = nil
            self.activateRecipe(prepared, at: index)
            self.applyRecipePublication(publication)
            self.recipeDiagnostics[prepared.recipe.name] = nil
            self.publishRecipeReloaded(prepared)
        }
        return prepared.installed.folder
    }

    private func saveRecipeChange(
        in store: FlexRecipeStore, saving: () throws -> Void, publish: () -> Void
    ) throws {
        let onChange = store.onChange
        store.onChange = nil
        do {
            try saving()
        } catch {
            store.onChange = onChange
            throw error
        }
        publish()
        store.onChange = onChange
        onChange?()
    }

    private func joinedRecipePublication(replacing prepared: PreparedFlexRecipe) throws
        -> ConfigScriptRecipePublication
    {
        var publication = userRecipePublication()
        let mask = settings.hyperKeyModifiers.carbonMask
        for installed in recipeStore?.recipes ?? [] {
            if installed.name == prepared.recipe.name {
                try publication.add(prepared, settings: settings, hyperMask: mask)
            } else if let accepted = recipeRuntime.accepted[installed.name] {
                try publication.add(accepted.prepared, settings: settings, hyperMask: mask)
            }
        }
        return publication
    }

    func reconcileRecipes(base: [HotkeyBinding]? = nil, notifyBindings: Bool = true) {
        var publication = userRecipePublication(base: base)
        let mask = settings.hyperKeyModifiers.carbonMask
        guard let recipeStore else { return }
        let current = Set(recipeStore.recipes.map(\.name))
        for name in Array(recipeRuntime.accepted.keys) where !current.contains(name) { retireRecipe(name) }
        var next = recipeStore.recipes
        var clashes: [String: String] = [:]
        for index in next.indices {
            let name = next[index].name
            guard let accepted = recipeRuntime.accepted[name] else { continue }
            do {
                try publication.add(accepted.prepared, settings: settings, hyperMask: mask)
            } catch {
                retireRecipe(name)
                next[index].enabled = false
                clashes[name] = error.localizedDescription
            }
        }
        if clashes.isEmpty {
            applyRecipePublication(publication, base: base, notifyBindings: notifyBindings)
            return
        }
        do {
            try saveRecipeChange(in: recipeStore) {
                try recipeStore.replace(next)
            } publish: {
                for (name, message) in clashes { self.recipeDiagnostics[name] = message + " The recipe was turned off."
                }
                self.applyRecipePublication(publication, base: base, notifyBindings: notifyBindings)
            }
        } catch {
            applyRecipePublication(publication, base: base, notifyBindings: notifyBindings)
            for (name, message) in clashes {
                recipeDiagnostics[name] = message + " The recipe was withdrawn for this session. Off could not be saved: "
                    + error.localizedDescription
            }
        }
    }

    func startRecipesAfterUserLoad() {
        guard let recipeStore, !recipeRuntime.didStart else { return }
        recipeRuntime.didStart = true
        do {
            try recipeStore.load()
        } catch {
            Log.config.error("OmniFlex recipes: \(error.localizedDescription)")
            return
        }
        let enabled = recipeStore.enabled
        guard !enabled.isEmpty else { return }
        recipeRuntime.startup = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.recipeRuntime.startup = nil }
            }
            for recipe in enabled {
                guard let self, !Task.isCancelled else { return }
                await restoreEnabledRecipe(recipe, in: recipeStore)
            }
        }
    }

    private func restoreEnabledRecipe(_ recipe: FlexRecipe, in store: FlexRecipeStore) async {
        do {
            guard recipeRuntime.accepted.count < FlexRecipeStore.maximumEnabled else {
                throw FlexRecipeStore.Failure("The enabled OmniFlex recipe limit is reached.")
            }
            let prepared = try await prepareInstalledRecipe(recipe, restoring: true)
            guard store.recipes.first(where: { $0.name == recipe.name }) == recipe else {
                return discardRecipe(prepared)
            }
            _ = try commitRecipe(prepared, replacingVersion: false, requirePreviewMask: false)
        } catch is CancellationError {
            return
        } catch {
            guard store.recipes.first(where: { $0.name == recipe.name }) == recipe else { return }
            let diagnostic = error.localizedDescription
            do {
                try saveRecipeChange(in: store) {
                    try store.setEnabled(recipe.name, false)
                } publish: {
                    self.recipeDiagnostics[recipe.name] = diagnostic
                }
            } catch {
                recipeDiagnostics[recipe.name] = diagnostic + " Off could not be saved: " + error.localizedDescription
            }
        }
    }

    @discardableResult
    func retireRecipe(_ name: String) -> Bool {
        guard let old = recipeRuntime.accepted.removeValue(forKey: name) else { return false }
        let prefix = "recipe:\(name):"
        let ids = Set(effectiveBindings.lazy.filter { $0.id.hasPrefix(prefix) }.map(\.id))
        let modes = Set(old.prepared.evaluation.namedModes.map(\.id))
        wmController?.hotkeys.retireHeldBindings(bindingIDs: ids, namedModeIDs: modes)
        old.observer?.stop()
        old.timerWorker?.cancel()
        if let queue = old.queue {
            recipeRuntime.queues[queue.ruleApplyGeneration] = nil
            launchJobs.retire(generation: queue.ruleApplyGeneration)
            queue.retire()
        }
        return true
    }

    func recipeCallbackQueue(_ name: String) -> ConfigScriptCallbackQueue? {
        recipeRuntime.accepted[name]?.queue
    }

    func accepts(_ queue: ConfigScriptCallbackQueue) -> Bool {
        callbackQueue === queue || acceptsRecipeQueue(queue)
    }

    func acceptsRecipeQueue(_ queue: ConfigScriptCallbackQueue) -> Bool {
        recipeRuntime.queues[queue.ruleApplyGeneration] === queue
    }

    func acceptedQueue(generation: UInt64) -> ConfigScriptCallbackQueue? {
        if let callbackQueue, callbackQueue.ruleApplyGeneration == generation { return callbackQueue }
        return recipeRuntime.queues[generation]
    }

    private func activateRecipe(_ prepared: PreparedFlexRecipe, at order: Int) {
        let name = prepared.recipe.name
        retireRecipe(name)
        var accepted = ConfigRecipeRuntime.Accepted(prepared: prepared)
        let evaluation = prepared.evaluation
        if let generation = evaluation.generation {
            let queue = ConfigScriptCallbackQueue(
                generation: generation, bindings: evaluation.bindings, commands: evaluation.namedCommands,
                events: evaluation.events, fullQueueDiagnostic: { source, line in
                    prepared.failure("Callback queue is full. This press was dropped.", source: source, line: line)
                        .message
                }
            )
            if let controller = wmController {
                var kinds = Set(evaluation.events.map(\.kind))
                kinds.remove(.configReloaded)
                if !kinds.isEmpty {
                    accepted.observer = ConfigScriptEventObservers(
                        controller: controller, kinds: kinds, queue: queue, recipeOrder: order
                    )
                }
                if evaluation.readsMonitorFrames { queue.prepareMonitorFrames(for: controller) }
            }
            let timers = startRecipeTimers(evaluation.timers, for: queue)
            accepted.queue = queue
            accepted.timerWorker = timers.worker
            recipeRuntime.queues[queue.ruleApplyGeneration] = queue
            queue.activate(owner: self, controller: wmController, timerSetup: timers.setup)
        }
        recipeRuntime.accepted[name] = accepted
    }

    private func publishRecipeReloaded(_ prepared: PreparedFlexRecipe) {
        guard prepared.evaluation.events.contains(where: { $0.kind == .configReloaded }),
              let controller = wmController else { return }
        var queue = recipeCallbackQueue(prepared.recipe.name)
        ConfigScriptCallbackQueue.publish(.configReloaded, .init(), in: &queue, controller: controller)
    }

    func reportRecipeCallbackError(_ error: ConfigScriptError, from queue: ConfigScriptCallbackQueue) {
        guard let root = recipeRuntime.accepted.values.first(where: { $0.queue === queue }) else { return }
        recipeDiagnostics[root.prepared.recipe.name] = root.prepared
            .failure(error.message, source: error.source, line: error.line).message
    }

    func recipeName(for queue: ConfigScriptCallbackQueue) -> String? {
        recipeRuntime.accepted.values.first { $0.queue === queue }?.prepared.recipe.name
    }

    func enqueueJoined(
        _ function: Int, route: ConfigScriptPressRoutes.Route, controller: WMController
    ) -> ExternalCommandResult {
        ConfigScriptCallbackQueue.enqueueResolved(
            function, reads: route.reads, in: &joinedPressQueues[route.slot], controller: controller
        )
    }

    func recipeRoutes() -> ConfigScriptPressRoutes? {
        guard !recipeRuntime.accepted.isEmpty else { return nil }
        var routes = ConfigScriptPressRoutes()
        if let callbackQueue { routes.add(callbackQueue, at: 0) }
        var slot = 1
        for accepted in recipeRuntime.accepted.values {
            guard let queue = accepted.queue else { continue }
            routes.add(queue, at: slot)
            slot += 1
        }
        return routes
    }
}
