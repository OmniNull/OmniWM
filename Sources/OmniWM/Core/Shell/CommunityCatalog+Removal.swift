// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension CommunityCatalog {
    struct InstalledThing {
        let id: String
        let kind: CatalogKind
        let name: String
        let title: String
        let receipt: ShellStyleInstaller.Receipt?
    }

    struct Removal {
        let thing: InstalledThing
        let backup: URL
        let recipe: FlexRecipe?
        let isApproved: Bool
    }

    var backups: [URL] {
        [configuration.shellDirectory, flexRecipes?.root].compactMap {
            $0?.appendingPathComponent(ShellStyleInstaller.backupsFolder, isDirectory: true)
        }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func canRemove(_ listing: CommunityListing) -> Bool {
        thing(listing) != nil
    }

    func thing(_ listing: CommunityListing) -> InstalledThing? {
        let receipt = receipt(for: listing)
        guard receipt.map(listing.owns) ?? (listing.kind == .style && exists(listing)) else { return nil }
        return InstalledThing(
            id: listing.id, kind: listing.kind, name: listing.name, title: listing.title, receipt: receipt
        )
    }

    func thing(_ entry: RemovedEntry) -> InstalledThing {
        InstalledThing(id: entry.id, kind: entry.kind, name: entry.name, title: entry.name, receipt: entry.receipt)
    }

    func isThere(_ thing: InstalledThing) -> Bool {
        exists(thing.kind, thing.name) && receipt(thing.kind, thing.name) == thing.receipt
    }

    func isPlaced(_ listing: CommunityListing) -> Bool {
        thing(listing).map(isPlaced) ?? false
    }

    func isPlaced(_ thing: InstalledThing) -> Bool {
        guard thing.kind == .widget, isThere(thing) else { return false }
        let config = configuration.config
        let names = config.widgetReferences + (config.island?.components.map(\.widget) ?? [])
        return names.contains { ShellSlotID.base($0) == thing.name }
    }

    func isInUse(_ listing: CommunityListing) -> Bool {
        isActive(listing) || isPlaced(listing)
    }

    func take(_ thing: InstalledThing) async throws -> Removal {
        guard isThere(thing) else { throw ShellStyleInstaller.Failure("\(thing.title) isn’t installed any more") }
        let recipe = thing.kind == .flex ? flexRecipes?.recipes.first { $0.name == thing.name } : nil
        let isApproved = recipe.map { flexRecipes?.isApproved($0) == true } ?? false
        var backup: URL?
        try await apply(thing.id) { [self] in
            do { backup = try await removeInstalled(thing.kind, thing.name, thing.receipt) } catch {
                if let recipe { try? await resume(recipe, isApproved: isApproved) }
                throw error
            }
            return nil
        }
        guard let backup else { throw CancellationError() }
        return Removal(thing: thing, backup: backup, recipe: recipe, isApproved: isApproved)
    }

    func putBack(_ removal: Removal) async throws {
        let thing = removal.thing
        try await apply(thing.id) { [self] in
            guard let recipe = removal.recipe else {
                try await configuration.putBack(
                    removal.backup, as: thing.kind, named: thing.name, receipt: thing.receipt
                )
                return nil
            }
            guard let flexRecipes else { throw ShellStyleInstaller.Failure("OmniFlex recipes aren't available here") }
            try flexRecipes.putBack(recipe, from: removal.backup, approved: removal.isApproved)
            try await resume(recipe, isApproved: removal.isApproved)
            return nil
        }
    }

    private func resume(_ recipe: FlexRecipe, isApproved: Bool) async throws {
        guard recipe.enabled, let flexRecipes, let flexRuntime,
              let current = flexRecipes.recipes.first(where: {
                  $0.name == recipe.name && $0.receipt == recipe.receipt
              }), !current.enabled
        else { return }
        guard isApproved else { return try flexRecipes.setEnabled(recipe.name, true) }
        let prepared = try await flexRuntime.prepare(current)
        defer { flexRuntime.discard(prepared) }
        try flexRuntime.turnOn(prepared)
    }
}
