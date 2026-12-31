// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension OverviewLayoutGeometry {
    struct NiriWorkspaceProjection {
        let section: OverviewWorkspaceSection
        let columns: [OverviewNiriColumn]
        let columnDropZones: [OverviewColumnDropZone]
    }

    static let columnEdgeShare: CGFloat = 0.24

    func buildNiriWorkspaceProjection(
        workspace: OverviewWorkspaceLayoutItem,
        snapshot: NiriOverviewWorkspaceSnapshot,
        windows: [(WindowHandle, OverviewWindowLayoutData)],
        placement: OverviewBlockPlacement,
        searchQuery: String
    ) -> NiriWorkspaceProjection {
        let windowsByToken = Dictionary(windows.map { ($0.1.token, $0) }, uniquingKeysWith: { first, _ in first })
        var items: [OverviewWindowItem] = []
        items.reserveCapacity(windows.count)
        var columns: [OverviewNiriColumn] = []
        columns.reserveCapacity(snapshot.columns.count)
        for column in snapshot.columns {
            let members = makeNiriColumnItems(
                column,
                windowsByToken: windowsByToken,
                placement: placement,
                searchQuery: searchQuery
            )
            items.append(contentsOf: members)
            guard !members.isEmpty else { continue }
            columns.append(OverviewNiriColumn(
                workspaceId: workspace.id,
                columnIndex: column.index,
                frame: column.stripFrame.map { card($0, into: placement) }
                    ?? members.reduce(CGRect.null) { $0.union($1.overviewFrame) },
                windowHandles: members.map(\.handle),
                isTabbed: column.isTabbed
            ))
        }
        if items.count < windows.count {
            let tiled = Set(snapshot.columns.lazy.flatMap(\.tiles).map(\.token))
            for (handle, data) in windows where !tiled.contains(data.token) {
                items.append(makeWindowItem(
                    handle: handle, windowData: data,
                    preview: project(normalizedSourceFrame(data.floatingPreviewFrame ?? data.frame), into: placement),
                    scale: placement.scale, searchQuery: searchQuery
                ))
            }
        }
        let section = makeSection(workspace, windows: items, placement: placement)
        return NiriWorkspaceProjection(
            section: section,
            columns: columns,
            columnDropZones: buildNiriColumnDropZones(section: section, columns: columns)
        )
    }

    private func makeNiriColumnItems(
        _ column: NiriOverviewColumnSnapshot,
        windowsByToken: [WindowToken: (WindowHandle, OverviewWindowLayoutData)],
        placement: OverviewBlockPlacement,
        searchQuery: String
    ) -> [OverviewWindowItem] {
        var members = column.tiles.compactMap { tile -> OverviewWindowItem? in
            guard let (handle, data) = windowsByToken[tile.token] else { return nil }
            var item = makeWindowItem(
                handle: handle, windowData: data, preview: card(tile.stripFrame ?? data.frame, into: placement),
                scale: placement.scale, searchQuery: searchQuery
            )
            item.isTiled = true
            item.isViewportAnchored = tile.isViewportAnchored
            return item
        }
        let displayed = members.first { !searchQuery.isEmpty && $0.matchesSearch }?.handle
            ?? column.activeToken.flatMap { windowsByToken[$0]?.0 } ?? members.first?.handle
        for index in members.indices {
            members[index].isDisplayed = !column.isTabbed || members[index].handle == displayed
        }
        return members
    }

    private func buildNiriColumnDropZones(
        section: OverviewWorkspaceSection,
        columns: [OverviewNiriColumn]
    ) -> [OverviewColumnDropZone] {
        guard let first = columns.first, let last = columns.last else { return [] }
        func reach(_ column: OverviewNiriColumn) -> CGFloat {
            axis.span(column.frame) * Self.columnEdgeShare
        }
        func zone(_ index: Int, from start: CGFloat, to end: CGFloat, line: CGFloat) -> OverviewColumnDropZone {
            OverviewColumnDropZone(
                workspaceId: section.workspaceId,
                insertIndex: index,
                frame: axis.frame(start: start, span: max(0, end - start), across: section.contentFrame),
                line: line
            )
        }
        let start = axis.minimum(section.contentFrame), end = axis.maximum(section.contentFrame)
        var zones: [OverviewColumnDropZone] = []
        zones.reserveCapacity(columns.count + 1)
        zones.append(zone(
            first.columnIndex, from: min(start, axis.minimum(first.frame)),
            to: axis.minimum(first.frame) + reach(first), line: (start + axis.minimum(first.frame)) / 2
        ))
        for (left, right) in zip(columns, columns.dropFirst()) {
            zones.append(zone(
                right.columnIndex, from: axis.maximum(left.frame) - reach(left),
                to: axis.minimum(right.frame) + reach(right),
                line: (axis.maximum(left.frame) + axis.minimum(right.frame)) / 2
            ))
        }
        let edge = axis.maximum(last.frame)
        zones.append(zone(
            last.columnIndex + 1, from: edge - reach(last), to: max(end, edge),
            line: min(edge + metrics.padding / 2, (edge + max(end, edge)) / 2)
        ))
        return zones
    }
}
