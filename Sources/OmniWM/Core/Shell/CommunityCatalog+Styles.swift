// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension CommunityCatalog {
    var addedRepositories: [ShellGitHubStyleSource.Repository] {
        let officialName = ShellGitHubStyleSource.officialRepositoryName
        let repositories = Set(configuration.styles.compactMap { style in
            style.receipt.flatMap { ShellGitHubStyleSource.Repository(source: $0.source) }
        }).filter { $0.id.caseInsensitiveCompare(officialName) != .orderedSame }
        return repositories.sorted { $0.id < $1.id }
    }

    static func sourceID(catalog: CommunityCatalogSource?, official: (any ShellStyleSource)?) -> String? {
        guard let official else { return catalog?.id }
        guard let catalog else { return official.source }
        return "\(official.source)\n\(catalog.id)"
    }

    @discardableResult
    func addRepository(_ address: String, session: URLSession = .shared) async -> Bool {
        cancelBrowse()
        let repository: ShellGitHubStyleSource.Repository
        do {
            repository = try ShellGitHubStyleSource.Repository(address)
        } catch {
            browseProblem = Self.message(for: error)
            return false
        }

        let request = CommunityStyleRequest.repository(repository, session)
        let id = UUID()
        let cache = service.styles
        let task = Task { try await cache.load(request, refreshing: true) }
        browseID = id
        browseTask = task
        browsing = true
        defer {
            if browseID == id {
                browsing = false
                browseTask = nil
                browseID = nil
            }
        }
        do {
            let snapshot = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard browseID == id, !Task.isCancelled else { return false }
            return accept(snapshot, from: repository, session: session)
        } catch is CancellationError {
            return false
        } catch {
            if browseID == id { browseProblem = Self.message(for: error) }
            return false
        }
    }

    private func accept(
        _ snapshot: CommunityStyleSession.Snapshot, from repository: ShellGitHubStyleSource.Repository,
        session: URLSession
    ) -> Bool {
        guard let batch = snapshot.batch, !batch.offers.isEmpty, snapshot.problem == nil else {
            browseProblem = snapshot.problem ?? snapshot.batch?.warnings.joined(separator: "\n")
            return false
        }
        var fetched: Set<String> = []
        for offer in batch.offers where !isRemoved(.style(offer)) {
            fetched.insert(CommunityListing.comparisonID(offer.id))
        }
        guard !fetched.isEmpty else {
            browseProblem = "Every style in \(repository.id) was removed from the community catalog."
            return false
        }
        service.styles.remember(repository, session: session)
        updateStyleOffers()
        service.publish(updates: updateCount, sourceID: updateSourceID)
        show(repository, selectingFrom: fetched)
        return true
    }

    private func show(_ repository: ShellGitHubStyleSource.Repository, selectingFrom fetched: Set<String>) {
        query = repository.id
        kind = nil
        category = nil
        onlyInstalled = false
        onlyUpdates = false
        selection = sorted.first { fetched.contains(CommunityListing.comparisonID($0.id)) }?.id
    }

    func cancelBrowse() {
        browseID = nil
        browseTask?.cancel()
        browseTask = nil
        browsing = false
        browseProblem = nil
    }

    func styleRequests(includingBrowsed: Bool) -> [CommunityStyleRequest] {
        var repositories = Set(addedRepositories)
        if includingBrowsed { repositories.formUnion(service.styles.browsedRepositories) }
        var requests = officialSource.map { [CommunityStyleRequest.official($0)] } ?? []
        for repository in repositories.sorted(by: { $0.id < $1.id }) {
            requests.append(service.styles.request(for: repository))
        }
        return requests
    }

    func fetchIndex() async -> Result<CommunityCatalogSource.Fetch, any Error>? {
        guard let source else { return nil }
        do {
            return try await .success(service.refresh { try await source.catalog() }.value)
        } catch {
            return .failure(error)
        }
    }

    func fetchStyles(
        _ requests: [CommunityStyleRequest], refreshing: Bool
    ) async throws -> [CommunityStyleRequest.Key: CommunityStyleSession.Snapshot] {
        let cache = service.styles
        return try await withThrowingTaskGroup(
            of: (CommunityStyleRequest.Key, CommunityStyleSession.Snapshot).self
        ) { group in
            for request in requests {
                group.addTask {
                    (request.key, try await cache.load(request, refreshing: refreshing))
                }
            }
            var result: [CommunityStyleRequest.Key: CommunityStyleSession.Snapshot] = [:]
            for try await (key, snapshot) in group { result[key] = snapshot }
            return result
        }
    }

    func updateStyleOffers(includingBrowsed: Bool = true) {
        var offers: [CommunityStyleOffer] = []
        var warnings: [String] = []
        var deferred: [CommunityDeferredSource] = []
        for request in styleRequests(includingBrowsed: includingBrowsed) {
            guard let snapshot = service.styles.snapshot(for: request.key) else { continue }
            if let batch = snapshot.batch {
                offers.append(contentsOf: batch.offers)
                warnings.append(contentsOf: batch.warnings)
            }
            if let source = snapshot.deferred {
                deferred.append(source)
            } else if let problem = snapshot.problem {
                let source = request.key.deferredName?.repository ?? ShellGitHubStyleSource.officialRepositoryName
                warnings.append("\(source): \(problem)")
            }
        }
        styleOffers = offers
        styleWarnings = warnings
        deferredSources = deferred
        resort()
    }

    var removalsByID: [String: CatalogRemoval] {
        var result: [String: CatalogRemoval] = [:]
        for removal in index?.removed ?? [] { result[CommunityListing.comparisonID(removal.id)] = removal }
        return result
    }

    func removal(
        for name: String, kind: CatalogKind, receipt: ShellStyleInstaller.Receipt, in removals: [String: CatalogRemoval]
    ) -> CatalogRemoval? {
        if let id = receipt.catalog { return removals[CommunityListing.comparisonID(id)] }
        guard kind == .style, !removals.isEmpty else { return nil }
        if let offer = styleOffers.first(where: {
            $0.listing.name == name && CommunityListing.sameStyleSource($0.source, receipt.source)
        }) {
            return removals[CommunityListing.comparisonID(offer.id)]
        }
        let repository = ShellGitHubStyleSource.officialRepositoryName
        let tracked = ShellGitHubStyleSource.Repository(source: receipt.source)
        let isOfficialRepository = tracked?.id.caseInsensitiveCompare(repository) == .orderedSame
        guard isOfficialRepository || receipt.source == officialSource?.source else { return nil }
        return removals[CommunityListing.comparisonID("\(repository)/styles/\(name)")]
    }

    func isRemoved(_ listing: CommunityListing) -> Bool {
        removalsByID[CommunityListing.comparisonID(listing.id)] != nil
    }

    func mergedListings() -> [CommunityListing] {
        let removals = removalsByID
        var byID: [String: CommunityListing] = [:]
        for package in packages { merge(.catalog(package), into: &byID, removals: removals) }
        for offer in styleOffers { merge(.style(offer), into: &byID, removals: removals) }
        var listings = Array(byID.values)
        var matched: Set<String> = []
        for listing in listings where listing.kind == .style {
            if let receipt = receipt(for: listing), listing.owns(receipt) { matched.insert(listing.name) }
        }
        for style in configuration.styles where !matched.contains(style.name) {
            guard let receipt = style.receipt,
                  removal(for: style.name, kind: .style, receipt: receipt, in: removals) == nil
            else { continue }
            listings.append(.installed(CommunityInstalledStyle(style: style, receipt: receipt)))
        }
        return listings
    }

    func localRecipes(besides listings: [CommunityListing]) -> [CommunityListing] {
        guard let flexRecipes, !flexRecipes.rows.isEmpty else { return [] }
        var listed: Set<String> = []
        for listing in listings where listing.kind == .flex {
            if let receipt = receipt(for: listing), listing.owns(receipt) { listed.insert(listing.name) }
        }
        let removals = removalsByID
        return flexRecipes.rows.compactMap { row in
            guard !listed.contains(row.name) else { return nil }
            let receipt = flexRecipes.recipes.first { $0.name == row.name }?.receipt
            if let receipt, removal(for: row.name, kind: .flex, receipt: receipt, in: removals) != nil { return nil }
            return .recipe(CommunityLocalRecipe(name: row.name, version: row.version, receipt: receipt))
        }
    }

    private func merge(
        _ listing: CommunityListing, into entries: inout [String: CommunityListing], removals: [String: CatalogRemoval]
    ) {
        let logicalID = CommunityListing.comparisonID(listing.id)
        guard removals[logicalID] == nil else { return }
        guard let current = entries[logicalID] else {
            entries[logicalID] = listing
            return
        }
        let candidateOwns = receipt(for: listing).map(listing.owns) ?? false
        let currentOwns = receipt(for: current).map(current.owns) ?? false
        if candidateOwns != currentOwns {
            if candidateOwns { entries[logicalID] = listing }
        } else if current.package != nil || listing.isOfficial {
            entries[logicalID] = listing
        }
    }
}
