// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

@MainActor
struct IPCWorkspaceQueryProjection {
    private let controller: WMController
    private let selectors: IPCQuerySelectors
    private let fields: Set<String>?
    private let focusedWindowId: String?
    private let scratchpadCounts: [WorkspaceDescriptor.ID: Int]
    private let focusedWorkspaceId: WorkspaceDescriptor.ID?
    private let currentWorkspaceId: WorkspaceDescriptor.ID?
    private let visibleWorkspaceIds: Set<WorkspaceDescriptor.ID>

    init(controller: WMController, sessionToken: String, request: IPCQueryRequest) {
        self.controller = controller
        selectors = request.selectors
        fields = IPCQuerySelection.requestedFieldSet(from: request)
        let manager = controller.workspaceManager
        let needsFocusedId = IPCQuerySelection.include("focused-window-id", in: fields)
        let needsFocus = needsFocusedId || selectors.focused == true
            || IPCQuerySelection.include("is-focused", in: fields)
        let focusedToken = needsFocus ? manager.nativeManagedFocusToken : nil
        focusedWorkspaceId = focusedToken.flatMap { manager.workspace(for: $0) }
        focusedWindowId = needsFocusedId ? focusedToken.map {
            IPCWindowOpaqueID.encode(token: $0, sessionToken: sessionToken)
        } : nil
        let needsCurrent = selectors.current == true || IPCQuerySelection.include("is-current", in: fields)
        currentWorkspaceId = needsCurrent ? controller.interactionWorkspaceProjection().workspace?.id : nil
        let needsVisibility = selectors.visible == true || IPCQuerySelection.include("is-visible", in: fields)
        visibleWorkspaceIds = needsVisibility ? manager.visibleWorkspaceIds() : []
        var counts: [WorkspaceDescriptor.ID: Int] = [:]
        if IPCQuerySelection.include("window-counts", in: fields) {
            for members in manager.scratchpadState.membersBySlot.values {
                for token in members {
                    if let id = manager.workspace(for: token) { counts[id, default: 0] += 1 }
                }
            }
        }
        scratchpadCounts = counts
    }

    func result() -> IPCWorkspacesQueryResult {
        let workspaces = IPCQuerySelection.orderedWorkspaces(controller: controller)
            .filter { descriptor in
                matchesWorkspaceQuery(descriptor)
            }
            .map { descriptor in
                workspaceSnapshot(from: descriptor)
            }

        return IPCWorkspacesQueryResult(workspaces: workspaces)
    }

    private func windowCounts(in id: WorkspaceDescriptor.ID) -> IPCWorkspaceWindowCounts {
        let windows = controller.workspaceManager.windowQueries
        return IPCWorkspaceWindowCounts(
            total: windows.windowCount(in: id),
            tiled: windows.tokens(in: id, mode: .tiling).count,
            floating: windows.tokens(in: id, mode: .floating).count,
            scratchpad: scratchpadCounts[id, default: 0]
        )
    }

    private func workspaceSnapshot(from descriptor: WorkspaceDescriptor) -> IPCWorkspaceQuerySnapshot {
        IPCWorkspaceQuerySnapshot(
            id: IPCQuerySelection.include("id", in: fields) ? descriptor.id.uuidString : nil,
            rawName: IPCQuerySelection.include("raw-name", in: fields) ? descriptor.name : nil,
            displayName: IPCQuerySelection.include("display-name", in: fields) ? controller.settings
                .workspaces.displayName(for: descriptor.name) : nil,
            number: IPCQuerySelection.include("number", in: fields) ? WorkspaceIDPolicy
                .workspaceNumber(from: descriptor.name) : nil,
            layout: IPCQuerySelection.include("layout", in: fields) ?
                IPCWorkspaceLayout(layout: controller.settings.workspaces.layoutType(for: descriptor.name)) : nil,
            display: IPCQuerySelection.include("display", in: fields) ? controller.workspaceManager
                .monitor(for: descriptor.id).map(IPCDisplayRef.init(monitor:)) : nil,
            isFocused: IPCQuerySelection
                .include("is-focused", in: fields) ? (focusedWorkspaceId == descriptor.id) : nil,
            isVisible: IPCQuerySelection.include("is-visible", in: fields) ? visibleWorkspaceIds
                .contains(descriptor.id) : nil,
            isCurrent: IPCQuerySelection
                .include("is-current", in: fields) ? (currentWorkspaceId == descriptor.id) : nil,
            counts: IPCQuerySelection.include("window-counts", in: fields) ? windowCounts(in: descriptor.id) : nil,
            focusedWindowId: descriptor.id == focusedWorkspaceId ? focusedWindowId : nil,
            columns: columns(for: descriptor)
        )
    }

    private func columns(for descriptor: WorkspaceDescriptor) -> [IPCWorkspaceColumn]? {
        guard IPCQuerySelection.include("columns", in: fields),
              let summary = controller.niriLayoutHandler.columnSummary(for: descriptor.id),
              let viewport = summary.viewport
        else { return nil }
        return viewport.enumerated().map { item in
            let mode: IPCColumnDisplayMode
            if let displayModes = summary.displayModes, item.offset < displayModes.count {
                mode = IPCColumnDisplayMode(displayMode: displayModes[item.offset])
            } else {
                mode = .normal
            }
            return IPCWorkspaceColumn(
                index: item.offset + 1,
                mode: mode,
                viewport: IPCColumnViewport(relation: item.element)
            )
        }
    }

    private func matchesWorkspaceQuery(_ descriptor: WorkspaceDescriptor) -> Bool {
        if selectors.current == true, descriptor.id != currentWorkspaceId {
            return false
        }

        if selectors.visible == true, !visibleWorkspaceIds.contains(descriptor.id) {
            return false
        }

        if selectors.focused == true, descriptor.id != focusedWorkspaceId {
            return false
        }

        return IPCQuerySelection.matchesWorkspace(descriptor, selectors: selectors, controller: controller)
    }
}
