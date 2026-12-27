// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
struct WorkspaceBarWindowProjector {
    private let workspaceManager: WorkspaceManager
    private let appInfoCache: AppInfoCache
    private let iconResolver: WorkspaceBarIconResolver

    init(
        workspaceManager: WorkspaceManager,
        appInfoCache: AppInfoCache,
        iconResolver: WorkspaceBarIconResolver
    ) {
        self.workspaceManager = workspaceManager
        self.appInfoCache = appInfoCache
        self.iconResolver = iconResolver
    }

    func isExcluded(
        _ entry: WindowState,
        options: WorkspaceBarProjectionOptions
    ) -> Bool {
        guard !options.excludedBundleIDs.isEmpty else { return false }
        return options.excludes(bundleId: bundleId(for: entry))
    }

    enum Grouping {
        case individual
        case byApp(keepsLayoutOrder: Bool)
    }

    func items(
        entries: [WindowState],
        order: [Int],
        grouping: Grouping,
        focusedToken: WindowToken?,
        hiddenAppPIDs: Set<pid_t>,
        columns: [Int: WorkspaceBarColumnMembership] = [:]
    ) -> [WorkspaceBarWindowItem] {
        let source = PillSource(
            projector: self, entries: entries, order: order,
            focusedToken: focusedToken, hiddenAppPIDs: hiddenAppPIDs, columns: columns
        )
        switch grouping {
        case let .byApp(keepsLayoutOrder):
            return createDedupedWindowItems(source, useLayoutOrder: keepsLayoutOrder)
        case .individual:
            return createIndividualWindowItems(source)
        }
    }

    private func createDedupedWindowItems(
        _ source: PillSource,
        useLayoutOrder: Bool
    ) -> [WorkspaceBarWindowItem] {
        var grouping = WorkspaceBarPillGrouping()
        grouping.group(count: source.order.count, deduplicating: true, source: source)
        let indexedItems = grouping.pills.compactMap { pill -> (Int, WorkspaceBarWindowItem)? in
            createDeduplicatedWindowItem(
                entries: source.entries,
                indices: grouping.members(of: pill).map { source.order[$0] },
                focusedToken: source.focusedToken,
                hiddenAppPIDs: source.hiddenAppPIDs,
                column: source.columns[source.order[pill.first]]
            ).map { (pill.position, $0) }
        }

        if useLayoutOrder {
            return indexedItems.map(\.1)
        }

        return indexedItems.sorted {
            WorkspaceBarPill.sortsBefore(
                .init(hidden: $0.1.isAppHidden, position: $0.0), named: $0.1.appName,
                .init(hidden: $1.1.isAppHidden, position: $1.0), named: $1.1.appName
            )
        }.map(\.1)
    }

    private struct PillSource: WorkspaceBarPillSource {
        let projector: WorkspaceBarWindowProjector
        let entries: [WindowState]
        let order: [Int]
        let focusedToken: WindowToken?
        let hiddenAppPIDs: Set<pid_t>
        let columns: [Int: WorkspaceBarColumnMembership]

        func key(of member: Int) -> WorkspaceBarAppKey {
            projector.appKey(for: entries[order[member]])
        }

        func isSameApp(_ member: Int, as first: Int) -> Bool {
            columns[order[member]] == nil && columns[order[first]] == nil
                && projector.isSameApp(entries[order[member]], as: entries[order[first]])
        }

        func isHidden(_ member: Int) -> Bool {
            hiddenAppPIDs.contains(entries[order[member]].pid)
        }

        func isFocused(_ member: Int) -> Bool {
            entries[order[member]].token == focusedToken
        }
    }

