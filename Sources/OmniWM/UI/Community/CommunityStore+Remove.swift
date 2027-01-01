// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

extension CommunityStore {
    func remove(_ listing: CommunityListing) async {
        guard let thing = catalog.thing(listing) else { return }
        let partner = catalog.partner(of: listing)
        guard await remove(thing, isActive: catalog.isActive(listing), runs: listing.programs?.isEmpty == false)
        else { return }
        withAnimation(.snappy) {
            if opened == listing.id { opened = nil }
            done?.leftover = partner.flatMap { catalog.canRemove($0) ? $0.id : nil }
        }
    }

    func remove(_ entry: CommunityCatalog.RemovedEntry) async {
        let profile = catalog.configuration.config.profile
        let isActive = entry.kind == .style && profile == entry.name
            || entry.kind == .flex && catalog.flexRecipes?.recipes.first { $0.name == entry.name }?.enabled == true
        _ = await remove(catalog.thing(entry), isActive: isActive, runs: false)
    }

    private func remove(_ thing: CommunityCatalog.InstalledThing, isActive: Bool, runs: Bool) async -> Bool {
        guard !isWorking, !catalog.busy.contains(thing.id) else { return false }
        let catalog = catalog, text = farewell(to: thing, isActive: isActive, runs: runs)
        let isRemoved = await change(.init(name: "Remove \(thing.title)", takeOff: {
            if thing.kind == .widget { try await catalog.configuration.takeOff(thing.name) }
        }, take: {
            let removal = try await catalog.take(thing)
            return { try await catalog.putBack(removal) }
        }, isThere: { catalog.isThere(thing) }))
        guard isRemoved else {
            catalog.notice = "\(thing.title) wasn’t removed. \(desktop.problem ?? "Try again.")"
            return false
        }
        withAnimation(.snappy) { done = Done(text: text, recipes: []) }
        return true
    }

    func takeOff(_ listing: CommunityListing) async {
        guard !isWorking, catalog.isPlaced(listing) else { return }
        let catalog = catalog
        let isOff = await change(.init(name: "Take Off \(listing.title)", takeOff: {
            try await catalog.configuration.takeOff(listing.name)
        }, take: { {} }, isThere: { catalog.isPlaced(listing) }))
        guard isOff else {
            catalog.notice = "\(listing.title) stayed on your bar. \(desktop.problem ?? "Try again.")"
            return
        }
        withAnimation(.snappy) { done = Done(text: "\(listing.title) is off your bar.", recipes: []) }
    }

    private func change(_ removal: BarEditor.Removal) async -> Bool {
        isApplying = true
        defer { isApplying = false }
        let configuration = catalog.configuration, others = configuration.formulaConfirmation
        configuration.formulaConfirmation = editor.confirmation
        defer {
            if configuration.formulaConfirmation === editor.confirmation { configuration.formulaConfirmation = others }
        }
        return await editor.remove(removal)
    }

    func undo() async {
        guard !isWorking, let name = editor.undo.name else { return }
        isApplying = true
        defer { isApplying = false }
        desktop.problem = nil
        editor.undo.undo()
        await desktop.saves.flush()
        withAnimation(.snappy) {
            if desktop.problem == nil { done = Done(text: "\(name) was undone.", recipes: [], isUndo: true) }
        }
        if let problem = desktop.problem { catalog.notice = problem }
    }

    private func farewell(to thing: CommunityCatalog.InstalledThing, isActive: Bool, runs: Bool) -> String {
        let title = thing.title
        let text = switch thing.kind {
        case .widget: catalog.isPlaced(thing) ? "\(title) was removed, from your bar too." : "\(title) was removed."
        case .style: isActive ? "\(title) was removed. Your bar uses Default now." : "\(title) was removed."
        case .flex: isActive ? "\(title) was turned off and removed." : "\(title) was removed."
        case .palette,
             .app: "\(title) was removed."
        }
        return runs ? text + " Its program may still be running." : text
    }
}
