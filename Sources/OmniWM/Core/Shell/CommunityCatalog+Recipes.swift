// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct FlexRecipeRuntime {
    let prepare: @MainActor (FlexRecipe) async throws -> PreparedFlexRecipe
    let turnOn: @MainActor (PreparedFlexRecipe) throws -> Void
    let switchVersion: @MainActor (PreparedFlexRecipe) throws -> URL
    let turnOff: @MainActor (String) throws -> Void
    let discard: @MainActor (PreparedFlexRecipe) -> Void
    let diagnostic: @MainActor (String) -> String?

    @MainActor
    static func running(in controller: WMController) -> Self {
        let script: @MainActor () throws -> ConfigScriptController = { [weak controller] in
            guard let script = controller?.configScript
            else { throw FlexRecipeStore.Failure("OmniFlex isn't running.") }
            return script
        }
        return Self(
            prepare: { try await script().prepareRecipe($0) },
            turnOn: { try script().turnOnRecipe($0) },
            switchVersion: { try script().switchRecipe($0) },
            turnOff: { try script().turnOffRecipe($0) },
            discard: { try? script().discardRecipe($0) },
            diagnostic: { name in (try? script())?.recipeDiagnostics[name] }
        )
    }
}

extension CommunityCatalog {
    enum RecipeAction {
        case turnOn
        case update(from: FlexRecipe)
    }

    struct RecipeConfirmation: Identifiable {
        let listing: CommunityListing
        let prepared: PreparedFlexRecipe
        let action: RecipeAction

        var id: String {
            listing.id
        }
    }

    func recipe(for listing: CommunityListing) -> FlexRecipe? {
        guard listing.kind == .flex else { return nil }
        return flexRecipes?.recipes.first { $0.name == listing.name }
    }

    func recipeProblem(_ listing: CommunityListing) -> String? {
        guard listing.kind == .flex else { return nil }
        return flexRuntime?.diagnostic(listing.name)
    }

    func requestTurnOn(_ listing: CommunityListing) async {
        guard let flexRuntime, let recipe = recipe(for: listing), !recipe.enabled,
              confirmationSlotIsFree else { return }
        await whileBusy(listing.id) {
            do {
                let prepared = try await flexRuntime.prepare(recipe)
                guard confirmationSlotIsFree else { return flexRuntime.discard(prepared) }
                confirmingRecipe = RecipeConfirmation(listing: listing, prepared: prepared, action: .turnOn)
            } catch is CancellationError {
                return
            } catch {
                notice = Self.message(for: error)
            }
        }
    }

    func requestRecipeUpdate(_ listing: CommunityListing, receipt: ShellStyleInstaller.Receipt) async {
        guard case let .catalog(package) = listing, let source, let flexRecipes, let flexRuntime,
              confirmationSlotIsFree else { return }
        await whileBusy(listing.id) {
            var staged: FlexRecipe?
            do {
                let payload = try await source.payload(for: package)
                let pair = try await flexRecipes.stageUpdate(
                    payload, version: package.version, catalog: .init(package), expected: receipt
                )
                staged = pair.staged
                let prepared = try await flexRuntime.prepare(pair.staged)
                guard confirmationSlotIsFree else {
                    flexRuntime.discard(prepared)
                    return flexRecipes.discardStaged(pair.staged)
                }
                confirmingRecipe = RecipeConfirmation(
                    listing: listing, prepared: prepared, action: .update(from: pair.current)
                )
            } catch {
                if let staged { flexRecipes.discardStaged(staged) }
                if !(error is CancellationError) { notice = Self.message(for: error) }
            }
        }
    }

    func confirmRecipe(_ confirmation: RecipeConfirmation) async {
        guard confirmingRecipe?.prepared === confirmation.prepared, let flexRuntime else { return }
        if case .update = confirmation.action, !isCurrent(confirmation.listing) { return cancelRecipe() }
        confirmingRecipe = nil
        await perform(confirmation.listing.id) { [self] in
            switch confirmation.action {
            case .turnOn:
                try flexRuntime.turnOn(confirmation.prepared)
                return nil
            case let .update(previous):
                do {
                    _ = try flexRuntime.switchVersion(confirmation.prepared)
                } catch {
                    flexRecipes?.discardStaged(confirmation.prepared.recipe)
                    throw error
                }
                return flexRecipes?.backUpReplaced(previous)
            }
        }
    }

    func cancelRecipe() {
        guard let confirmation = confirmingRecipe else { return }
        confirmingRecipe = nil
        flexRuntime?.discard(confirmation.prepared)
        if case .update = confirmation.action { flexRecipes?.discardStaged(confirmation.prepared.recipe) }
    }

    func turnOff(_ listing: CommunityListing) async {
        guard let flexRuntime, recipe(for: listing)?.enabled == true else { return }
        await perform(listing.id) {
            try flexRuntime.turnOff(listing.name)
            return nil
        }
    }
}
