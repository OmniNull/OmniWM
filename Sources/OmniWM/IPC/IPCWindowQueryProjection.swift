// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

@MainActor
struct IPCWindowQueryProjection {
    private struct Match {
        let entry: WindowState
        let isFullscreen: Bool
        let isVisible: Bool?
        let isAppHidden: Bool?
        let columnIndex: Int?
        let focusRank: Int?

        var boundsId: UInt32? {
            switch entry.target {
            case let .external(reference): UInt32(reference.windowId)
            case .steamUpdater: UInt32(entry.windowId)
            case .hosted: nil
            }
        }
    }

    private let controller: WMController
    private let sessionToken: String
    private let selectors: IPCQuerySelectors
    private let fields: Set<String>?
    private let sort: IPCQuerySort?
    private let focusedToken: WindowToken?
    private let windowBoundsProvider: ([UInt32]) -> [UInt32: CGRect]
    private let windowOrderedInProvider: (UInt32) -> Bool?

    init(
        controller: WMController,
        sessionToken: String,
        request: IPCQueryRequest,
        windowOrderedInProvider: @escaping (UInt32) -> Bool?,
        windowBoundsProvider: @escaping ([UInt32]) -> [UInt32: CGRect] = { SkyLight.shared.getWindowBounds($0) }
    ) {
        self.controller = controller
        self.sessionToken = sessionToken
        selectors = request.selectors
        fields = IPCQuerySelection.requestedFieldSet(from: request)
        sort = request.sort
        focusedToken = controller.workspaceManager.nativeManagedFocusToken
        self.windowOrderedInProvider = windowOrderedInProvider
        self.windowBoundsProvider = windowBoundsProvider
    }

    func result() -> IPCWindowsQueryResult {
        let matches = matchingWindows()
        let includesFrame = IPCQuerySelection.include("frame", in: fields)
        let ids = includesFrame ? matches.compactMap(\.boundsId) : []
        let bounds = ids.isEmpty ? [:] : windowBoundsProvider(ids)
        let windows = matches.map { match in
            windowSnapshot(match, frame: includesFrame ? windowFrame(match, bounds: bounds) : nil)
        }
        return IPCWindowsQueryResult(windows: windows)
    }

    private func matchingWindows() -> [Match] {
        let includesColumnIndex = IPCQuerySelection.include("column-index", in: fields)
        let includesFocusRank = IPCQuerySelection.include("focus-rank", in: fields)
        let includesVisibility = IPCQuerySelection.include("is-visible", in: fields)
        let includesAppHidden = IPCQuerySelection.include("is-app-hidden", in: fields)
        let needsVisibility = selectors.visible == true || includesVisibility
        let visibleWorkspaceIds = needsVisibility ? controller.workspaceManager.visibleWorkspaceIds() : []
        var focusRanks: [WindowToken: Int] = [:]
        if includesFocusRank || sort == .mru {
            controller.workspaceManager.indexWindowFocusRanks(into: &focusRanks)
        }
        let matches = IPCQuerySelection.orderedWorkspaces(controller: controller).flatMap { workspace in
            let topology = controller.workspaceManager.layoutTopology(for: workspace.id)
            let workspaceShown = needsVisibility && visibleWorkspaceIds.contains(workspace.id)
            let columnIndexByToken = includesColumnIndex
                ? controller.niriLayoutHandler.columnSummary(for: workspace.id)?.columnIndexByToken
                : nil
            return WorkspaceEntryOrdering.orderedEntries(
                controller.workspaceManager.entries(in: workspace.id),
                topology: topology
            )
            .compactMap { entry -> Match? in
                guard matchesNonVisibilitySelectors(entry) else { return nil }
                let isAppHidden = (needsVisibility || includesAppHidden)
                    && controller.workspaceManager.isAppHidden(pid: entry.pid)
                let isVisible = needsVisibility
                    && entry.isModelVisible(workspaceShown: workspaceShown, appHidden: isAppHidden)
                    && (windowOrderedInProvider(UInt32(entry.windowId)) ?? true)
                guard selectors.visible != true || isVisible else { return nil }
                return Match(
                    entry: entry,
                    isFullscreen: topology.isFullscreen(entry.token),
                    isVisible: includesVisibility ? isVisible : nil,
                    isAppHidden: includesAppHidden ? isAppHidden : nil,
                    columnIndex: columnIndexByToken?[entry.token],
                    focusRank: focusRanks[entry.token]
                )
            }
        }

        guard sort == .mru else { return matches }
        return matches.sorted { ($0.focusRank ?? .max) < ($1.focusRank ?? .max) }
    }

