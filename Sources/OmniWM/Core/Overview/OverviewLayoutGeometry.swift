// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct OverviewLineMemory: Equatable {
    struct Starts: Equatable {
        var workspaces: Set<WorkspaceDescriptor.ID> = []
        var newWorkspace = false
        var emptyRows = OverviewArrangement.Space.maximumEmptyRows
    }

    var starts = Starts()
    var isOpen = false
}

struct OverviewBlockPlacement: Equatable {
    let block: CGRect
    let content: CGRect
    let visible: CGRect
    let scale: CGFloat
    var gap: CGFloat = 0
}

@MainActor
struct OverviewLayoutGeometry {
    struct Blocks {
        let frames: [CGRect]
        let scales: [CGFloat]
        let contentFrame: CGRect
        let starts: Set<Int>
        let emptyRows: Int
    }

    private static let shareOfSpareHeightAbove: CGFloat = 0.5
    private static let widestTile: CGFloat = 1.8

    let screenFrame: CGRect
    let metrics: OverviewMetrics
    let area: CGRect
    let searchBarFrame: CGRect
    let zoom: CGFloat
    let axis: OverviewAxis

    init(
        screenFrame: CGRect,
        zoom: CGFloat,
        orientation: Monitor.Orientation = .horizontal,
        topSafeAreaInset: CGFloat = 0
    ) {
        self.screenFrame = screenFrame
        self.zoom = zoom
        axis = OverviewAxis(orientation)
        metrics = OverviewMetrics(displaySize: screenFrame.size)
        area = metrics.area(in: screenFrame, topInset: topSafeAreaInset)
        searchBarFrame = metrics.searchBarFrame(in: screenFrame, topInset: topSafeAreaInset)
    }

    func extent(of columns: [CGRect], workingFrame: CGRect) -> CGRect {
        let working = workingFrame.isEmpty ? screenFrame : workingFrame
        var lower = axis.minimum(screenFrame)
        var upper = axis.maximum(screenFrame)
        for column in columns {
            lower = min(lower, axis.minimum(column) - (axis.minimum(working) - axis.minimum(screenFrame)))
            upper = max(upper, axis.maximum(column) + (axis.maximum(screenFrame) - axis.maximum(working)))
        }
        return axis.frame(start: lower, span: upper - lower, across: working)
    }

    func blocks(
        for spans: [CGFloat],
        unitBreadth: CGFloat,
        keeping starts: Set<Int>,
        whileOpen: Bool,
        emptyRows: Int = OverviewArrangement.Space.maximumEmptyRows
    ) -> Blocks {
        var space = metrics.space(
            in: area, orientation: axis.orientation, unitBreadth: unitBreadth, emptyRows: emptyRows
        )
        var arrangement = OverviewArrangement.fitting(spans, in: space, keeping: starts, whileOpen: whileOpen)
        while space.emptyRows > 1, !hasRoomForEmpties(arrangement, spans: spans, in: space) {
            space.emptyRows -= 1
            arrangement = OverviewArrangement.fitting(spans, in: space, keeping: starts, whileOpen: whileOpen)
        }
        return blocks(for: spans, arrangement: arrangement, space: space)
    }

    private func blocks(
        for spans: [CGFloat], arrangement: OverviewArrangement, space: OverviewArrangement.Space
    ) -> Blocks {
        var longest: CGFloat = 0
        var widestWindows: CGFloat = 0
        for (line, scale) in zip(arrangement.lines, arrangement.scales) {
            let length = lengths(of: line, spans: spans, scale: scale, space: space)
            longest = max(longest, length.zoomed)
            widestWindows = max(widestWindows, length.occupied)
        }
        var flow: [CGRect] = []
        var scales: [CGFloat] = []
        flow.reserveCapacity(spans.count)
        scales.reserveCapacity(spans.count)
        var across: CGFloat = 0
        for (line, fitted) in zip(arrangement.lines, arrangement.scales) {
            let scale = fitted * zoom
            let breadth = space.unitBreadth * scale + space.linePadding
            let length = lengths(of: line, spans: spans, scale: fitted, space: space)
            var along: CGFloat = 0
            var index = line.lowerBound
            while index < line.upperBound {
                let empties = Self.empties(from: index, in: line, spans: spans)
                let last = empties > 0 && index == length.lastGroup
                let width = empties > 0 ? space.emptyGroupLength(empties) : spans[index] * scale + space.occupiedPadding
                let group = CGRect(
                    x: along, y: across, width: width + (last ? longest - length.zoomed : 0), height: breadth
                )
                if empties == 0 {
                    flow.append(group)
                } else {
                    let fit = CGSize(
                        width: width + (last ? max(0, widestWindows + space.occupiedPadding - length.fitted) : 0),
                        height: space.unitBreadth * fitted + space.linePadding
                    )
                    appendTiles(empties, in: group, fitted: fit, space: space, to: &flow)
                }
                along = group.maxX + space.gap
                index += max(1, empties)
            }
            while scales.count < flow.count { scales.append(scale) }
            across += breadth + space.gap
        }
        let content = contentFrame(length: longest, breadth: max(0, across - space.gap))
        for index in flow.indices { flow[index] = placed(flow[index], in: content) }
        return Blocks(
            frames: flow, scales: scales, contentFrame: content, starts: arrangement.starts, emptyRows: space.emptyRows
        )
    }

