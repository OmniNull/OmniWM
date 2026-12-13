// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation
import OmniWMCatalog

@MainActor
@Observable
final class CommunityCatalogService {
    static let shared = CommunityCatalogService(flexRecipes: .live)
    static let automaticCheckInterval: TimeInterval = 86400

    @ObservationIgnored let styles = CommunityStyleSession()
    private(set) var updateCount = 0
    @ObservationIgnored var onUpdateCountChange: (@MainActor (Int) -> Void)?
    @ObservationIgnored private var refreshing: Task<CommunityCatalogSource.Fetch, any Error>?
    @ObservationIgnored private var runtimeState: RuntimeStateStore?
    @ObservationIgnored private var countedSource: String?
    @ObservationIgnored let flexRecipes: FlexRecipeStore?

    init(flexRecipes: FlexRecipeStore? = nil) {
        self.flexRecipes = flexRecipes
    }

    func refresh(
        _ load: @escaping @Sendable () async throws -> CommunityCatalogSource.Fetch
    ) -> Task<CommunityCatalogSource.Fetch, any Error> {
        if let refreshing { return refreshing }
        let task = Task {
            defer { refreshing = nil }
            return try await load()
        }
        refreshing = task
        return task
    }

    func publish(updates: Int, from source: CommunityCatalogSource?) {
        publish(updates: updates, sourceID: source?.id)
    }

    func publish(updates: Int, sourceID: String?) {
        countedSource = sourceID
        if let sourceID { runtimeState?.communityUpdates = RuntimeCommunityUpdates(source: sourceID, count: updates) }
        show(updates)
    }

    func checkAutomatically(
        configuration: ShellConfigurationCoordinator, runtimeState: RuntimeStateStore, fetches: Bool,
        source: CommunityCatalogSource? = .current,
        officialSource: (any ShellStyleSource)? = CommunityCatalog.officialStyleSource, now: Date = Date()
    ) async {
        guard let identity = CommunityCatalog.sourceID(catalog: source, official: officialSource) else { return }
        self.runtimeState = runtimeState
        if countedSource == identity {
            runtimeState.communityUpdates = RuntimeCommunityUpdates(source: identity, count: updateCount)
        } else if let saved = runtimeState.communityUpdates, saved.source == identity {
            show(saved.count)
        }
        guard fetches else { return }
        if let last = runtimeState.communityLastCheckedAt, now.timeIntervalSince(last) < Self.automaticCheckInterval {
            return
        }
        runtimeState.communityLastCheckedAt = now
        let catalog = CommunityCatalog(
            configuration: configuration, source: source, service: self, officialSource: officialSource,
            flexRecipes: flexRecipes
        )
        await catalog.load(refreshingStyles: true, includesBrowsedRepositories: false)
    }

    private func show(_ updates: Int) {
        guard updates != updateCount else { return }
        updateCount = updates
        onUpdateCountChange?(updates)
    }
}
