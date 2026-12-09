// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension CommunityCatalog {
    struct PreparedPackage: Sendable {
        let listing: CommunityListing
        let payload: ShellStylePayload
        let programs: [String]
    }

    var confirmationSlotIsFree: Bool {
        confirmingInstall == nil && confirmingReplace == nil && pendingUpdate == nil && prepared == nil
            && confirmingRecipe == nil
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

    nonisolated static func fetchStyle(
        _ offer: CommunityStyleOffer
    ) async throws -> (payload: ShellStylePayload, programs: [String]) {
        try await Task.detached {
            let payload = try await offer.provider.payload(for: offer.listing)
            let programs = try ShellPackagePrograms.validate(payload, kind: .style).map(\.path)
            guard !offer.isReleaseTag || programs.isEmpty else {
                throw ShellStyleInstaller.Failure(
                    "\(payload.name) can't be installed: official styles never include programs"
                )
            }
            return (payload, programs)
        }.value
    }
}