    private static func empties(from index: Int, in line: Range<Int>, spans: [CGFloat]) -> Int {
        var end = index
        while end < line.upperBound, spans[end] == 0 { end += 1 }
        return end - index
    }

    private struct Lengths {
        let occupied: CGFloat
        let fitted: CGFloat
        let zoomed: CGFloat
        let lastGroup: Int
    }

    private func lengths(
        of line: Range<Int>, spans: [CGFloat], scale: CGFloat, space: OverviewArrangement.Space
    ) -> Lengths {
        var fixed = -space.gap
        var occupied: CGFloat = 0
        var last = line.lowerBound
        var index = line.lowerBound
        while index < line.upperBound {
            let empties = Self.empties(from: index, in: line, spans: spans)
            if empties > 0 { last = index }
            fixed += (empties > 0 ? space.emptyGroupLength(empties) : space.occupiedPadding) + space.gap
            occupied += spans[index] * scale
            index += max(1, empties)
        }
        return Lengths(occupied: occupied, fitted: fixed + occupied, zoomed: fixed + occupied * zoom, lastGroup: last)
    }

    private func hasRoomForEmpties(
        _ arrangement: OverviewArrangement, spans: [CGFloat], in space: OverviewArrangement.Space
    ) -> Bool {
        for (line, scale) in zip(arrangement.lines, arrangement.scales) {
            let breadth = space.unitBreadth * scale + space.linePadding
            var index = line.lowerBound
            while index < line.upperBound {
                let empties = Self.empties(from: index, in: line, spans: spans)
                let rows = CGFloat(min(empties, space.emptyRows))
                if rows > 1, (breadth - (rows - 1) * space.gap) / rows < metrics.smallestEmptyBreadth { return false }
                index += max(1, empties)
            }
        }
        return true
    }

    private func appendTiles(
        _ count: Int, in group: CGRect, fitted: CGSize, space: OverviewArrangement.Space, to flow: inout [CGRect]
    ) {
        var columns = space.emptyColumns(count)
        while columns < count, fitted.width >= CGFloat(columns + 1) * (space.emptyLength + space.gap) - space.gap,
              fitted.width / CGFloat(columns)
              > Self.widestTile * fitted.height / CGFloat((count + columns - 1) / columns) { columns += 1 }
        let rows = (count + columns - 1) / columns
        let height = (group.height - CGFloat(rows - 1) * space.gap) / CGFloat(rows)
        for index in 0 ..< count {
            let row = index / columns
            let inRow = CGFloat(min(columns, count - row * columns))
            let width = (group.width - (inRow - 1) * space.gap) / inRow
            flow.append(CGRect(
                x: group.minX + CGFloat(index % columns) * (width + space.gap),
                y: group.minY + CGFloat(row) * (height + space.gap), width: width, height: height
            ))
        }
    }

    private func contentFrame(length: CGFloat, breadth: CGFloat) -> CGRect {
        let size = axis.orientation == .horizontal
            ? CGSize(width: length, height: breadth) : CGSize(width: breadth, height: length)
        let left = size.width <= area.width ? area.midX - size.width / 2 : area.minX
        let spare = max(0, area.height - size.height)
        let top = area.maxY - spare * Self.shareOfSpareHeightAbove
        return CGRect(x: left, y: top - size.height, width: size.width, height: size.height)
    }

    private func placed(_ flow: CGRect, in content: CGRect) -> CGRect {
        axis.orientation == .horizontal
            ? CGRect(
                x: content.minX + flow.minX, y: content.maxY - flow.maxY,
                width: flow.width, height: flow.height
            )
            : CGRect(
                x: content.minX + flow.minY, y: content.maxY - flow.maxX,
                width: flow.height, height: flow.width
            )
    }