    private func createDeduplicatedWindowItem(
        entries: [WindowState],
        indices: [Int],
        focusedToken: WindowToken?,
        hiddenAppPIDs: Set<pid_t>,
        column: WorkspaceBarColumnMembership?
    ) -> WorkspaceBarWindowItem? {
        guard let firstIndex = indices.first,
              let firstHandle = workspaceManager.handle(for: entries[firstIndex].token)
        else {
            return nil
        }
        let appIndex = indices.first { appInfoCache.info(for: entries[$0].pid) != nil } ?? firstIndex
        let presentation = appInfoCache.presentation(for: entries[appIndex])
        let appName = presentation.name ?? "Unknown"
        let windowInfos = indices.compactMap { index -> WorkspaceBarWindowInfo? in
            let token = entries[index].token
            guard let handle = workspaceManager.handle(for: token) else { return nil }
            return WorkspaceBarWindowInfo(
                id: token,
                handle: handle,
                windowId: token.windowId,
                title: windowTitle(for: entries[index]) ?? appName,
                isFocused: token == focusedToken,
                isAppHidden: hiddenAppPIDs.contains(token.pid),
                isMinimized: entries[index].observedState.isMinimized
            )
        }

        return WorkspaceBarWindowItem(
            id: entries[firstIndex].token,
            handle: firstHandle,
            windowId: entries[firstIndex].windowId,
            appName: appName,
            bundleId: bundleId(for: entries[firstIndex]),
            icon: icon(
                for: entries[firstIndex],
                fallback: presentation.icon,
                processPid: entries[appIndex].pid
            ),
            isFocused: indices.contains { entries[$0].token == focusedToken },
            windowCount: windowInfos.count,
            hiddenWindowCount: windowInfos.count { $0.isAppHidden },
            allWindows: windowInfos,
            column: column
        )
    }

    private func createIndividualWindowItems(_ source: PillSource) -> [WorkspaceBarWindowItem] {
        source.order.compactMap { index -> WorkspaceBarWindowItem? in
            let entry = source.entries[index]
            let token = entry.token
            guard let handle = workspaceManager.handle(for: token) else { return nil }
            let presentation = appInfoCache.presentation(for: entry)
            let appName = presentation.name ?? "Unknown"
            let title = windowTitle(for: entry) ?? appName
            let focused = token == source.focusedToken
            let hidden = source.hiddenAppPIDs.contains(token.pid)

            return WorkspaceBarWindowItem(
                id: token,
                handle: handle,
                windowId: token.windowId,
                appName: appName,
                bundleId: bundleId(for: entry),
                icon: icon(
                    for: entry,
                    fallback: presentation.icon,
                    processPid: token.pid
                ),
                isFocused: focused,
                windowCount: 1,
                hiddenWindowCount: hidden ? 1 : 0,
                allWindows: [
                    WorkspaceBarWindowInfo(
                        id: token,
                        handle: handle,
                        windowId: token.windowId,
                        title: title,
                        isFocused: focused,
                        isAppHidden: hidden,
                        isMinimized: entry.observedState.isMinimized
                    )
                ],
                column: source.columns[index]
            )
        }
    }

    private func icon(
        for entry: WindowState,
        fallback: NSImage?,
        processPid: pid_t
    ) -> NSImage? {
        guard iconResolver.hasOverrides else { return fallback }
        if let bundleId = normalizedBundleId(entry.managedReplacementMetadata?.bundleId)
            ?? normalizedBundleId(appInfoCache.bundleId(for: processPid)),
           let override = iconResolver.image(for: bundleId)
        {
            return override
        }
        return fallback
    }

    private func appKey(for entry: WindowState) -> WorkspaceBarAppKey {
        if let hosted = entry.target.hostedMetadata { return .hosted(appId: hosted.appId) }
        return bundleId(for: entry).flatMap { WorkspaceBarAppKey.bundle($0) } ?? .process(entry.pid)
    }

    private func isSameApp(_ entry: WindowState, as first: WindowState) -> Bool {
        if let hosted = entry.target.hostedMetadata { return first.target.hostedMetadata?.appId == hosted.appId }
        if entry.pid == first.pid, entry.managedReplacementMetadata?.bundleId == nil,
           first.managedReplacementMetadata?.bundleId == nil
        {
            return true
        }
        guard let entryBundle = bundleId(for: entry), let firstBundle = bundleId(for: first) else { return true }
        return WorkspaceBarAppKey.sameBundle(entryBundle, firstBundle)
    }

    private func bundleId(
        for entry: WindowState
    ) -> String? {
        normalizedBundleId(entry.managedReplacementMetadata?.bundleId)
            ?? normalizedBundleId(appInfoCache.bundleId(for: entry.pid))
    }

    private func normalizedBundleId(_ bundleId: String?) -> String? {
        guard let trimmed = bundleId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }

    private func windowTitle(for entry: WindowState) -> String? {
        guard let title = entry.target.hostedMetadata?.title
            ?? AXWindowService.titlePreferFast(windowId: UInt32(entry.windowId)),
            !title.isEmpty
        else { return nil }
        return title
    }
}