    private func windowSnapshot(_ match: Match, frame: CGRect?) -> IPCWindowQuerySnapshot {
        let entry = match.entry
        let manager = controller.workspaceManager
        let hosted = entry.target.hostedMetadata
        let scratchpadIndex = manager.scratchpadIndex(for: entry.token)

        return IPCWindowQuerySnapshot(
            id: IPCQuerySelection.include("id", in: fields) ? IPCWindowOpaqueID.encode(
                token: entry.token,
                sessionToken: sessionToken
            ) : nil,
            pid: IPCQuerySelection.include("pid", in: fields) ? entry.pid : nil,
            windowId: IPCQuerySelection.include("window-id", in: fields) ? entry.windowId : nil,
            workspace: IPCQuerySelection.include("workspace", in: fields)
                ? manager.descriptor(for: entry.workspaceId).map { IPCWorkspaceRef(
                    descriptor: $0, settings: controller.settings
                ) } : nil,
            display: IPCQuerySelection.include("display", in: fields)
                ? manager.monitor(for: entry.workspaceId).map(IPCDisplayRef.init(monitor:)) : nil,
            app: IPCQuerySelection.include("app", in: fields)
                ? hosted.map { IPCAppRef(name: $0.title, bundleId: $0.appId) }
                ?? IPCAppRef(appInfo: controller.appInfoCache.info(for: entry.pid)) : nil,
            title: IPCQuerySelection.include("title", in: fields) ? hosted?.title ?? AXWindowService
                .titlePreferFast(windowId: UInt32(entry.windowId)) : nil,
            frame: frame.map(IPCRect.init),
            mode: IPCQuerySelection.include("mode", in: fields) ? IPCWindowMode(mode: entry.mode) : nil,
            layoutReason: IPCQuerySelection
                .include("layout-reason", in: fields) ? IPCLayoutReason(reason: entry.layoutReason) : nil,
            manualOverride: IPCQuerySelection.include("manual-override", in: fields)
                ? manager.manualLayoutOverride(for: entry.token)
                .map(IPCManualWindowOverride.init(override:))
                : nil,
            isFocused: IPCQuerySelection.include("is-focused", in: fields) ? (entry.token == focusedToken) : nil,
            isFullscreen: IPCQuerySelection.include("is-fullscreen", in: fields) ? match.isFullscreen : nil,
            isVisible: match.isVisible,
            isAppHidden: match.isAppHidden,
            isScratchpad: IPCQuerySelection.include("is-scratchpad", in: fields) ? scratchpadIndex != nil : nil,
            scratchpadIndex: IPCQuerySelection.include("scratchpad-index", in: fields) ? scratchpadIndex?
                .rawValue : nil,
            hiddenReason: IPCQuerySelection.include("hidden-reason", in: fields) ? manager
                .hiddenState(for: entry.token).map { hiddenState in
                    IPCHiddenReason(
                        hiddenState: hiddenState,
                        isInactiveTabMember: hiddenState.offscreenSide != nil
                            && manager.isInactiveTabMember(entry.token, in: entry.workspaceId)
                    )
                } : nil,
            columnIndex: match.columnIndex,
            focusRank: IPCQuerySelection.include("focus-rank", in: fields) ? match.focusRank : nil
        )
    }

    private func windowFrame(_ match: Match, bounds: [UInt32: CGRect]) -> CGRect? {
        guard let id = match.boundsId else { return controller.shellAppWindowManager.frame(for: match.entry.token) }
        if let frame = bounds[id] { return ScreenCoordinateSpace.toAppKit(rect: frame) }
        return match.entry.target == .steamUpdater ? match.entry.observedState.frame : nil
    }

    private func matchesNonVisibilitySelectors(_ entry: WindowState) -> Bool {
        if let windowSelector = selectors.window {
            switch IPCWindowOpaqueID.validate(windowSelector, expectingSessionToken: sessionToken) {
            case let .valid(pid, windowId):
                guard entry.pid == pid, entry.windowId == windowId else { return false }
            case .stale,
                 .invalid:
                return false
            }
        }

        if let workspaceSelector = selectors.workspace,
           !IPCQuerySelection.matchesWorkspaceSelector(
               workspaceId: entry.workspaceId,
               candidate: workspaceSelector,
               controller: controller
           )
        {
            return false
        }

        if let displaySelector = selectors.display,
           !IPCQuerySelection.matchesDisplaySelector(
               monitor: controller.workspaceManager.monitor(for: entry.workspaceId),
               candidate: displaySelector
           )
        {
            return false
        }

        if selectors.focused == true, entry.token != focusedToken {
            return false
        }

        if selectors.floating == true, entry.mode != .floating {
            return false
        }

        if selectors.scratchpad == true, !controller.workspaceManager.isScratchpadToken(entry.token) {
            return false
        }

        return matchesApplication(for: entry)
    }

    private func matchesApplication(for entry: WindowState) -> Bool {
        if let appSelector = selectors.app {
            let appName = entry.target.hostedMetadata?.title ?? controller.appInfoCache.info(for: entry.pid)?.name
            guard appName?.localizedCaseInsensitiveCompare(appSelector) == .orderedSame else { return false }
        }

        if let bundleIdSelector = selectors.bundleId {
            let bundleId = entry.target.hostedMetadata?.appId ?? controller.appInfoCache.info(for: entry.pid)?.bundleId
            guard bundleId?.localizedCaseInsensitiveCompare(bundleIdSelector) == .orderedSame else { return false }
        }

        return true
    }
}
