// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension WMController {
    func statusBarWorkspacePills() -> [StatusBarWorkspacePill] {
        let options = settings.statusBar
        guard options.pillStyle, let focusedMonitor = monitorForInteraction() else { return [] }
        func pill(for monitor: Monitor) -> StatusBarWorkspacePill? {
            guard let workspace = workspaceManager.activeWorkspace(on: monitor.id) else { return nil }
            return StatusBarWorkspacePill(
                label: options.useWorkspaceId ? workspace.name : settings.workspaces.displayName(for: workspace.name),
                isFocused: monitor.id == focusedMonitor.id,
                badges: options.showStateBadges ? statusBarWorkspaceBadges(for: workspace.id, on: monitor) : []
            )
        }
        if options.showAllMonitors { return workspaceManager.monitors.compactMap { pill(for: $0) } }
        guard let focused = pill(for: focusedMonitor) else { return [] }
        return [focused]
    }

    private func statusBarWorkspaceBadges(
        for workspaceId: WorkspaceDescriptor.ID, on monitor: Monitor
    ) -> [StatusBarWorkspacePill.Badge] {
        let layout = workspaceManager.activeLayoutKind(for: workspaceId)
        let isNativeFullscreen = workspaceManager.spaceTopology.isDisplayShowingFullscreenSpace(on: monitor) == true
        let isDwindleFullscreen = layout == .dwindle && dwindleEngine?.visibleTiles(in: workspaceId).fullscreen == true
        var badges: [StatusBarWorkspacePill.Badge] = []
        if isNativeFullscreen || isDwindleFullscreen { badges.append(.fullscreen) }
        if layout == .niri, let engine = niriEngine {
            appendNiriBadges(to: &badges, for: workspaceId, on: monitor, engine: engine)
        }
        if layout == .dwindle { badges.append(.dwindle) }
        if workspaceManager.windowQueries.firstToken(
            in: workspaceId, mode: .floating, where: workspaceManager.isFloatingWindowDisplayable
        ) != nil {
            badges.append(.floating)
        }
        return badges
    }

    private func appendNiriBadges(
        to badges: inout [StatusBarWorkspacePill.Badge],
        for workspaceId: WorkspaceDescriptor.ID, on monitor: Monitor, engine: NiriLayoutEngine
    ) {
        let columns = engine.projectedColumns(in: workspaceId)
        let state = workspaceManager.niriViewportState(for: workspaceId)
        let geometry = columnSizingGeometry(on: monitor)
        let viewport = engine.viewportRelations(of: columns, in: workspaceId, state: state, geometry: geometry)
        var before = 0
        var after = 0
        var fullscreen: Int?
        var tabbed = false
        for index in columns.indices {
            if columns[index].column.isTabbed { tabbed = true }
            switch viewport[index] {
            case .before: before += 1
            case .after: after += 1
            case .intersecting:
                for window in columns[index].windows where window.isFullscreen
                    && engine.isProjectedFocusableWindow(window, in: workspaceId)
                {
                    if fullscreen == nil || window.id == state.selectedNodeId { fullscreen = index }
                }
            }
        }
        if let fullscreen {
            if badges.isEmpty { badges.append(.fullscreen) }
            before = fullscreen
            after = columns.count - fullscreen - 1
        }
        let vertical = geometry.orientation == .vertical
        if before > 0 { badges.append(.before(before, vertical: vertical)) }
        if after > 0 { badges.append(.after(after, vertical: vertical)) }
        if tabbed { badges.append(.tabbed) }
    }
}
