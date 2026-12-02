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
        let monitors: [Monitor]
        let workspaceIdForName: (String) -> WorkspaceDescriptor.ID?
        var titleReservedEntries: Set<PersistedWindowRestoreConsumptionKey> = []
        var supersededEntries: Set<PersistedWindowRestoreConsumptionKey> = []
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
        let claimSource: PersistedRestoreClaimSource
        let reservesEntryForItsTitle: Bool
        let isTitleClaim: Bool
    }

    static func plan(
        _ input: borrowing Input,
        isFirstSighting: Bool = false,
        claimableDepartures: () -> [PersistedWindowRestoreEntry] = { [] },
        hasBlockingSibling: (PersistedWindowRestoreBaseKey, _ blocksSameProcess: Bool) -> Bool = { _, _ in false },
        savedNiriColumnIsFree: (WorkspaceDescriptor.ID, Int) -> Bool = { _, _ in true }
    ) -> Plan? {
        guard let baseKey = PersistedWindowRestoreBaseKey(metadata: input.metadata) else { return nil }
        let title = PersistedWindowRestoreKey.normalizeTitle(input.metadata.title)
        let titledMatch = soleHydrationMatch(input, baseKey: baseKey, title: title)
        let match: (PersistedWindowRestoreEntry, PersistedRestoreClaimSource)?
        if let titledMatch {
            match = (input.catalog.entries[titledMatch.index], .boot(index: titledMatch.index))
        } else {
            guard isFirstSighting else { return nil }
            match = firstSightingMatch(
                input, baseKey: baseKey, title: title, departures: claimableDepartures(),
                hasBlockingSibling: hasBlockingSibling
            )
        }
        guard let (persistedEntry, claimSource) = match,
              let workspaceId = input.workspaceIdForName(persistedEntry.restoreIntent.workspaceName)
        else { return nil }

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
        let isIdentityMatch = titledMatch?.isIdentityMatch == true
        let niriPlacement = persistedEntry.restoreIntent.niriPlacement
        let keepsNiriSlot = isIdentityMatch || titledMatch != nil && niriPlacement.map {
            savedNiriColumnIsFree(workspaceId, $0.columnIndex)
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
            claimSource: claimSource,
            reservesEntryForItsTitle: titledMatch == nil && persistedEntry.key.title != nil
                && persistedEntry.key.title != title,
            isTitleClaim: titledMatch != nil && !isIdentityMatch
        )
    }

    private static func soleHydrationMatch(
        _ input: borrowing Input,
        baseKey: borrowing PersistedWindowRestoreBaseKey,
        title: borrowing String?
    ) -> (index: Int, isIdentityMatch: Bool)? {
        let token = input.token
        let span = input.catalog.entries.span
        var hasHardMatch = false
        var match: Int?
        var matchCount = 0
        for index in span.indices
            where span[index].identity?.pid == token.pid
            && span[index].identity?.windowId == token.windowId
            && span[index].identity?.bundleId == baseKey.bundleId
        {
            hasHardMatch = true
            guard !input.consumedEntries.contains(PersistedWindowRestoreConsumptionKey(entry: span[index])) else {
                continue
            }
            match = index
            matchCount += 1
        }
        if !hasHardMatch {
            for index in span.indices
                where span[index].key.baseKey == baseKey
                && (span[index].key.title == nil || span[index].key.title == title)
            {
                let key = PersistedWindowRestoreConsumptionKey(entry: span[index])
                guard !input.consumedEntries.contains(key), !input.supersededEntries.contains(key) else { continue }
                match = index
                matchCount += 1
            }
        }
        guard matchCount == 1, let match else { return nil }
        return (match, hasHardMatch)
    }

    private static func firstSightingMatch(
        _ input: borrowing Input,
        baseKey: borrowing PersistedWindowRestoreBaseKey,
        title: borrowing String?,
        departures: borrowing [PersistedWindowRestoreEntry],
        hasBlockingSibling: (PersistedWindowRestoreBaseKey, Bool) -> Bool
    ) -> (PersistedWindowRestoreEntry, PersistedRestoreClaimSource)? {
        let bootEntries = input.catalog.entries.span
        let bootCount = bootEntries.count
        var titleMatch: Int?
        var titleMatchCount = 0
        var unreservedMatch: Int?
        var unreservedCount = 0

        func consider(_ entry: borrowing PersistedWindowRestoreEntry, at index: Int) {
            guard entry.key.baseKey == baseKey, entry.identity?.pid != input.token.pid else { return }
            let key = PersistedWindowRestoreConsumptionKey(entry: entry)
            if index < bootCount {
                guard !input.consumedEntries.contains(key), !input.supersededEntries.contains(key) else { return }
            }
            if entry.key.title != nil, entry.key.title == title {
                titleMatch = index
                titleMatchCount += 1
            }
            if !input.titleReservedEntries.contains(key) {
                unreservedMatch = index
                unreservedCount += 1
            }
        }

        for index in bootEntries.indices {
            consider(bootEntries[index], at: index)
        }
        let departedEntries = departures.span
        for index in departedEntries.indices {
            consider(departedEntries[index], at: bootCount + index)
        }
        let uniqueTitle = titleMatchCount == 1 ? titleMatch : nil
        guard let index = uniqueTitle ?? (unreservedCount == 1 ? unreservedMatch : nil),
              !hasBlockingSibling(baseKey, uniqueTitle == nil)
        else { return nil }
        return index < bootCount
            ? (input.catalog.entries[index], .boot(index: index))
            : (departures[index - bootCount], .departure)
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