    func placement(in block: CGRect, extent: CGRect, scale: CGFloat, gap: CGFloat = 0) -> OverviewBlockPlacement {
        let content = contentFrame(in: block)
        return OverviewBlockPlacement(
            block: block,
            content: content,
            visible: CGRect(
                x: content.minX + (screenFrame.minX - extent.minX) * scale,
                y: content.minY + (screenFrame.minY - extent.minY) * scale,
                width: screenFrame.width * scale,
                height: screenFrame.height * scale
            ),
            scale: scale,
            gap: gap
        )
    }

    func emptyPlacement(in block: CGRect) -> OverviewBlockPlacement {
        let content = block.insetBy(dx: metrics.padding / 2, dy: metrics.padding / 2)
        let visible = OverviewRenderGeometry.aspectFitRect(contentSize: screenFrame.size, in: content)
        return OverviewBlockPlacement(
            block: block, content: content, visible: visible,
            scale: screenFrame.width > 0 ? visible.width / screenFrame.width : 1
        )
    }

    private func contentFrame(in block: CGRect) -> CGRect {
        CGRect(
            x: block.minX + metrics.padding,
            y: block.minY + metrics.padding,
            width: max(1, block.width - metrics.padding * 2),
            height: max(1, block.height - metrics.header - metrics.padding)
        )
    }

    func project(_ frame: CGRect, into placement: OverviewBlockPlacement) -> CGRect {
        CGRect(
            x: placement.visible.minX + (frame.minX - screenFrame.minX) * placement.scale,
            y: placement.visible.minY + (frame.minY - screenFrame.minY) * placement.scale,
            width: max(frame.width * placement.scale, 1),
            height: max(frame.height * placement.scale, 1)
        )
    }

    func card(_ frame: CGRect, into placement: OverviewBlockPlacement) -> CGRect {
        let gap = placement.gap
        let cell = project(frame.insetBy(dx: -gap / 2, dy: -gap / 2), into: placement)
        let content = placement.content
        guard cell.intersects(content) else { return cell }
        let reach = gap * placement.scale + 1
        let left = cell.minX <= content.minX + reach ? content.minX : cell.minX
        let right = cell.maxX >= content.maxX - reach ? content.maxX : cell.maxX
        let bottom = cell.minY <= content.minY + reach ? content.minY : cell.minY
        let top = cell.maxY >= content.maxY - reach ? content.maxY : cell.maxY
        let inset = min(metrics.spacing / 2, (right - left) / 8, (top - bottom) / 8)
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom).insetBy(dx: inset, dy: inset)
    }

    func makeSection(
        _ workspace: OverviewWorkspaceLayoutItem,
        windows: [OverviewWindowItem],
        placement: OverviewBlockPlacement
    ) -> OverviewWorkspaceSection {
        OverviewWorkspaceSection(
            workspaceId: workspace.id,
            number: workspace.number,
            name: workspace.name,
            tint: workspace.tint,
            windows: windows,
            sectionFrame: placement.block,
            labelFrame: CGRect(
                x: placement.block.minX, y: placement.block.maxY - metrics.header,
                width: placement.block.width, height: metrics.header
            ),
            contentFrame: placement.content,
            isActive: workspace.isActive,
            displayId: workspace.displayId,
            viewportFrame: screenFrame,
            visibleFrame: placement.visible,
            orientation: axis.orientation
        )
    }

    func makeWindowItem(
        handle: WindowHandle,
        windowData: OverviewWindowLayoutData,
        preview: CGRect,
        scale: CGFloat,
        searchQuery: String
    ) -> OverviewWindowItem {
        let matchesSearch = searchQuery.isEmpty ||
            windowData.title.localizedCaseInsensitiveContains(searchQuery) ||
            windowData.appName.localizedCaseInsensitiveContains(searchQuery)
        var item = OverviewWindowItem(
            handle: handle,
            windowId: windowData.token.windowId,
            workspaceId: windowData.workspaceId,
            title: windowData.title,
            appName: windowData.appName,
            appIcon: windowData.appIcon,
            originalFrame: windowData.frame,
            overviewFrame: preview,
            matchesSearch: matchesSearch
        )
        item.isNativeFullscreen = windowData.isNativeFullscreen
        item.contentScale = scale
        return item
    }

    func normalizedSourceFrame(_ frame: CGRect) -> CGRect {
        let standardized = frame.standardized
        return CGRect(
            x: standardized.minX,
            y: standardized.minY,
            width: max(standardized.width, 1),
            height: max(standardized.height, 1)
        )
    }
}
