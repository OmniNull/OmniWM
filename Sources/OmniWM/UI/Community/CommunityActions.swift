// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityState: View {
    let store: CommunityStore
    let listing: CommunityListing

    var body: some View {
        let catalog = store.catalog
        VStack(alignment: .leading, spacing: 8) {
            switch catalog.status(of: listing) {
            case let .otherCopy(from):
                Text(from.map { "A copy from \($0) is on your Mac." } ?? "Your own copy with this name is on your Mac.")
            case let .incompatible(reason): Text("\(reason).")
            case .available,
                 .installed,
                 .update: EmptyView()
            }
            if let problem = catalog.recipeProblem(listing) { Text(problem).foregroundStyle(.red) }
            if let reason = catalog.blockedUpdate(of: listing) { Text("It can’t be updated: \(reason).") }
        }
        .font(.system(size: 13.5, weight: .medium))
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CommunityActions: View {
    let store: CommunityStore
    let listing: CommunityListing

    private var catalog: CommunityCatalog {
        store.catalog
    }

    var body: some View {
        HStack(spacing: 8) {
            if catalog.busy.contains(listing.id) { ProgressView().controlSize(.small) }
            if catalog.awaitsRecipeReview(listing) {
                quiet("Keep Off") { await catalog.turnOff(listing) }
                main("Review…") { await catalog.requestTurnOn(listing) }
            } else {
                switch catalog.status(of: listing) {
                case .available: available
                case .update:
                    main(listing.updateTitle) { await catalog.requestUpdate(listing) }
                case .installed: installed
                case .otherCopy:
                    if catalog.canReplace(listing) { main("Replace…") { await catalog.requestReplace(listing) } }
                case .incompatible: EmptyView()
                }
            }
        }
        .disabled(catalog.busy.contains(listing.id) || store.isWorking)
    }

    @ViewBuilder
    private var available: some View {
        if catalog.recipeRow(for: listing) != nil {
            quiet("Remove from Config") { await catalog.removeMissingRecipe(listing) }
        }
        switch listing.kind {
        case .widget: main("Add to My Bar") { await store.use(listing) }
        case .style where listing.isOfficial: main("Use \(listing.title)") { await store.use(listing) }
        case .flex where listing.package == nil: EmptyView()
        case .style,
             .palette,
             .app,
             .flex: main("Add \(listing.title)…") { await store.add(listing) }
        }
    }

    @ViewBuilder
    private var installed: some View {
        switch listing.kind {
        case .widget:
            if catalog.isPlaced(listing) { state("On your bar") }
            else { main("Add to My Bar") { await store.use(listing) } }
        case .style:
            if catalog.isActive(listing) { state("In use") }
            else { main("Use \(listing.title)") { await store.use(listing) } }
        case .palette:
            if catalog.isActive(listing) { state("In use") }
            else { main("Use \(listing.title)") { await catalog.use(listing) } }
        case .app: main("Open") { await store.open(app: listing) }
        case .flex:
            if catalog.isActive(listing) { quiet("Turn Off") { await catalog.turnOff(listing) } }
            else { main("Turn On…") { await catalog.requestTurnOn(listing) } }
        }
    }

    private func state(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold))
            .foregroundStyle(SettingsTint.mint.color).frame(height: 38)
    }

    private func main(_ title: String, _ action: @escaping () async -> Void) -> some View {
        Button(title) { Task { await action() } }.buttonStyle(CommunityButtonStyle(isProminent: true, height: 38))
            .fixedSize()
    }

    private func quiet(_ title: String, _ action: @escaping () async -> Void) -> some View {
        Button(title) { Task { await action() } }.buttonStyle(CommunityButtonStyle(height: 38)).fixedSize()
    }
}

extension CommunityListing {
    var updateTitle: String {
        version.map { "Update to \($0)" } ?? "Update"
    }
}
