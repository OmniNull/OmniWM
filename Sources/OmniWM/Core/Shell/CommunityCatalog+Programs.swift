// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension CommunityCatalog {
    struct PreparedPackage: Identifiable, Sendable {
        let listing: CommunityListing
        let payload: ShellStylePayload
        let programs: [String]

        var id: CommunityListing.ID {
            listing.id
        }

        var needsApproval: Bool {
            !listing.isOfficial || !programs.isEmpty
        }
    }

    var confirmationSlotIsFree: Bool {
        confirmingReplace == nil && pendingUpdate == nil && prepared == nil
            && confirmingRecipe == nil && reviewTask == nil && review == nil
    }

    func programs(confirming listing: CommunityListing) -> [String] {
        if let prepared, prepared.listing == listing { return prepared.programs }
        return listing.programs ?? []
    }

    func takePrepared(_ listing: CommunityListing) -> PreparedPackage? {
        guard let prepared, prepared.listing == listing else { return nil }
        self.prepared = nil
        return prepared
    }

    func prepare(_ listing: CommunityListing) async -> PreparedPackage? {
        guard !busy.contains(listing.id) else { return nil }
        do { return try await download(listing) }
        catch is CancellationError { return nil }
        catch {
            notice = Self.message(for: error)
            return nil
        }
    }

    @concurrent
    static func fetch(_ listing: CommunityListing, source: CommunityCatalogSource?) async throws -> PreparedPackage {
        try Task.checkCancellation()
        switch listing {
        case let .style(offer):
            let fetched = try await fetchStyle(offer)
            return PreparedPackage(listing: listing, payload: fetched.payload, programs: fetched.programs)
        case let .catalog(package):
            if let source {
                return try await PreparedPackage(
                    listing: listing, payload: source.payload(for: package),
                    programs: package.capabilities.programs.map(\.path)
                )
            }
        case .installed,
             .recipe: break
        }
        throw ShellStyleInstaller.Failure("\(listing.title) has no download.")
    }

    @concurrent
    static func fetchStyle(
        _ offer: CommunityStyleOffer
    ) async throws -> (payload: ShellStylePayload, programs: [String]) {
        let payload = try await offer.provider.payload(for: offer.listing)
        try Task.checkCancellation()
        let programs = try ShellPackagePrograms.validate(payload, kind: .style).map(\.path)
        guard !offer.isReleaseTag || programs.isEmpty else {
            throw ShellStyleInstaller.Failure(
                "\(payload.name) can't be installed: official styles never include programs"
            )
        }
        return (payload, programs)
    }
}
