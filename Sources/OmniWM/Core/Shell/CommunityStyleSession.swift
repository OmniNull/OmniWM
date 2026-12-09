// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct CommunityDeferredSource: Identifiable, Equatable, Sendable {
    let repository: String
    let ref: String
    let until: Date

    var id: String {
        "\(repository)@\(ref)"
    }
}

enum CommunityStyleRequest: Sendable {
    enum Key: Hashable, Sendable {
        case checkout(String)
        case github(ShellGitHubStyleSource.Repository, ref: String?)

        var deferredName: (repository: String, ref: String)? {
            guard case let .github(repository, ref) = self else { return nil }
            return (repository.id, ref ?? "default branch")
        }
    }

    case official(any ShellStyleSource)
    case repository(ShellGitHubStyleSource.Repository, URLSession)

    var key: Key {
        switch self {
        case let .official(source):
            if let remote = source as? ShellGitHubStyleSource,
               let repository = ShellGitHubStyleSource.Repository(source: remote.source)
            {
                return .github(repository, ref: remote.ref)
            }
            return .checkout(source.source)
        case let .repository(repository, _): return .github(repository, ref: nil)
        }
    }

    struct Batch: Sendable {
        let offers: [CommunityStyleOffer]
        let warnings: [String]
    }

    @concurrent
    func fetch(budget: CommunityGitHubBudget) async throws -> Batch {
        switch self {
        case let .official(source):
            let provider: any ShellStyleSource = if let remote = source as? ShellGitHubStyleSource {
                remote.withBudget(budget)
            } else {
                source
            }
            return try await Self.batch(
                provider.styles(), provider: provider, repository: ShellGitHubStyleSource.officialRepositoryName,
                official: true, warnings: []
            )
        case let .repository(repository, session):
            let browse = try await ShellGitHubStyleSource.browse(
                repository.url.absoluteString, session: session, budget: budget
            )
            return Self.batch(
                browse.listings, provider: browse.source, repository: browse.source.repositoryName,
                official: false, warnings: browse.problems
            )
        }
    }

    private static func batch(
        _ listings: [ShellStyleListing], provider: any ShellStyleSource, repository: String,
        official: Bool, warnings: [String]
    ) -> Batch {
        let root = (provider as? ShellGitHubStyleSource)?.isRootStyle == true
        return Batch(offers: listings.map { listing in
            CommunityStyleOffer(
                listing: listing, provider: provider, repositoryName: repository,
                path: root ? "" : "styles/\(listing.name)", official: official
            )
        }, warnings: warnings)
    }
}

@MainActor
final class CommunityStyleSession {
    struct Snapshot: Sendable {
        var batch: CommunityStyleRequest.Batch?
        var problem: String?
        var deferred: CommunityDeferredSource?
    }

    private struct Flight {
        let generation: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Snapshot, any Error>]
    }

    let budget = CommunityGitHubBudget()
    private var snapshots: [CommunityStyleRequest.Key: Snapshot] = [:]
    private var flights: [CommunityStyleRequest.Key: Flight] = [:]
    private var remembered: [ShellGitHubStyleSource.Repository: URLSession] = [:]

    var browsedRepositories: [ShellGitHubStyleSource.Repository] {
        Array(remembered.keys)
    }

    func request(for repository: ShellGitHubStyleSource.Repository) -> CommunityStyleRequest {
        .repository(repository, remembered[repository] ?? .shared)
    }

    func remember(_ repository: ShellGitHubStyleSource.Repository, session: URLSession) {
        remembered[repository] = session
    }

    func snapshot(for key: CommunityStyleRequest.Key) -> Snapshot? {
        snapshots[key]
    }

    func load(_ request: CommunityStyleRequest, refreshing: Bool) async throws -> Snapshot {
        try Task.checkCancellation()
        let key = request.key
        if flights[key] == nil, !refreshing, let cached = snapshots[key] { return cached }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                if flights[key] != nil {
                    flights[key]?.waiters[id] = waiter
                } else {
                    start(request, key: key, id: id, waiter: waiter)
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(key, id: id) }
        }
    }

    private func start(
        _ request: CommunityStyleRequest, key: CommunityStyleRequest.Key, id: UUID,
        waiter: CheckedContinuation<Snapshot, any Error>
    ) {
        let generation = UUID()
        let task = Task {
            let result = await fetch(request, key: key)
            guard let flight = flights[key], flight.generation == generation else { return }
            flights.removeValue(forKey: key)
            snapshots[key] = result
            for waiter in flight.waiters.values { waiter.resume(returning: result) }
        }
        flights[key] = Flight(generation: generation, task: task, waiters: [id: waiter])
    }

    private func fetch(_ request: CommunityStyleRequest, key: CommunityStyleRequest.Key) async -> Snapshot {
        do {
            return try await Snapshot(batch: request.fetch(budget: budget))
        } catch {
            var snapshot = snapshots[key] ?? Snapshot()
            snapshot.problem = CommunityCatalog.message(for: error)
            snapshot.deferred = nil
            if let throttle = error as? CommunityGitHubBudget.Throttled, let name = key.deferredName {
                snapshot.deferred = CommunityDeferredSource(
                    repository: name.repository,
                    ref: name.ref,
                    until: throttle.until
                )
            }
            return snapshot
        }
    }

    private func cancel(_ key: CommunityStyleRequest.Key, id: UUID) {
        guard let waiter = flights[key]?.waiters.removeValue(forKey: id) else { return }
        if flights[key]?.waiters.isEmpty == true {
            flights.removeValue(forKey: key)?.task.cancel()
        }
        waiter.resume(throwing: CancellationError())
    }
}
