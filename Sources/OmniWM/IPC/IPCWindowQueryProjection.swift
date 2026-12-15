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
        var ids: [UInt32] = []
        if includesFrame {
            for match in matches {
                guard let id = match.boundsId else { continue }
                if ids.isEmpty { ids.reserveCapacity(matches.count) }
                ids.append(id)
            }
        }
        let bounds = ids.isEmpty ? [:] : windowBoundsProvider(ids)
        let windows = matches.map { match in
            windowSnapshot(match, frame: includesFrame ? windowFrame(match, bounds: bounds) : nil)
        }
        return IPCWindowsQueryResult(windows: windows)
    }

    private func matchingWindows() -> [Match] {
        let manager = controller.workspaceManager
        if selectors.window != nil || selectors.focused == true {
            guard let entry = selectedWindow(),
                  let workspace = manager.descriptor(for: entry.workspaceId)
            else { return [] }
            return matchingWindows(in: [workspace], only: [entry])
        }
        return matchingWindows(in: IPCQuerySelection.orderedWorkspaces(controller: controller))
    }

    private func selectedWindow() -> WindowState? {
        if let selector = selectors.window {
            guard case let .valid(pid, windowId) = IPCWindowOpaqueID.validate(
                selector, expectingSessionToken: sessionToken
            ) else { return nil }
            let token = WindowToken(pid: pid, windowId: windowId)
            guard selectors.focused != true || focusedToken == token else { return nil }
            return controller.workspaceManager.entry(for: token)
        }
        return focusedToken.flatMap { controller.workspaceManager.entry(for: $0) }
    }

    private func matchingWindows(in workspaces: [WorkspaceDescriptor], only selected: [WindowState] = []) -> [Match] {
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
        var matches: [Match] = []
        let includesFullscreen = IPCQuerySelection.include("is-fullscreen", in: fields)
        for workspace in workspaces {
            guard IPCQuerySelection.matchesWorkspace(workspace, selectors: selectors, controller: controller)
            else { continue }
            let workspaceShown = needsVisibility && visibleWorkspaceIds.contains(workspace.id)
            if selectors.visible == true, !workspaceShown { continue }
            let topology: LayoutTopology
            if !selected.isEmpty, !includesFullscreen {
                topology = LayoutTopology()
            } else {
                topology = controller.workspaceManager.layoutTopology(for: workspace.id)
            }
            let columnIndexByToken = includesColumnIndex ? columnIndices(in: workspace.id) : nil
            let entries = selected.isEmpty ? WorkspaceEntryOrdering.orderedEntries(
                controller.workspaceManager.entries(in: workspace.id),
                topology: topology
            ) : selected
            for entry in entries {
                guard matchesNonVisibilitySelectors(entry) else { continue }
                let isAppHidden = (needsVisibility || includesAppHidden)
                    && controller.workspaceManager.isAppHidden(pid: entry.pid)
                let isVisible = needsVisibility
                    && entry.isModelVisible(workspaceShown: workspaceShown, appHidden: isAppHidden)
                    && (windowOrderedInProvider(UInt32(entry.windowId)) ?? true)
                guard selectors.visible != true || isVisible else { continue }
                if matches.isEmpty { matches.reserveCapacity(entries.count) }
                matches.append(Match(
                    entry: entry,
                    isFullscreen: includesFullscreen && topology.isFullscreen(entry.token),
                    isVisible: includesVisibility ? isVisible : nil,
                    isAppHidden: includesAppHidden ? isAppHidden : nil,
                    columnIndex: columnIndexByToken?[entry.token],
                    focusRank: focusRanks[entry.token]
                ))
            }
        }
        if sort == .mru { matches.sort { ($0.focusRank ?? .max) < ($1.focusRank ?? .max) } }
        return matches
    }

    private func windowSnapshot(_ match: borrowing Match, frame: CGRect?) -> IPCWindowQuerySnapshot {
        let entry = match.entry
        let manager = controller.workspaceManager
        let hosted = entry.target.hostedMetadata
        let includesScratchpad = IPCQuerySelection.include("is-scratchpad", in: fields)
        let includesIndex = IPCQuerySelection.include("scratchpad-index", in: fields)
        let scratchpadIndex = includesScratchpad || includesIndex ? manager.scratchpadIndex(for: entry.token) : nil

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
            isScratchpad: includesScratchpad ? scratchpadIndex != nil : nil,
            scratchpadIndex: includesIndex ? scratchpadIndex?.rawValue : nil,
            hiddenReason: IPCQuerySelection.include("hidden-reason", in: fields) ? entry.hiddenState
                .map { hiddenState in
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

    private func windowFrame(_ match: borrowing Match, bounds: [UInt32: CGRect]) -> CGRect? {
        guard let id = match.boundsId else { return controller.shellAppWindowManager.frame(for: match.entry.token) }
        if let frame = bounds[id] { return ScreenCoordinateSpace.toAppKit(rect: frame) }
        return match.entry.target == .steamUpdater ? match.entry.observedState.frame : nil
    }

    private func columnIndices(in workspaceId: WorkspaceDescriptor.ID) -> [WindowToken: Int]? {
        guard let engine = controller.niriEngine,
              controller.workspaceManager.activeLayoutKind(for: workspaceId) == .niri
        else { return nil }
        return NiriColumnSummary.columnIndices(in: engine.projectedColumns(in: workspaceId))
    }

    private func matchesNonVisibilitySelectors(_ entry: borrowing WindowState) -> Bool {
        if selectors.floating == true, entry.mode != .floating {
            return false
        }

        if selectors.scratchpad == true, !controller.workspaceManager.isScratchpadToken(entry.token) {
            return false
        }

        return matchesApplication(for: entry)
    }

    private func matchesApplication(for entry: borrowing WindowState) -> Bool {
        let pid = entry.pid
        if let appSelector = selectors.app {
            let appName = entry.target.hostedMetadata?.title ?? controller.appInfoCache.info(for: pid)?.name
            guard appName?.localizedCaseInsensitiveCompare(appSelector) == .orderedSame else { return false }
        }

        if let bundleIdSelector = selectors.bundleId {
            let bundleId = entry.target.hostedMetadata?.appId ?? controller.appInfoCache.info(for: pid)?.bundleId
            guard bundleId?.localizedCaseInsensitiveCompare(bundleIdSelector) == .orderedSame else { return false }
        }

        return true
    }
}
