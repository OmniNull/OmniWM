// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ConfigScriptController {
    func startRecipesAfterUserLoad() {
        guard let recipeStore, !recipeRuntime.didStart else { return }
        recipeRuntime.didStart = true
        let observation = SettingsFileObservation(
            directoryURL: recipeStore.configDirectory, fileURL: recipeStore.registryURL
        )
        observation.onPossibleChange = { [weak self] _ in self?.recipeRegistryMayHaveChanged() }
        recipeStore.onPlacementCommitted = { [weak self] in self?.applyRegistry() }
        recipeRuntime.observation = observation
        observation.start()
        do {
            try recipeStore.load()
            refreshRecipeObservation()
            try recipeStore.reload()
            recipeRuntime.registryError = nil
        } catch {
            recipeRuntime.registryError = error.localizedDescription
            Log.config.error("OmniFlex recipes: \(error.localizedDescription)")
        }
        refreshRecipeObservation()
        applyRegistry()
    }

    func stopRecipeRuntime() {
        recipeRuntime.stopped = true
        recipeRuntime.preparationRevision &+= 1
        recipeRuntime.registryRevision &+= 1
        recipeRuntime.didStart = false
        recipeRuntime.startup?.cancel()
        recipeRuntime.startup = nil
        recipeRuntime.prepared = nil
        recipeRuntime.observation?.stop()
        recipeRuntime.observation = nil
        recipeStore?.onPlacementCommitted = nil
        recipeRuntime.awaitingReview = []
        recipeRuntime.resumesAfterPreparation = false
        for name in Array(recipeRuntime.accepted.keys) { retireRecipe(name) }
    }

    func recipeRegistryMayHaveChanged() {
        guard let recipeStore, recipeRuntime.didStart, !recipeRuntime.stopped else { return }
        defer { onRecipeRegistryProcessed?() }
        do {
            let changed = try recipeStore.reload()
            refreshRecipeObservation()
            guard changed || recipeRuntime.registryError != nil else { return }
            recipeRuntime.registryError = nil
            applyRegistry()
        } catch {
            refreshRecipeObservation()
            guard recipeRuntime.registryError != error.localizedDescription else { return }
            recipeRuntime.registryError = error.localizedDescription
            recipeStatesChanged()
        }
    }

    func applyRegistry() {
        guard let recipeStore, recipeRuntime.didStart, !recipeRuntime.stopped else { return }
        recipeRuntime.registryRevision &+= 1
        let revision = recipeRuntime.registryRevision
        recipeRuntime.startup?.cancel()
        recipeRuntime.startup = nil
        recipeRuntime.resumesAfterPreparation = false
        let wanted = Dictionary(uniqueKeysWithValues: recipeStore.enabled.map { ($0.name, $0) })
        let stale = recipeRuntime.accepted.compactMap { name, accepted in
            wanted[name].map { Self.sameInstall($0, accepted.prepared.recipe) } == true ? nil : name
        }
        for name in stale { retireRecipe(name) }
        reconcileRecipes()
        let enabledRows = Set(recipeStore.rows.lazy.filter(\.enabled).map(\.name))
        for name in Array(recipeDiagnostics.keys) where !enabledRows.contains(name) { recipeDiagnostics[name] = nil }
        recipeRuntime.awaitingReview = []
        var approved: [FlexRecipe] = []
        for recipe in recipeStore.enabled where recipeRuntime.accepted[recipe.name] == nil {
            if recipeStore.isApproved(recipe) {
                approved.append(recipe)
            } else {
                recipeRuntime.awaitingReview.insert(recipe.name)
                recipeDiagnostics[recipe.name] = nil
            }
        }
        for (name, problem) in recipeStore.problems where enabledRows.contains(name) {
            recipeDiagnostics[name] = problem
        }
        recipeStatesChanged()
        startApprovedRecipes(approved, revision: revision)
    }

    private static func sameInstall(_ lhs: FlexRecipe, _ rhs: FlexRecipe) -> Bool {
        lhs.name == rhs.name && lhs.version == rhs.version && lhs.folder == rhs.folder && lhs.receipt == rhs.receipt
    }

    private func refreshRecipeObservation() {
        guard let recipeStore, let observation = recipeRuntime.observation else { return }
        var files = [recipeStore.registryURL: SettingsFileAccess.currentFingerprint(at: recipeStore.registryURL)]
        for url in recipeStore.unresolvedReceiptURLs {
            files[url] = SettingsFileAccess.currentFingerprint(at: url)
        }
        observation.refresh(files: files)
    }

    private func startApprovedRecipes(_ recipes: [FlexRecipe], revision: UInt64) {
        guard !recipes.isEmpty else { return }
        recipeRuntime.startup = Task { [weak self] in
            for recipe in recipes {
                guard let self, !Task.isCancelled, revision == recipeRuntime.registryRevision else { return }
                guard recipeRuntime.preparing == nil, recipeRuntime.prepared == nil else {
                    recipeRuntime.resumesAfterPreparation = true
                    recipeRuntime.startup = nil
                    return
                }
                await startApprovedRecipe(recipe, revision: revision)
            }
            guard let self, revision == recipeRuntime.registryRevision else { return }
            recipeRuntime.startup = nil
            recipeStatesChanged()
        }
    }

    private func startApprovedRecipe(_ recipe: FlexRecipe, revision: UInt64) async {
        guard let recipeStore else { return }
        do {
            guard recipeRuntime.accepted.count < FlexRecipeStore.maximumEnabled else {
                throw FlexRecipeStore
                    .Failure("The limit of \(FlexRecipeStore.maximumEnabled) OmniFlex recipes is reached.")
            }
            let prepared = try await prepareInstalledRecipe(recipe, restoring: true)
            guard revision == recipeRuntime.registryRevision,
                  recipeStore.recipes.first(where: { $0.name == recipe.name }) == recipe
            else { return discardRecipe(prepared) }
            _ = try commitRecipe(prepared, replacingVersion: false, approving: false, requirePreviewMask: false)
        } catch is CancellationError {
            return
        } catch {
            guard revision == recipeRuntime.registryRevision else { return }
            recipeDiagnostics[recipe.name] = error.localizedDescription
        }
    }

    func resumeRegistryPassIfNeeded() {
        guard recipeRuntime.resumesAfterPreparation, recipeRuntime.preparing == nil,
              recipeRuntime.prepared == nil else { return }
        recipeRuntime.resumesAfterPreparation = false
        applyRegistry()
    }

    func recipeStatesChanged() {
        recipeStateRevision &+= 1
        wmController?.refreshDiagnosticsIssues()
    }
}
