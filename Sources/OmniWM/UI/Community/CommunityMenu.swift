// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityMenu: View {
    let store: CommunityStore
    let listing: CommunityListing

    private var catalog: CommunityCatalog {
        store.catalog
    }

    var body: some View {
        Section {
            Button("More Info", systemImage: "info.circle") {
                store.open(listing, from: CommunityBlock.pointer)
                store.isInside = true
            }
            if case .update = catalog.status(of: listing) {
                button(listing.updateTitle, "arrow.down.circle") { await catalog.requestUpdate(listing) }
            }
            if store.draft.contains(listing.id) {
                Button("Take Out of the Draft", systemImage: "minus.circle") { store.toggle(listing) }
            } else if catalog.canTry(listing) {
                Button("See It in Your Bar", systemImage: "plus.circle") { store.toggle(listing) }
            }
            use
        }
        Section {
            if let sponsor = catalog.sponsor(of: listing) {
                button("Sponsor \(sponsor.name) on GitHub", "heart") { await store.sponsor(sponsor) }
            }
            if let url = listing.repositoryURL {
                Button("View on GitHub", systemImage: "arrow.up.right.square") { store.openPage(url) }
            }
        }
        if catalog.canRemove(listing) {
            Section { button("Remove", "trash", role: .destructive) { await store.remove(listing) } }
        }
    }

    @ViewBuilder
    private var use: some View {
        let isHere = catalog.hasCopy(of: listing)
        switch listing.kind {
        case .widget where catalog.isPlaced(listing):
            button("Take Off the Bar", "menubar.arrow.up.rectangle") { await store.takeOff(listing) }
        case .widget: button(isHere ? "Add to My Bar" : "Add to My Bar…", "menubar.rectangle") {
                await store.use(listing)
            }
        case .style where isHere && !catalog.isActive(listing):
            button("Use \(listing.title)", "checkmark.circle") { await store.use(listing) }
        case .palette where isHere && !catalog.isActive(listing):
            button("Use \(listing.title)", "checkmark.circle") { await catalog.use(listing) }
        case .app where isHere: button("Open", "macwindow") { await store.open(app: listing) }
        case .flex where isHere && catalog.isActive(listing):
            button("Turn Off", "bolt.slash") { await catalog.turnOff(listing) }
        case .flex where isHere: button("Turn On…", "bolt") { await catalog.requestTurnOn(listing) }
        default: EmptyView()
        }
    }

    private func button(
        _ title: String, _ symbol: String, role: ButtonRole? = nil, _ action: @escaping () async -> Void
    ) -> some View {
        Button(title, systemImage: symbol, role: role) { Task { await action() } }.disabled(store.isWorking)
    }
}
