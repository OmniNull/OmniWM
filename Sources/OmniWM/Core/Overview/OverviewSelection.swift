// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum OverviewSelection: Equatable {
    case window(WindowHandle)
    case workspace(WorkspaceDescriptor.ID)
    case newWorkspace(Monitor.ID)

    var windowHandle: WindowHandle? {
        guard case let .window(handle) = self else { return nil }
        return handle
    }

    func frame(in layout: borrowing OverviewLayout) -> CGRect? {
        switch self {
        case let .window(handle):
            layout.window(for: handle)?.overviewFrame
        case let .workspace(id):
            layout.workspaceSections.first { $0.workspaceId == id && $0.isEmpty }?.sectionFrame
        case let .newWorkspace(id):
            layout.newWorkspaceTarget.flatMap { $0.monitorId == id ? $0.frame : nil }
        }
    }
}

extension OverviewNavigation {
    static func selections(in layout: borrowing OverviewLayout, searching: Bool) -> [OverviewSelection] {
        var selections: [OverviewSelection] = []
        _ = findSelection(in: layout, searching: searching) { selection in
            selections.append(selection)
            return false
        }
        return selections
    }

    static func firstSelection(in layout: borrowing OverviewLayout, searching: Bool) -> OverviewSelection? {
        findSelection(in: layout, searching: searching) { _ in true }
    }

    private static func findSelection(
        in layout: borrowing OverviewLayout,
        searching: Bool,
        where matches: (OverviewSelection) -> Bool
    ) -> OverviewSelection? {
        for section in layout.workspaceSections {
            if section.isEmpty, !searching {
                let selection = OverviewSelection.workspace(section.workspaceId)
                if matches(selection) { return selection }
            } else {
                for window in section.windows where window.matchesSearch {
                    let selection = OverviewSelection.window(window.handle)
                    if matches(selection) { return selection }
                }
            }
        }
        if !searching, let target = layout.newWorkspaceTarget {
            let selection = OverviewSelection.newWorkspace(target.monitorId)
            if matches(selection) { return selection }
        }
        return nil
    }

    static func cycledSelection(
        in layout: OverviewLayout,
        from current: OverviewSelection?,
        forward: Bool,
        searching: Bool
    ) -> OverviewSelection? {
        let candidates = selections(in: layout, searching: searching)
        guard !candidates.isEmpty else { return nil }
        guard let current, let index = candidates.firstIndex(of: current) else { return candidates.first }
        let nextIndex = index + (forward ? 1 : -1)
        return candidates.indices.contains(nextIndex) ? candidates[nextIndex] : current
    }

    static func nextSelection(
        in layout: OverviewLayout,
        from current: OverviewSelection?,
        direction: Direction,
        searching: Bool
    ) -> OverviewSelection? {
        let candidates = selections(in: layout, searching: searching)
        guard let current, candidates.contains(current), let frame = current.frame(in: layout) else {
            return candidates.first
        }
        if direction == .left || direction == .right {
            guard let handle = current.windowHandle else { return current }
            return findNextWindow(in: layout, from: handle, direction: direction).map(OverviewSelection.window)
        }
        return nearestSelection(in: layout, from: frame, movingUp: direction == .up, among: candidates) ?? current
    }
}
