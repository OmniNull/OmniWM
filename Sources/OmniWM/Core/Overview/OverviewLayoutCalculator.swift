// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct OverviewWorkspaceLayoutItem {
    let id: WorkspaceDescriptor.ID
    var number = ""
    let name: String
    let isActive: Bool
    var tint = 0
    var displayId: CGDirectDisplayID?
    var workingFrame: CGRect = .zero
    var gap: CGFloat = 0
}

struct OverviewWindowLayoutData {
    let token: WindowToken
    let workspaceId: WorkspaceDescriptor.ID
    let title: String
    let appName: String
    let appIcon: CGImage?
    var frame: CGRect
    var isNativeFullscreen = false
    var floatingPreviewFrame: CGRect?
    var isFloating = false
}

@MainActor
struct OverviewLayoutCalculator {
    nonisolated static let everythingZoom: CGFloat = 1
    nonisolated static let closestZoom: CGFloat = 6
    private static let autoScrollBand: CGFloat = 56
    private static let autoScrollSpeed: CGFloat = 1_400

    private let screenFrame: CGRect
    private let zoom: CGFloat
    private let topSafeAreaInset: CGFloat

    init(screenFrame: CGRect, zoom: CGFloat = 1, topSafeAreaInset: CGFloat = 0) {
        self.screenFrame = screenFrame
        self.zoom = Self.clampedZoom(zoom)
        self.topSafeAreaInset = topSafeAreaInset
    }

    nonisolated static func clampedZoom(_ zoom: CGFloat) -> CGFloat {
        zoom.isFinite ? max(zoom, everythingZoom) : everythingZoom
    }

    static func viewportFrame(for monitorFrame: CGRect) -> CGRect {
        CGRect(origin: .zero, size: monitorFrame.size)
    }

    static func localizedFrame(_ frame: CGRect, to monitorFrame: CGRect) -> CGRect {
        frame.offsetBy(dx: -monitorFrame.minX, dy: -monitorFrame.minY)
    }

    func calculateLayout(
        workspaces: [OverviewWorkspaceLayoutItem],
        windows: [WindowHandle: OverviewWindowLayoutData],
        niriSnapshotsByWorkspace: [WorkspaceDescriptor.ID: NiriOverviewWorkspaceSnapshot] = [:],
        dwindleGroupsByWorkspace: [WorkspaceDescriptor.ID: [OverviewDwindleGroup]] = [:],
        searchQuery: String,
        monitorId: Monitor.ID? = nil,
        lines: OverviewLineMemory = OverviewLineMemory()
    ) -> OverviewLayout {
        let windowsByWorkspace = Self.indexWindows(windows, workspaceCount: workspaces.count)
        let orientation = workspaces.lazy
            .compactMap { niriSnapshotsByWorkspace[$0.id]?.strip?.orientation }.first ?? .horizontal
        let geometry = OverviewLayoutGeometry(
            screenFrame: screenFrame, zoom: zoom, orientation: orientation, topSafeAreaInset: topSafeAreaInset
        )
        let extents = workspaces.map { workspace in
            windowsByWorkspace[workspace.id] == nil ? nil : geometry.extent(
                of: niriSnapshotsByWorkspace[workspace.id]?.columns.compactMap(\.stripFrame) ?? [],
                workingFrame: workspace.workingFrame
            )
        }
        let blocks = Self.blocks(
            for: extents, workspaces: workspaces, geometry: geometry, hasNewWorkspace: monitorId != nil, lines: lines
        )

        var layout = makeLayout(geometry, blocks: blocks, workspaces: workspaces)
        layout.replaceWorkspaceSections(workspaces.indices.map { index in
            let workspace = workspaces[index]
            guard let extent = extents[index], let members = windowsByWorkspace[workspace.id] else {
                return geometry.makeSection(
                    workspace, windows: [], placement: geometry.emptyPlacement(in: blocks.frames[index])
                )
            }
            let placement = geometry.placement(
                in: blocks.frames[index], extent: extent, scale: blocks.scales[index],
                gap: niriSnapshotsByWorkspace[workspace.id]?.strip?.secondaryGap ?? workspace.gap
            )
            if let snapshot = niriSnapshotsByWorkspace[workspace.id], !snapshot.columns.isEmpty {
                let projection = geometry.buildNiriWorkspaceProjection(
                    workspace: workspace, snapshot: snapshot, windows: members,
                    placement: placement, searchQuery: searchQuery
                )
                layout.niriColumnsByWorkspace[workspace.id] = projection.columns
                layout.niriColumnDropZonesByWorkspace[workspace.id] = projection.columnDropZones
                return projection.section
            }
            layout.dwindleGroupsByWorkspace[workspace.id] = dwindleGroupsByWorkspace[workspace.id]
            return geometry.buildGenericWorkspaceSection(
                workspace: workspace, windows: members,
                dwindleGroups: dwindleGroupsByWorkspace[workspace.id] ?? [],
                placement: placement, searchQuery: searchQuery
            )
        })
        if let monitorId, let frame = blocks.frames.last {
            layout.newWorkspaceTarget = OverviewNewWorkspaceTarget(monitorId: monitorId, frame: frame)
        }
        layout.controls = OverviewControls(layout: layout)
        return layout
    }

