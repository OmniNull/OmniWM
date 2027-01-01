// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension CommunityCatalog {
    struct Review: Identifiable, Sendable {
        let id = UUID()
        let items: [PreparedPackage]
        let failures: [Failure]
    }

    struct Failure: Identifiable, Error {
        let listing: CommunityListing
        let message: String

        var id: CommunityListing.ID {
            listing.id
        }
    }

    enum Outcome: Equatable {
        case installed
        case failed(String)
    }

    func install(
        _ review: Review, approved: Set<CommunityListing.ID>
    ) async -> [CommunityListing.ID: Outcome] {
        guard let current = takeReview(review.id) else { return [:] }
        var results: [CommunityListing.ID: Outcome] = [:]
        for item in current.items where !item.needsApproval || approved.contains(item.id) {
            guard !Task.isCancelled else {
                results[item.id] = .failed("Cancelled.")
                continue
            }
            guard isCurrent(item.listing), canInstall(item.listing) else {
                let message = Self.changed(item.listing)
                notice = message
                results[item.id] = .failed(message)
                continue
            }
            do {
                try await place(item)
                results[item.id] = .installed
            } catch {
                results[item.id] = .failed(Self.message(for: error))
            }
        }
        return results
    }

    func prepareReview(_ listings: [CommunityListing]) async -> Review {
        typealias Download = Result<PreparedPackage, Failure>
        let limit = 3
        return await withTaskGroup(of: (Int, Download).self) { group in
            var results = [Download?](repeating: nil, count: listings.count)
            for index in listings.indices {
                if index >= limit, let (finished, result) = await group.next() {
                    results[finished] = result
                }
                guard !Task.isCancelled else { break }
                group.addTask { (index, await self.reviewItem(listings[index])) }
            }
            for await (index, result) in group { results[index] = result }
            var items: [PreparedPackage] = []
            var failures: [Failure] = []
            for case let result? in results {
                switch result {
                case let .success(item): items.append(item)
                case let .failure(error): failures.append(error)
                }
            }
            return Review(items: items, failures: failures)
        }
    }

    private func reviewItem(_ listing: CommunityListing) async -> Result<PreparedPackage, Failure> {
        guard let current = sorted.first(where: { $0 == listing }), canInstall(current) else {
            return .failure(Failure(listing: listing, message: Self.changed(listing)))
        }
        do {
            return try await .success(download(current))
        } catch {
            return .failure(Failure(listing: listing, message: Self.message(for: error)))
        }
    }

    private static func changed(_ listing: CommunityListing) -> String {
        "\(listing.title) changed or is no longer available. Review it again."
    }

    private func place(_ prepared: PreparedPackage) async throws {
        try await apply(prepared.listing.id) { [self] in
            switch prepared.listing {
            case .style:
                return try await configuration.installStyle(prepared.payload, replacing: false, expected: nil)
            case let .catalog(package):
                return try await placeCatalogPackage(package, payload: prepared.payload, expected: nil)
            case .installed,
                 .recipe:
                throw ShellStyleInstaller.Failure("This item has no download.")
            }
        }
    }
}
