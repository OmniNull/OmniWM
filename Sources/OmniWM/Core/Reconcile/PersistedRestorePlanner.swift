// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum PersistedRestorePlanner {
    struct Input {
        let token: WindowToken
        let metadata: ManagedReplacementMetadata
        let catalog: PersistedWindowRestoreCatalog
        let consumedEntries: Set<PersistedWindowRestoreConsumptionKey>
        let firstSighting: FirstSighting?
        let monitors: [Monitor]
        let workspaceIdForName: (String) -> WorkspaceDescriptor.ID?
        var savedNiriColumnIsFree: (WorkspaceDescriptor.ID, Int) -> Bool = { _, _ in true }
        var titleReservedEntries: Set<PersistedWindowRestoreConsumptionKey> = []
        var supersededEntries: Set<PersistedWindowRestoreConsumptionKey> = []
    }

    struct FirstSighting {
        let departedEntries: [PersistedWindowRestoreEntry]
        let trackedSiblingBaseKeys: Set<PersistedWindowRestoreBaseKey>
        let otherProcessBaseKeys: Set<PersistedWindowRestoreBaseKey>
    }

    struct Plan: Equatable {
        let persistedEntry: PersistedWindowRestoreEntry
        let workspaceId: WorkspaceDescriptor.ID
        let preferredMonitorId: Monitor.ID?
        let targetMode: TrackedWindowMode
        let floatingFrame: CGRect?
        let niriPlacement: PersistedNiriPlacement?
        let detachedNiriContainerSizingState: NiriContainerSizingState?
        let dwindlePlacement: PersistedDwindlePlacement?
        let consumedKey: PersistedWindowRestoreKey
        let consumedEntry: PersistedWindowRestoreConsumptionKey
        let reservesEntryForItsTitle: Bool
        let isWildcardClaim: Bool
    }

    static func plan(_ input: Input) -> Plan? {
        let titledMatch = soleHydrationMatch(
            token: input.token,
            metadata: input.metadata,
            catalog: input.catalog,
            consumedEntries: input.consumedEntries,
            supersededEntries: input.supersededEntries
        )
        guard let persistedEntry = titledMatch ?? input.firstSighting.flatMap({ firstSightingMatch(input, $0) }),
              let workspaceId = input.workspaceIdForName(persistedEntry.restoreIntent.workspaceName)
        else {
            return nil
        }

        let preferredMonitor = resolvePersistedPreferredMonitor(
            persistedEntry.restoreIntent.preferredMonitor,
            fallbackWorkspaceId: workspaceId,
            monitors: input.monitors
        )

        let targetMode: TrackedWindowMode = persistedEntry.restoreIntent.restoreToFloating ? .floating : input.metadata
            .mode
        let floatingFrame = persistedEntry.restoreIntent.rescueEligible
            ? resolvedPersistedFloatingFrame(
                for: persistedEntry.restoreIntent,
                preferredMonitor: preferredMonitor
            )
            : nil
        let isIdentityMatch = persistedEntry.identity?.matches(token: input.token, metadata: input.metadata) == true
        let title = PersistedWindowRestoreKey.normalizeTitle(input.metadata.title)
        let niriPlacement = persistedEntry.restoreIntent.niriPlacement
        let keepsNiriSlot = isIdentityMatch || titledMatch != nil && niriPlacement.map {
            input.savedNiriColumnIsFree(workspaceId, $0.columnIndex)
        } == true

        return Plan(
            persistedEntry: persistedEntry,
            workspaceId: workspaceId,
            preferredMonitorId: preferredMonitor?.id,
            targetMode: targetMode,
            floatingFrame: floatingFrame,
            niriPlacement: keepsNiriSlot ? niriPlacement : niriPlacement?.withoutColumnPosition,
            detachedNiriContainerSizingState: persistedEntry.restoreIntent.detachedNiriContainerSizingState,
            dwindlePlacement: titledMatch == nil ? nil : persistedEntry.restoreIntent.dwindlePlacement,
            consumedKey: persistedEntry.key,
            consumedEntry: PersistedWindowRestoreConsumptionKey(entry: persistedEntry),
            reservesEntryForItsTitle: titledMatch == nil && persistedEntry.key.title != nil
                && persistedEntry.key.title != title,
            isWildcardClaim: titledMatch != nil && !isIdentityMatch && persistedEntry.key.title == nil
        )
    }

    private static func soleHydrationMatch(
        token: WindowToken,
        metadata: ManagedReplacementMetadata,
        catalog: PersistedWindowRestoreCatalog,
        consumedEntries: Set<PersistedWindowRestoreConsumptionKey>,
        supersededEntries: Set<PersistedWindowRestoreConsumptionKey>
    ) -> PersistedWindowRestoreEntry? {
        guard let baseKey = PersistedWindowRestoreBaseKey(metadata: metadata) else { return nil }
        let entries = catalog.entries
        let span = entries.span
        var hasHardMatch = false
        var match: Int?
        var matchCount = 0
        for index in span.indices
            where span[index].identity?.pid == token.pid
            && span[index].identity?.windowId == token.windowId
            && span[index].identity?.bundleId == baseKey.bundleId
        {
            hasHardMatch = true
            guard !consumedEntries.contains(PersistedWindowRestoreConsumptionKey(entry: span[index])) else {
                continue
            }
            match = index
            matchCount += 1
        }
        if !hasHardMatch {
            let title = PersistedWindowRestoreKey.normalizeTitle(metadata.title)
            for index in span.indices
                where span[index].key.baseKey == baseKey
                && (span[index].key.title == nil || span[index].key.title == title)
                && !consumedEntries.contains(PersistedWindowRestoreConsumptionKey(entry: span[index]))
                && !supersededEntries.contains(PersistedWindowRestoreConsumptionKey(entry: span[index]))
            {
                match = index
                matchCount += 1
            }
        }
        guard matchCount == 1, let match else { return nil }
        return entries[match]
    }

    private static func firstSightingMatch(
        _ input: Input,
        _ firstSighting: FirstSighting
    ) -> PersistedWindowRestoreEntry? {
        guard let baseKey = PersistedWindowRestoreBaseKey(metadata: input.metadata),
              !firstSighting.otherProcessBaseKeys.contains(baseKey)
        else { return nil }
        let unavailable = input.consumedEntries.union(input.supersededEntries)
        let bootCandidates = input.catalog.entries.filter {
            !unavailable.contains(PersistedWindowRestoreConsumptionKey(entry: $0))
        }
        let candidates = (bootCandidates + firstSighting.departedEntries).filter {
            $0.key.baseKey == baseKey && $0.identity?.pid != input.token.pid
        }
        let title = PersistedWindowRestoreKey.normalizeTitle(input.metadata.title)
        let titleMatches = candidates.filter { $0.key.title != nil && $0.key.title == title }
        if titleMatches.count == 1 {
            return titleMatches.first
        }
        let unreserved = candidates.filter {
            !input.titleReservedEntries.contains(PersistedWindowRestoreConsumptionKey(entry: $0))
        }
        guard unreserved.count == 1, !firstSighting.trackedSiblingBaseKeys.contains(baseKey) else { return nil }
        return unreserved.first
    }

    private static func resolvePersistedPreferredMonitor(
        _ preferredMonitor: DisplayFingerprint?,
        fallbackWorkspaceId _: WorkspaceDescriptor.ID,
        monitors: [Monitor]
    ) -> Monitor? {
        guard let preferredMonitor else {
            return monitors.first
        }

        if let displayUUID = preferredMonitor.displayUUID {
            var match: Monitor?
            for monitor in monitors where monitor.displayUUID == displayUUID {
                guard match == nil else {
                    match = nil
                    break
                }
                match = monitor
            }
            if let match {
                return match
            }
        } else if let exactRuntimeMonitor = monitors.first(where: {
            $0.displayUUID == nil &&
                $0.displayId == preferredMonitor.displayId &&
                Monitor.namesMatch($0.name, preferredMonitor.name)
        }) {
            return exactRuntimeMonitor
        }

        let bestFallback = monitors.min { lhs, rhs in
            let lhsScore = persistedMonitorMatchScore(
                fingerprint: preferredMonitor,
                monitor: lhs
            )
            let rhsScore = persistedMonitorMatchScore(
                fingerprint: preferredMonitor,
                monitor: rhs
            )
            if lhsScore.namePenalty != rhsScore.namePenalty {
                return lhsScore.namePenalty < rhsScore.namePenalty
            }
            if lhsScore.geometryDelta != rhsScore.geometryDelta {
                return lhsScore.geometryDelta < rhsScore.geometryDelta
            }
            return MonitorRestoreOrder(monitor: lhs) < MonitorRestoreOrder(monitor: rhs)
        }

        return bestFallback ?? monitors.first
    }

    private static func persistedMonitorMatchScore(
        fingerprint: DisplayFingerprint,
        monitor: Monitor
    ) -> (namePenalty: Int, geometryDelta: CGFloat) {
        let namePenalty = fingerprint.name.localizedCaseInsensitiveCompare(monitor.name) == .orderedSame ? 0 : 1
        let anchorDistance = fingerprint.anchorPoint.distanceSquared(to: monitor.workspaceAnchorPoint)
        let widthDelta = abs(fingerprint.frameSize.width - monitor.frame.width)
        let heightDelta = abs(fingerprint.frameSize.height - monitor.frame.height)
        return (namePenalty, anchorDistance + widthDelta + heightDelta)
    }

    private static func resolvedPersistedFloatingFrame(
        for intent: PersistedRestoreIntent,
        preferredMonitor: Monitor?
    ) -> CGRect? {
        guard let floatingFrame = intent.floatingFrame else { return nil }
        guard let preferredMonitor else { return floatingFrame }

        let currentFingerprint = DisplayFingerprint(monitor: preferredMonitor)
        let shouldUseNormalizedOrigin = intent.normalizedFloatingOrigin != nil
            && intent.preferredMonitor != currentFingerprint

        if shouldUseNormalizedOrigin,
           let normalizedFloatingOrigin = intent.normalizedFloatingOrigin
        {
            let origin = FloatingFrameGeometry.origin(
                from: normalizedFloatingOrigin,
                windowSize: floatingFrame.size,
                in: preferredMonitor.visibleFrame
            )
            return FloatingFrameGeometry.clamped(
                CGRect(origin: origin, size: floatingFrame.size),
                in: preferredMonitor.visibleFrame
            )
        }

        return FloatingFrameGeometry.clamped(floatingFrame, in: preferredMonitor.visibleFrame)
    }
}
