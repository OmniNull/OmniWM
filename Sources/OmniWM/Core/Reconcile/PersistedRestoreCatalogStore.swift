// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct RestoreCatalogBuildSnapshot: Sendable {
    let entries: [PersistedWindowRestoreCatalogBuildEntry]
    var departedEntries: [PersistedWindowRestoreEntry] = []
}

struct DepartedWindowRestoreEntry {
    let entry: PersistedWindowRestoreEntry
    let closedAt: ContinuousClock.Instant
    var ownerTerminatedAt: ContinuousClock.Instant?
    let reservedBootEntryIndex: Int?

    func isClaimable(at now: ContinuousClock.Instant) -> Bool {
        guard let ownerTerminatedAt else { return false }
        return now - ownerTerminatedAt <= PersistedRestoreCatalogStore.relaunchClaimPeriod
    }
}

struct RestoredNiriColumn: Equatable {
    let workspaceId: WorkspaceDescriptor.ID
    let index: Int
}

struct PersistedWindowRestoreCatalogBuildEntry: Sendable {
    let token: WindowToken
    let metadata: ManagedReplacementMetadata
    let workspaceName: String
    let topologyProfile: TopologyProfile
    let preferredMonitor: DisplayFingerprint?
    let floatingFrame: CGRect?
    let normalizedFloatingOrigin: CGPoint?
    let restoreToFloating: Bool
    let rescueEligible: Bool
    let niriPlacement: PersistedNiriPlacement?
    let detachedNiriContainerSizingState: NiriContainerSizingState?
    let dwindlePlacement: PersistedDwindlePlacement?

    func persistedEntry() -> PersistedWindowRestoreEntry? {
        guard let key = PersistedWindowRestoreKey(metadata: metadata) else { return nil }
        return persistedEntry(for: key)
    }

    func persistedEntry(for key: PersistedWindowRestoreKey) -> PersistedWindowRestoreEntry {
        return PersistedWindowRestoreEntry(
            key: key,
            identity: PersistedWindowRestoreIdentity(token: token, normalizedBundleId: key.baseKey.bundleId),
            restoreIntent: PersistedRestoreIntent(
                workspaceName: workspaceName,
                topologyProfile: topologyProfile,
                preferredMonitor: preferredMonitor,
                floatingFrame: floatingFrame,
                normalizedFloatingOrigin: normalizedFloatingOrigin,
                restoreToFloating: restoreToFloating,
                rescueEligible: rescueEligible,
                niriPlacement: niriPlacement,
                detachedNiriContainerSizingState: detachedNiriContainerSizingState,
                dwindlePlacement: dwindlePlacement
            )
        )
    }
}

enum PersistedWindowRestoreCatalogBuilder {
    static func build(from snapshot: RestoreCatalogBuildSnapshot) -> PersistedWindowRestoreCatalog {
        var candidatesByBaseKey: [PersistedWindowRestoreBaseKey: [PersistedWindowRestoreEntry]] = [:]

        for snapshotEntry in snapshot.entries {
            guard let entry = snapshotEntry.persistedEntry() else { continue }
            candidatesByBaseKey[entry.key.baseKey, default: []].append(entry)
        }

        var persistedEntries: [PersistedWindowRestoreEntry] = []
        persistedEntries.reserveCapacity(candidatesByBaseKey.count)

        for candidates in candidatesByBaseKey.values {
            if candidates.count == 1, let candidate = candidates.first {
                persistedEntries.append(candidate)
                continue
            }

            let identityCandidates = candidates.filter { $0.identity != nil }
            persistedEntries.append(contentsOf: identityCandidates)

            let semanticCandidates = candidates.filter { $0.identity == nil }
            let candidatesByTitle = Dictionary(grouping: semanticCandidates, by: { $0.key.title })
            for (title, titledCandidates) in candidatesByTitle where title != nil && titledCandidates.count == 1 {
                if let candidate = titledCandidates.first {
                    persistedEntries.append(candidate)
                }
            }
        }
        persistedEntries.append(contentsOf: snapshot.departedEntries)

        persistedEntries.sort { lhs, rhs in
            let lhsWorkspace = lhs.restoreIntent.workspaceName
            let rhsWorkspace = rhs.restoreIntent.workspaceName
            if lhsWorkspace != rhsWorkspace {
                return lhsWorkspace < rhsWorkspace
            }
            if lhs.key.baseKey.bundleId != rhs.key.baseKey.bundleId {
                return lhs.key.baseKey.bundleId < rhs.key.baseKey.bundleId
            }
            if (lhs.key.title ?? "") != (rhs.key.title ?? "") {
                return (lhs.key.title ?? "") < (rhs.key.title ?? "")
            }
            if lhs.identity?.pid != rhs.identity?.pid {
                return (lhs.identity?.pid ?? Int32.min) < (rhs.identity?.pid ?? Int32.min)
            }
            return (lhs.identity?.windowId ?? Int.min) < (rhs.identity?.windowId ?? Int.min)
        }

        return PersistedWindowRestoreCatalog(entries: persistedEntries)
    }
}

