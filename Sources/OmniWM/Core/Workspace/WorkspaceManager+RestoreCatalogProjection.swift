// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension WorkspaceManager {
    func plannedPersistedHydrationMutation(for token: WindowToken) -> PersistedHydrationMutation? {
        guard let entry = windowQueries.entry(for: token), entry.hiddenState == nil else { return nil }
        let store = persistedRestoreCatalogStore
        let isFirstSighting = entry.managedReplacementMetadata != nil && store.noteSighted(token)
        guard store.hasRestoreCandidates,
              let metadata = persistedRestoreMetadata(for: entry),
              let hydrationPlan = planPersistedHydration(
                  for: token,
                  metadata: metadata,
                  isFirstSighting: isFirstSighting
              )
        else {
            return nil
        }

        return persistedHydrationMutation(from: hydrationPlan)
    }

    func hasPreparedAdmissionRestore(
        for token: WindowToken, metadata: borrowing ManagedReplacementMetadata
    ) -> Bool {
        guard persistedRestoreCatalogStore.hasRestoreCandidates else { return false }
        let isFirstSighting = !persistedRestoreCatalogStore.hasSighted(token)
        if metadata.bundleId != nil {
            return planPersistedHydration(for: token, metadata: metadata, isFirstSighting: isFirstSighting) != nil
        }
        var metadata = copy metadata
        metadata.bundleId = persistedRestoreBundleIdProvider?(token.pid)
        return planPersistedHydration(for: token, metadata: metadata, isFirstSighting: isFirstSighting) != nil
    }

    @inline(__always)
    private func planPersistedHydration(
        for token: WindowToken, metadata: ManagedReplacementMetadata, isFirstSighting: Bool
    ) -> PersistedRestorePlanner.Plan? {
        let store = persistedRestoreCatalogStore
        guard !store.hasHydrated(token) else { return nil }
        return PersistedRestorePlanner.plan(
            .init(
                token: token,
                metadata: metadata,
                catalog: store.bootCatalog,
                consumedEntries: store.consumedBootEntries,
                firstSighting: isFirstSighting ? firstSighting(of: token) : nil,
                monitors: monitors,
                workspaceIdForName: { [weak self] workspaceName in
                    self?.workspaceId(for: workspaceName, createIfMissing: false)
                },
                titleReservedEntries: store.titleReservedEntries,
                supersededEntries: store.supersededBootEntries
            ),
            savedNiriColumnIsFree: { workspaceId, columnIndex in
                niriColumn(columnIndex, in: workspaceId, holdsOnlyWindowsRestoredInto: store)
            }
        )
    }

    private func niriColumn(
        _ columnIndex: Int,
        in workspaceId: WorkspaceDescriptor.ID,
        holdsOnlyWindowsRestoredInto store: PersistedRestoreCatalogStore
    ) -> Bool {
        windowQueries.allEntries().allSatisfy { entry in
            guard entry.workspaceId == workspaceId,
                  entry.mode == .tiling,
                  entry.restoreIntent?.niriPlacement?.columnIndex == columnIndex
            else { return true }
            return store.restoredNiriColumn(of: entry.token)
                == RestoredNiriColumn(workspaceId: workspaceId, index: columnIndex)
        }
    }

    private func firstSighting(of token: WindowToken) -> PersistedRestorePlanner.FirstSighting {
        var siblingBaseKeys: Set<PersistedWindowRestoreBaseKey> = []
        var otherProcessBaseKeys: Set<PersistedWindowRestoreBaseKey> = []
        for entry in windowQueries.allEntries() where entry.token != token {
            guard let metadata = persistedRestoreMetadata(for: entry),
                  let baseKey = PersistedWindowRestoreBaseKey(metadata: metadata)
            else { continue }
            if entry.pid == token.pid {
                siblingBaseKeys.insert(baseKey)
            } else {
                otherProcessBaseKeys.insert(baseKey)
            }
        }
        return .init(
            departedEntries: persistedRestoreCatalogStore.claimableDepartedEntries,
            trackedSiblingBaseKeys: siblingBaseKeys,
            otherProcessBaseKeys: otherProcessBaseKeys
        )
    }

    func departingWindowRestoreEntry(for token: WindowToken) -> PersistedWindowRestoreEntry? {
        guard let entry = windowQueries.entry(for: token) else { return nil }
        return persistedWindowRestoreCatalogBuildEntry(
            for: entry,
            context: monitorResolutionContext(),
            detachedNiriPlacement: niriEngine?.persistedPlacement(for: token, in: entry.workspaceId),
            keepsDwindlePlacement: false
        )?.persistedEntry()
    }

    func flushPersistedWindowRestoreCatalogNow() {
        persistedRestoreCatalogStore.flushNow()
    }

    func schedulePersistedWindowRestoreCatalogSave() {
        persistedRestoreCatalogStore.scheduleSave()
    }

    func persistedRestoreMetadata(for entry: WindowState) -> ManagedReplacementMetadata? {
        let bundleId = entry.managedReplacementMetadata?.bundleId
            ?? persistedRestoreBundleIdProvider?(entry.pid)
        guard bundleId != nil || entry.managedReplacementMetadata != nil else {
            return nil
        }

        let fallback = ManagedReplacementMetadata(
            bundleId: bundleId,
            workspaceId: entry.workspaceId,
            mode: entry.mode,
            role: nil,
            subrole: nil,
            title: nil,
            windowLevel: nil,
            parentWindowId: nil,
            frame: entry.observedState.frame ?? entry.desiredState.floatingFrame ?? entry.floatingState?.lastFrame,
            transientWindowServerEvidence: entry.managedReplacementMetadata?.transientWindowServerEvidence ?? false,
            degradedWindowServerChildEvidence: entry.managedReplacementMetadata?
                .degradedWindowServerChildEvidence ?? false
        )

        guard let metadata = entry.managedReplacementMetadata else {
            return fallback
        }

        var merged = fallback.mergingNonNilValues(from: metadata)
        merged.workspaceId = entry.workspaceId
        merged.mode = entry.mode
        return merged
    }

    func persistedWindowRestoreCatalogBuildSnapshot() -> RestoreCatalogBuildSnapshot {
        let context = monitorResolutionContext()
        return RestoreCatalogBuildSnapshot(entries: windowQueries.allEntries().compactMap {
            persistedWindowRestoreCatalogBuildEntry(for: $0, context: context)
        })
    }

    private func persistedWindowRestoreCatalogBuildEntry(
        for entry: WindowState,
        context: MonitorResolutionContext,
        detachedNiriPlacement: PersistedNiriPlacement? = nil,
        keepsDwindlePlacement: Bool = true
    ) -> PersistedWindowRestoreCatalogBuildEntry? {
        guard let metadata = persistedRestoreMetadata(for: entry),
              let restoreIntent = entry.restoreIntent,
              let workspaceName = descriptor(for: entry.workspaceId)?.name
        else {
            return nil
        }

        let preferredMonitor: DisplayFingerprint?
        if configuredMonitorDescription(for: workspaceName, context: context) != nil {
            preferredMonitor = homeMonitor(for: entry.workspaceId, context: context).map(DisplayFingerprint.init)
        } else {
            preferredMonitor = monitor(for: entry.workspaceId, context: context).map(DisplayFingerprint.init)
                ?? restoreIntent.preferredMonitor
        }

        return PersistedWindowRestoreCatalogBuildEntry(
            token: entry.token,
            metadata: metadata,
            workspaceName: workspaceName,
            topologyProfile: context.topologyProfile,
            preferredMonitor: preferredMonitor,
            floatingFrame: restoreIntent.floatingFrame,
            normalizedFloatingOrigin: restoreIntent.normalizedFloatingOrigin,
            restoreToFloating: restoreIntent.restoreToFloating,
            rescueEligible: restoreIntent.rescueEligible,
            niriPlacement: detachedNiriPlacement?.withoutColumnPosition ?? restoreIntent.niriPlacement,
            detachedNiriContainerSizingState: detachedNiriPlacement?.column.containerSizingState
                ?? restoreIntent.detachedNiriContainerSizingState,
            dwindlePlacement: keepsDwindlePlacement ? restoreIntent.dwindlePlacement : nil
        )
    }
}
