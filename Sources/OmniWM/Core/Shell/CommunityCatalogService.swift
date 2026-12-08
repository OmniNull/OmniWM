// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation
import OmniWMCatalog

@MainActor
@Observable
final class CommunityCatalogService {
    static let shared = CommunityCatalogService()
    static let automaticCheckInterval: TimeInterval = 86400

    private(set) var updateCount = 0
    @ObservationIgnored var onUpdateCountChange: (@MainActor (Int) -> Void)?
    @ObservationIgnored private var refreshing: Task<CatalogIndex, any Error>?
    @ObservationIgnored private var runtimeState: RuntimeStateStore?
    @ObservationIgnored private var counted = false

    func refresh(_ load: @escaping @Sendable () async throws -> CatalogIndex) -> Task<CatalogIndex, any Error> {
        if let refreshing { return refreshing }
        let task = Task {
            defer { refreshing = nil }
            return try await load()
        }
        refreshing = task
        return task
    }

    func publish(updates: Int, from source: CommunityCatalogSource?) {
        counted = true
        if let source { runtimeState?.communityUpdates = RuntimeCommunityUpdates(source: source.id, count: updates) }
        show(updates)
    }

    func checkAutomatically(
        configuration: ShellConfigurationCoordinator, runtimeState: RuntimeStateStore, fetches: Bool,
        source: CommunityCatalogSource? = .current, now: Date = Date()
    ) async {
        guard let source else { return }
        self.runtimeState = runtimeState
        if counted {
            runtimeState.communityUpdates = RuntimeCommunityUpdates(source: source.id, count: updateCount)
        } else if let saved = runtimeState.communityUpdates, saved.source == source.id {
            show(saved.count)
        }
        guard fetches else { return }
        if let last = runtimeState.communityLastCheckedAt, now.timeIntervalSince(last) < Self.automaticCheckInterval {
            return
        }
        runtimeState.communityLastCheckedAt = now
        await CommunityCatalog(configuration: configuration, source: source, service: self).load()
    }

    private func show(_ updates: Int) {
        guard updates != updateCount else { return }
        updateCount = updates
        onUpdateCountChange?(updates)
    }
}
