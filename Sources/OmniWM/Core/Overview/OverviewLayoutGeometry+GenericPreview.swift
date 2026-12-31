// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

extension OverviewLayoutGeometry {
    func buildGenericWorkspaceSection(
        workspace: OverviewWorkspaceLayoutItem,
        windows: [(WindowHandle, OverviewWindowLayoutData)],
        dwindleGroups: [OverviewDwindleGroup],
        placement: OverviewBlockPlacement,
        searchQuery: String
    ) -> OverviewWorkspaceSection {
        let orderedWindows = windows.sorted { lhs, rhs in
            compareWindowsForPreview(lhs.1, rhs.1)
        }

        var windowItems: [OverviewWindowItem] = []
        windowItems.reserveCapacity(orderedWindows.count)
        let windowsByHandle = dwindleGroups.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: windows)
        let groupByHandle = Dictionary(uniqueKeysWithValues: dwindleGroups.enumerated().flatMap { index, group in
            group.windowHandles.map { ($0, index) }
        })
        var emittedGroups: Set<Int> = []

        for (handle, windowData) in orderedWindows {
            if let groupIndex = groupByHandle[handle] {
                guard emittedGroups.insert(groupIndex).inserted else { continue }
                let group = dwindleGroups[groupIndex]
                let members = group.windowHandles.compactMap { member -> OverviewWindowItem? in
                    guard let data = windowsByHandle[member] else { return nil }
                    return makeGenericWindowItem(
                        member, data: data, placement: placement, searchQuery: searchQuery
                    )
                }
                let displayed = members.first { !searchQuery.isEmpty && $0.matchesSearch }?.handle
                    ?? members.first { $0.handle == group.activeHandle }?.handle ?? members.first?.handle
                for var member in members {
                    member.isDisplayed = member.handle == displayed
                    windowItems.append(member)
                }
            } else {
                windowItems.append(makeGenericWindowItem(
                    handle, data: windowData, placement: placement, searchQuery: searchQuery
                ))
            }
        }

        return makeSection(workspace, windows: windowItems, placement: placement)
    }

    private func makeGenericWindowItem(
        _ handle: WindowHandle,
        data: OverviewWindowLayoutData,
        placement: OverviewBlockPlacement,
        searchQuery: String
    ) -> OverviewWindowItem {
        let frame = normalizedSourceFrame(data.floatingPreviewFrame ?? data.frame)
        var item = makeWindowItem(
            handle: handle, windowData: data,
            preview: data.isFloating ? project(frame, into: placement) : card(frame, into: placement),
            scale: placement.scale, searchQuery: searchQuery
        )
        item.isTiled = !data.isFloating
        return item
    }

    private func compareWindowsForPreview(
        _ lhs: OverviewWindowLayoutData,
        _ rhs: OverviewWindowLayoutData
    ) -> Bool {
        let lhsFrame = normalizedSourceFrame(lhs.floatingPreviewFrame ?? lhs.frame)
        let rhsFrame = normalizedSourceFrame(rhs.floatingPreviewFrame ?? rhs.frame)
        if abs(lhsFrame.maxY - rhsFrame.maxY) > 1 {
            return lhsFrame.maxY > rhsFrame.maxY
        }
        if abs(lhsFrame.minX - rhsFrame.minX) > 1 {
            return lhsFrame.minX < rhsFrame.minX
        }
        return lhs.title < rhs.title
    }
}
