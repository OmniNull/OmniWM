// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension WMController {
    func statusBarWorkspacePills() -> [StatusBarWorkspacePill] {
        let options = settings.statusBar
        guard options.pillStyle, let focusedMonitor = monitorForInteraction() else { return [] }
        let monitors = options.showAllMonitors ? workspaceManager.monitors : [focusedMonitor]
        return monitors.compactMap { monitor in
            guard let workspace = workspaceManager.activeWorkspace(on: monitor.id) else { return nil }
            return StatusBarWorkspacePill(
                label: options.useWorkspaceId ? workspace.name : settings.workspaces.displayName(for: workspace.name),
                isFocused: monitor.id == focusedMonitor.id,
                badges: options.showStateBadges ? statusBarWorkspaceBadges(for: workspace.id, on: monitor) : []
            )
        }
    }

    private func statusBarWorkspaceBadges(
        for workspaceId: WorkspaceDescriptor.ID, on monitor: Monitor
    ) -> [StatusBarWorkspacePill.Badge] {
        let layout = workspaceManager.activeLayoutKind(for: workspaceId)
        let columns = layout == .niri ? niriLayoutHandler.columnSummary(for: workspaceId) : nil
        let isNativeFullscreen = workspaceManager.spaceTopology.isDisplayShowingFullscreenSpace(on: monitor) == true
        let isDwindleFullscreen = layout == .dwindle && dwindleEngine?.visibleTiles(in: workspaceId).fullscreen == true
        let fullscreenColumn = statusBarFullscreenColumn(in: workspaceId, columns: columns)

        var badges: [StatusBarWorkspacePill.Badge] = []
        if isNativeFullscreen || isDwindleFullscreen || fullscreenColumn != nil { badges.append(.fullscreen) }
        if let viewport = columns?.viewport {
            let vertical = settings.monitors.effectiveOrientation(for: monitor) == .vertical
            let before = fullscreenColumn.map { $0 - 1 } ?? viewport.count(where: { $0 == .before })
            let after = fullscreenColumn.map { viewport.count - $0 } ?? viewport.count(where: { $0 == .after })
            if before > 0 { badges.append(.before(before, vertical: vertical)) }
            if after > 0 { badges.append(.after(after, vertical: vertical)) }
        }
        if columns?.displayModes?.contains(.tabbed) == true { badges.append(.tabbed) }
        if layout == .dwindle { badges.append(.dwindle) }
        if workspaceManager.floatingEntries(in: workspaceId)
            .contains(where: workspaceManager.isFloatingWindowDisplayable)
        {
            badges.append(.floating)
        }
        return badges
    }

    private func statusBarFullscreenColumn(
        in workspaceId: WorkspaceDescriptor.ID,
        columns: NiriColumnSummary?
    ) -> Int? {
        guard let columns, let viewport = columns.viewport, let engine = niriEngine else { return nil }
        let selection = workspaceManager.niriViewportState(for: workspaceId).selectedNodeId
        var first: Int?
        for (token, index) in columns.columnIndexByToken {
            guard viewport[index - 1] == .intersecting,
                  let window = engine.findNode(for: token, in: workspaceId), window.isFullscreen,
                  engine.isProjectedFocusableWindow(window, in: workspaceId)
            else { continue }
            if window.id == selection { return index }
            first = min(first ?? index, index)
        }
        return first
    }
}
