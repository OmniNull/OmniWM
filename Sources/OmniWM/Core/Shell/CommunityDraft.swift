// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog

struct CommunityDraft: Equatable {
    private(set) var style: CommunityListing.ID?
    private(set) var widgets: [CommunityListing.ID] = []

    var isEmpty: Bool {
        style == nil && widgets.isEmpty
    }

    var picks: [CommunityListing.ID] {
        [style].compactMap(\.self) + widgets
    }

    func contains(_ id: CommunityListing.ID) -> Bool {
        style == id || widgets.contains(id)
    }

    mutating func toggle(_ listing: CommunityListing) {
        guard !contains(listing.id) else { return keep { $0 != listing.id } }
        switch listing.kind {
        case .style: style = listing.id
        case .widget: widgets.append(listing.id)
        case .palette,
             .app,
             .flex: return
        }
    }

    mutating func keep(_ isKept: (CommunityListing.ID) -> Bool) {
        if let style, !isKept(style) { self.style = nil }
        widgets.removeAll { !isKept($0) }
    }
}

extension CommunityCatalog {
    func isOnBar(_ listing: CommunityListing) -> Bool {
        guard listing.kind == .widget, hasCopy(of: listing) else { return false }
        let config = configuration.config
        return (config.leading + config.center + config.trailing).contains { ShellSlotID.base($0) == listing.name }
    }

    func canTry(_ listing: CommunityListing) -> Bool {
        guard !isRemoved(listing) else { return false }
        switch (listing.kind, status(of: listing)) {
        case (.style, .installed),
             (.style, .update): return !isActive(listing)
        case (.style, .available): return listing.isOfficial
        case (.widget, .available),
             (.widget, .installed),
             (.widget, .update): return !isOnBar(listing)
        default: return false
        }
    }

    func listing(_ id: CommunityListing.ID) -> CommunityListing? {
        sorted.first { $0.id == id }
    }

    func partner(of listing: CommunityListing) -> CommunityListing? {
        guard let package = listing.package, package.repository.id != 0 else { return nil }
        let kind: CatalogKind
        switch package.kind {
        case .widget: kind = .flex
        case .flex: kind = .widget
        case .style,
             .palette,
             .app: return nil
        }
        return sorted.first {
            $0.package?.repository.id == package.repository.id && $0.kind == kind && $0.name == package.name
        }
    }

    func siblings(of listing: CommunityListing) -> [CommunityListing] {
        guard let maker = listing.owner?.lowercased(), !listing.isOfficial else { return [] }
        let partner = partner(of: listing)?.id
        return sorted.filter { other in
            guard !other.isOfficial, other.owner?.lowercased() == maker else { return false }
            guard other.id != listing.id, other.id != partner else { return false }
            return other.kind != .flex || self.partner(of: other) == nil
        }
    }
}