    private func makeLayout(
        _ geometry: OverviewLayoutGeometry, blocks: OverviewLayoutGeometry.Blocks,
        workspaces: [OverviewWorkspaceLayoutItem]
    ) -> OverviewLayout {
        var layout = OverviewLayout()
        layout.zoom = zoom
        layout.metrics = geometry.metrics
        layout.searchBarFrame = geometry.searchBarFrame
        layout.viewportFrame = screenFrame
        layout.areaFrame = geometry.area
        layout.contentFrame = blocks.contentFrame
        layout.lineStarts.emptyRows = blocks.emptyRows
        for index in blocks.starts {
            if workspaces.indices.contains(index) {
                layout.lineStarts.workspaces.insert(workspaces[index].id)
            } else {
                layout.lineStarts.newWorkspace = true
            }
        }
        return layout
    }

    private static func blocks(
        for extents: [CGRect?],
        workspaces: [OverviewWorkspaceLayoutItem],
        geometry: OverviewLayoutGeometry,
        hasNewWorkspace: Bool,
        lines: OverviewLineMemory
    ) -> OverviewLayoutGeometry.Blocks {
        let working = workspaces.first { !$0.workingFrame.isEmpty }?.workingFrame ?? geometry.screenFrame
        var starts: Set<Int> = []
        for index in workspaces.indices where lines.starts.workspaces.contains(workspaces[index].id) {
            starts.insert(index)
        }
        if hasNewWorkspace, lines.starts.newWorkspace { starts.insert(workspaces.count) }
        return geometry.blocks(
            for: extents.map { $0.map(geometry.axis.span) ?? 0 } + (hasNewWorkspace ? [0] : []),
            unitBreadth: geometry.axis.orientation == .horizontal ? working.height : working.width,
            keeping: starts,
            whileOpen: lines.isOpen,
            emptyRows: lines.isOpen ? lines.starts.emptyRows : OverviewArrangement.Space.maximumEmptyRows
        )
    }

    private static func indexWindows(
        _ windows: [WindowHandle: OverviewWindowLayoutData],
        workspaceCount: Int
    ) -> [WorkspaceDescriptor.ID: [(WindowHandle, OverviewWindowLayoutData)]] {
        var windowsByWorkspace: [WorkspaceDescriptor.ID: [(WindowHandle, OverviewWindowLayoutData)]] = [:]
        windowsByWorkspace.reserveCapacity(workspaceCount)
        for (handle, windowData) in windows {
            windowsByWorkspace[windowData.workspaceId, default: []].append((handle, windowData))
        }
        return windowsByWorkspace
    }
}

extension OverviewLayoutCalculator {
    static func clampedScrollOffset(_ offset: CGPoint, layout: OverviewLayout) -> CGPoint {
        CGPoint(
            x: offset.x.clamped(to: 0 ... max(0, layout.contentFrame.maxX - layout.areaFrame.maxX)),
            y: offset.y.clamped(to: min(0, layout.contentFrame.minY - layout.areaFrame.minY) ... 0)
        )
    }

    static func scrollOffsetRevealing(_ target: CGRect, layout: OverviewLayout) -> CGPoint {
        let current = clampedScrollOffset(layout.scrollOffset, layout: layout)
        let area = layout.areaFrame
        return clampedScrollOffset(
            CGPoint(
                x: revealed(
                    target.minX ... max(target.minX, target.maxX),
                    in: area.minX ... area.maxX,
                    from: current.x
                ),
                y: revealed(target.minY ... max(target.minY, target.maxY), in: area.minY ... area.maxY, from: current.y)
            ),
            layout: layout
        )
    }

    private static func revealed(
        _ target: ClosedRange<CGFloat>, in visible: ClosedRange<CGFloat>, from offset: CGFloat
    ) -> CGFloat {
        let lower = target.lowerBound - offset
        let upper = target.upperBound - offset
        guard lower < visible.lowerBound || upper > visible.upperBound else { return offset }
        let alignedLower = target.lowerBound - visible.lowerBound
        let alignedUpper = target.upperBound - visible.upperBound
        return abs(alignedLower - offset) <= abs(alignedUpper - offset) ? alignedLower : alignedUpper
    }

    static func centeredScrollOffset(on point: CGPoint, layout: OverviewLayout) -> CGPoint {
        clampedScrollOffset(
            CGPoint(x: point.x - layout.areaFrame.midX, y: point.y - layout.areaFrame.midY), layout: layout
        )
    }

    static func dragAutoScrollVelocity(pointer: CGPoint, layout: OverviewLayout) -> CGVector {
        let wanted = CGVector(
            dx: edgeVelocity(pointer.x, lower: layout.viewportFrame.minX, upper: layout.viewportFrame.maxX),
            dy: edgeVelocity(pointer.y, lower: layout.viewportFrame.minY, upper: layout.areaFrame.maxY)
        )
        guard wanted != .zero else { return .zero }
        let offset = layout.scrollOffset
        let reached = clampedScrollOffset(CGPoint(x: offset.x + wanted.dx, y: offset.y + wanted.dy), layout: layout)
        return CGVector(dx: reached.x == offset.x ? 0 : wanted.dx, dy: reached.y == offset.y ? 0 : wanted.dy)
    }

    private static func edgeVelocity(_ pointer: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard upper - lower > autoScrollBand * 2 else { return 0 }
        if pointer > upper - autoScrollBand {
            return min(1, (pointer - (upper - autoScrollBand)) / autoScrollBand) * autoScrollSpeed
        }
        if pointer < lower + autoScrollBand {
            return -min(1, ((lower + autoScrollBand) - pointer) / autoScrollBand) * autoScrollSpeed
        }
        return 0
    }
}
