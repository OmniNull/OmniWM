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
                monitors: monitors,
                workspaceIdForName: { [weak self] workspaceName in
                    self?.workspaceId(for: workspaceName, createIfMissing: false)
                },
                titleReservedEntries: store.titleReservedEntries,
                supersededEntries: store.supersededBootEntries
            ),
            isFirstSighting: isFirstSighting && settings.workspaces.restoreReopenedAppWindowsUntracked,
            claimableDepartures: { store.claimableDepartedEntries },
            hasBlockingSibling: { baseKey, blocksSameProcess in
                hasBlockingRestoreSibling(of: token, baseKey: baseKey, blocksSameProcess: blocksSameProcess)
            },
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
        windowQueries.firstToken(in: workspaceId, mode: .tiling) { entry in
            guard entry.restoreIntent?.niriPlacement?.columnIndex == columnIndex else { return false }
            return store.restoredNiriColumn(of: entry.token)
                != RestoredNiriColumn(workspaceId: workspaceId, index: columnIndex)
        } == nil
    }

    private func hasBlockingRestoreSibling(
        of token: WindowToken, baseKey: borrowing PersistedWindowRestoreBaseKey, blocksSameProcess: Bool
    ) -> Bool {
        windowQueries.containsEntry { entry in
            guard entry.token != token,
                  blocksSameProcess || entry.pid != token.pid,
                  let metadata = persistedRestoreMetadata(for: entry),
                  let siblingKey = PersistedWindowRestoreBaseKey(metadata: metadata)
            else { return false }
            return siblingKey == baseKey
        }
    }

    func departingWindowRestoreEntry(for entry: borrowing WindowState) -> PersistedWindowRestoreEntry? {
        guard let metadata = persistedRestoreMetadata(for: entry),
              entry.restoreIntent != nil,
              let key = PersistedWindowRestoreKey(metadata: metadata)
        else { return nil }
        let token = entry.token
        let workspaceId = entry.workspaceId
        return persistedWindowRestoreCatalogBuildEntry(
            for: entry,
            metadata: metadata,
            context: monitorResolutionContext(),
            detachedNiriPlacement: niriEngine?.persistedPlacement(for: token, in: workspaceId),
            keepsDwindlePlacement: false
        )?.persistedEntry(for: key)
    }

    func flushPersistedWindowRestoreCatalogNow() {
        persistedRestoreCatalogStore.flushNow()
    }

    func schedulePersistedWindowRestoreCatalogSave() {
        persistedRestoreCatalogStore.scheduleSave()
    }

    func persistedRestoreMetadata(for entry: borrowing WindowState) -> ManagedReplacementMetadata? {
        let metadata = entry.managedReplacementMetadata
        let pid = entry.pid
        let bundleId = metadata?.bundleId ?? persistedRestoreBundleIdProvider?(pid)
        guard bundleId != nil || metadata != nil else {
            return nil
        }

        let frame: CGRect? = if let observed = entry.observedState.frame {
            observed
        } else if let desired = entry.desiredState.floatingFrame {
            desired
        } else {
            entry.floatingState?.lastFrame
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
            frame: frame,
            transientWindowServerEvidence: metadata?.transientWindowServerEvidence ?? false,
            degradedWindowServerChildEvidence: metadata?.degradedWindowServerChildEvidence ?? false
        )

        guard let metadata else {
            return fallback
        }

        var merged = fallback.mergingNonNilValues(from: metadata)
        merged.workspaceId = entry.workspaceId
        merged.mode = entry.mode
        return merged
    }

    func persistedWindowRestoreCatalogBuildSnapshot() -> RestoreCatalogBuildSnapshot {
        let context = monitorResolutionContext()
        return RestoreCatalogBuildSnapshot(entries: windowQueries.allEntries().compactMap { entry in
            guard let metadata = persistedRestoreMetadata(for: entry) else { return nil }
            return persistedWindowRestoreCatalogBuildEntry(for: entry, metadata: metadata, context: context)
        })
    }

    private func persistedWindowRestoreCatalogBuildEntry(
        for entry: borrowing WindowState,
        metadata: ManagedReplacementMetadata,
        context: @autoclosure () -> MonitorResolutionContext,
        detachedNiriPlacement: @autoclosure () -> PersistedNiriPlacement? = nil,
        keepsDwindlePlacement: Bool = true
    ) -> PersistedWindowRestoreCatalogBuildEntry? {
        guard let restoreIntent = entry.restoreIntent,
              let workspaceName = descriptor(for: entry.workspaceId)?.name
        else {
            return nil
        }

        let context = context()
        let preferredMonitor: DisplayFingerprint?
        if configuredMonitorDescription(for: workspaceName, context: context) != nil {
            preferredMonitor = homeMonitor(for: entry.workspaceId, context: context).map(DisplayFingerprint.init)
        } else {
            preferredMonitor = monitor(for: entry.workspaceId, context: context).map(DisplayFingerprint.init)
                ?? restoreIntent.preferredMonitor
        }

        let detachedNiriPlacement = detachedNiriPlacement()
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