@MainActor
final class PersistedRestoreCatalogStore {
    static let departedWindowGracePeriod: Duration = .seconds(5)
    nonisolated static let relaunchClaimPeriod: Duration = .seconds(120)

    let bootCatalog: PersistedWindowRestoreCatalog
    private(set) var consumedBootEntries: Set<PersistedWindowRestoreConsumptionKey> = []
    private var departedEntries: [PersistedWindowRestoreIdentity: DepartedWindowRestoreEntry] = [:]
    private var hasTerminatedDeparture = false
    private var sightedTokens: Set<WindowToken> = []
    private var hydratedTokens: Set<WindowToken> = []
    private var restoredNiriColumns: [WindowToken: RestoredNiriColumn] = [:]
    private var reservedBootEntriesByToken: [WindowToken: Int] = [:]
    private(set) var titleReservedEntries: Set<PersistedWindowRestoreConsumptionKey> = []
    private(set) var supersededBootEntries: Set<PersistedWindowRestoreConsumptionKey> = []
    var now: @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }

    private var dirty = false
    private var saveScheduled = false
    private var buildInFlight = false
    private var revision: UInt64 = 0
    private let buildSnapshot: @MainActor () -> RestoreCatalogBuildSnapshot
    private let save: @MainActor (PersistedWindowRestoreCatalog) -> Void

    init(
        bootCatalog: PersistedWindowRestoreCatalog,
        buildSnapshot: @escaping @MainActor () -> RestoreCatalogBuildSnapshot,
        save: @escaping @MainActor (PersistedWindowRestoreCatalog) -> Void
    ) {
        self.bootCatalog = bootCatalog
        self.buildSnapshot = buildSnapshot
        self.save = save
    }

    var claimableDepartedEntries: [PersistedWindowRestoreEntry] {
        let now = now()
        return departedEntries.values.filter { $0.isClaimable(at: now) }.map(\.entry)
    }

    var hasRestoreCandidates: Bool {
        guard bootCatalog.entries.isEmpty else { return true }
        guard hasTerminatedDeparture else { return false }
        let now = now()
        guard !departedEntries.values.contains(where: { $0.isClaimable(at: now) }) else { return true }
        dropExpiredDepartures(now: now)
        return false
    }

    func noteConsumed(
        _ key: PersistedWindowRestoreConsumptionKey,
        from source: PersistedRestoreClaimSource,
        by token: WindowToken,
        restoredNiriColumn: RestoredNiriColumn? = nil,
        reservingEntryForItsTitle: Bool = false,
        byTitle: Bool = false
    ) {
        if !byTitle {
            hydratedTokens.insert(token)
        }
        restoredNiriColumns[token] = restoredNiriColumn
        if reservingEntryForItsTitle {
            titleReservedEntries.insert(key)
            if case let .boot(index) = source {
                reservedBootEntriesByToken[token] = index
            }
            return
        }
        titleReservedEntries.remove(key)
        switch source {
        case .boot:
            consumedBootEntries.insert(key)
        case .departure:
            guard let identity = key.identity else { return }
            departedEntries[identity] = nil
            scheduleSave()
        }
    }

    func noteHydrated(_ token: WindowToken, by hydration: PersistedHydrationMutation) {
        var restoredNiriColumn: RestoredNiriColumn?
        if let placement = hydration.niriPlacement, placement.hasColumnPosition {
            restoredNiriColumn = RestoredNiriColumn(workspaceId: hydration.workspaceId, index: placement.columnIndex)
        }
        noteConsumed(
            hydration.consumedEntry,
            from: hydration.claimSource,
            by: token,
            restoredNiriColumn: restoredNiriColumn,
            reservingEntryForItsTitle: hydration.reservesEntryForItsTitle,
            byTitle: hydration.isTitleClaim
        )
    }

    func noteSighted(_ token: WindowToken) -> Bool {
        sightedTokens.insert(token).inserted
    }

    func hasSighted(_ token: WindowToken) -> Bool {
        sightedTokens.contains(token)
    }

    func hasHydrated(_ token: WindowToken) -> Bool {
        hydratedTokens.contains(token)
    }

    func restoredNiriColumn(of token: WindowToken) -> RestoredNiriColumn? {
        restoredNiriColumns[token]
    }

    func noteRekeyed(from oldToken: WindowToken, to newToken: WindowToken) {
        if sightedTokens.remove(oldToken) != nil {
            sightedTokens.insert(newToken)
        }
        if hydratedTokens.remove(oldToken) != nil {
            hydratedTokens.insert(newToken)
        }
        restoredNiriColumns[newToken] = restoredNiriColumns.removeValue(forKey: oldToken)
        if let index = reservedBootEntriesByToken.removeValue(forKey: oldToken) {
            reservedBootEntriesByToken[newToken] = index
        }
    }

    func noteWindowDeparted(_ token: WindowToken, entry: PersistedWindowRestoreEntry?) {
        sightedTokens.remove(token)
        hydratedTokens.remove(token)
        restoredNiriColumns[token] = nil
        let reservedBootEntryIndex = reservedBootEntriesByToken.removeValue(forKey: token)
        guard let entry, let identity = entry.identity else { return }
        let now = now()
        dropExpiredDepartures(now: now)
        departedEntries[identity] = DepartedWindowRestoreEntry(
            entry: entry,
            closedAt: now,
            ownerTerminatedAt: nil,
            reservedBootEntryIndex: reservedBootEntryIndex
        )
    }

    func noteProcessTerminated(pid: pid_t) {
        let now = now()
        dropExpiredDepartures(now: now)
        let quitIdentities = departedEntries.filter { $0.key.pid == pid && $0.value.ownerTerminatedAt == nil }.keys
        guard !quitIdentities.isEmpty else { return }
        let bundleIds = Set(quitIdentities.map(\.bundleId))
        departedEntries = departedEntries.filter {
            $0.value.ownerTerminatedAt == nil || !bundleIds.contains($0.key.bundleId)
        }
        for identity in quitIdentities {
            departedEntries[identity]?.ownerTerminatedAt = now
            guard let index = departedEntries[identity]?.reservedBootEntryIndex else { continue }
            let bootEntry = bootCatalog.entries[index]
            guard departedEntries[identity]?.entry.key == bootEntry.key else { continue }
            let key = PersistedWindowRestoreConsumptionKey(entry: bootEntry)
            if !consumedBootEntries.contains(key) {
                supersededBootEntries.insert(key)
            }
        }
        hasTerminatedDeparture = true
        scheduleSave()
    }

    private func dropExpiredDepartures(now: ContinuousClock.Instant) {
        departedEntries = departedEntries.filter {
            $0.value.ownerTerminatedAt == nil
                ? now - $0.value.closedAt <= Self.departedWindowGracePeriod
                : $0.value.isClaimable(at: now)
        }
        if hasTerminatedDeparture {
            hasTerminatedDeparture = departedEntries.values.contains { $0.ownerTerminatedAt != nil }
        }
    }

    func scheduleSave() {
        markDirty()
        enqueueSave()
    }

    func flushNow() {
        markDirty()
        dirty = false
        save(PersistedWindowRestoreCatalogBuilder.build(from: catalogSnapshot()))
    }

    private func catalogSnapshot() -> RestoreCatalogBuildSnapshot {
        var snapshot = buildSnapshot()
        let departed = claimableDepartedEntries
        guard !departed.isEmpty else { return snapshot }
        let trackedBaseKeys = Set(snapshot.entries.compactMap { PersistedWindowRestoreBaseKey(metadata: $0.metadata) })
        snapshot.departedEntries = departed.filter { !trackedBaseKeys.contains($0.key.baseKey) }
        return snapshot
    }

    private func markDirty() {
        dirty = true
        revision &+= 1
    }

    private func enqueueSave() {
        guard !saveScheduled, !buildInFlight else { return }
        saveScheduled = true

        Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 75_000_000)
            } catch {
                return
            }
            guard let self else { return }
            self.saveScheduled = false
            self.startBuildIfNeeded()
        }
    }

    private func startBuildIfNeeded() {
        guard dirty else { return }
        dirty = false
        buildInFlight = true
        let revision = revision
        let snapshot = catalogSnapshot()

        Task { [weak self] in
            let catalog = await Task.detached(priority: .utility) {
                PersistedWindowRestoreCatalogBuilder.build(from: snapshot)
            }.value
            self?.completeBuild(catalog, revision: revision)
        }
    }

    private func completeBuild(_ catalog: PersistedWindowRestoreCatalog, revision: UInt64) {
        buildInFlight = false
        if revision == self.revision, !dirty {
            save(catalog)
            return
        }
        if dirty {
            enqueueSave()
        }
    }
}
