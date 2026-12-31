// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

enum OverviewState {
    case closed
    case opening
    case open
    case closing(targetWindow: WindowHandle?)

    var isOpen: Bool {
        switch self {
        case .open,
             .opening,
             .closing:
            return true
        case .closed:
            return false
        }
    }

    var isAnimating: Bool {
        switch self {
        case .opening,
             .closing:
            return true
        case .open,
             .closed:
            return false
        }
    }

    var gestureAction: OverviewGestureAction {
        switch self {
        case .closed:
            .open
        case .open:
            .close
        case .opening,
             .closing:
            .resume
        }
    }
}

struct OverviewWorkspaceSection {
    let workspaceId: WorkspaceDescriptor.ID
    let number: String
    let name: String
    var tint = 0
    var windows: [OverviewWindowItem]
    var sectionFrame: CGRect
    var labelFrame: CGRect
    var contentFrame: CGRect
    var isActive: Bool
    var displayId: CGDirectDisplayID?
    var viewportFrame: CGRect = .zero
    var visibleFrame: CGRect = .zero
    var orientation: Monitor.Orientation = .horizontal

    var isEmpty: Bool {
        windows.isEmpty
    }

    var title: String {
        name.isEmpty || number.isEmpty ? number + name : "\(number) \(name)"
    }

    var contentScale: CGFloat {
        viewportFrame.width > 0 ? visibleFrame.width / viewportFrame.width : 1
    }

    var extendsBeyondDisplay: Bool {
        guard !isEmpty else { return false }
        let axis = OverviewAxis(orientation)
        return axis.span(contentFrame) > axis.span(visibleFrame) + 1
    }
}

struct OverviewNewWorkspaceTarget {
    let monitorId: Monitor.ID
    let frame: CGRect
}

struct OverviewDwindleGroup: Equatable {
    let id: DwindleTileId
    let windowHandles: [WindowHandle]
    let activeHandle: WindowHandle
}

struct OverviewWindowItem {
    let handle: WindowHandle
    let windowId: Int
    let workspaceId: WorkspaceDescriptor.ID
    let title: String
    let appName: String
    let appIcon: CGImage?
    let originalFrame: CGRect
    var overviewFrame: CGRect
    let matchesSearch: Bool
    var restFrame: CGRect?
    var isNativeFullscreen = false
    var contentScale: CGFloat = 1
    var isTiled = false
    var isViewportAnchored = false
    var isDisplayed = true

    func isCompact(_ metrics: OverviewMetrics) -> Bool {
        overviewFrame.width < metrics.compactSize || overviewFrame.height < metrics.compactSize
    }

    func pictureFrame(_ metrics: OverviewMetrics) -> CGRect {
        let caption = isCompact(metrics) ? 0 : min(metrics.caption, overviewFrame.height)
        return CGRect(
            x: overviewFrame.minX, y: overviewFrame.minY + caption,
            width: overviewFrame.width, height: overviewFrame.height - caption
        )
    }

    func interpolatedFrame(progress: Double) -> CGRect {
        let fraction = CGFloat(progress)
        let from = restFrame ?? originalFrame
        return CGRect(
            x: from.origin.x + (overviewFrame.origin.x - from.origin.x) * fraction,
            y: from.origin.y + (overviewFrame.origin.y - from.origin.y) * fraction,
            width: from.width + (overviewFrame.width - from.width) * fraction,
            height: from.height + (overviewFrame.height - from.height) * fraction
        )
    }
}

struct OverviewLayout {
    struct WindowHit {
        let window: OverviewWindowItem
        let isCloseButton: Bool
    }

    private struct WindowPosition {
        let sectionIndex: Int
        let windowIndex: Int
    }

    private(set) var workspaceSections: [OverviewWorkspaceSection]
    private(set) var anchorWorkspaceId: WorkspaceDescriptor.ID?

    var searchBarFrame: CGRect
    var viewportFrame: CGRect
    var areaFrame: CGRect
    var contentFrame: CGRect
    var metrics: OverviewMetrics
    var scrollOffset: CGPoint
    var zoom: CGFloat
    var lineStarts: OverviewLineMemory.Starts
    var controls: OverviewControls
    var niriColumnDropZonesByWorkspace: [WorkspaceDescriptor.ID: [OverviewColumnDropZone]]
    var dragTarget: OverviewDragTarget?
    var newWorkspaceTarget: OverviewNewWorkspaceTarget?
    var niriColumnsByWorkspace: [WorkspaceDescriptor.ID: [OverviewNiriColumn]]
    var dwindleGroupsByWorkspace: [WorkspaceDescriptor.ID: [OverviewDwindleGroup]]
    private var windowPositionByHandle: [WindowHandle: WindowPosition]

    init() {
        workspaceSections = []
        searchBarFrame = .zero
        viewportFrame = .zero
        areaFrame = .zero
        contentFrame = .zero
        metrics = OverviewMetrics()
        scrollOffset = .zero
        zoom = 1
        lineStarts = OverviewLineMemory.Starts()
        controls = .empty
        niriColumnDropZonesByWorkspace = [:]
        dragTarget = nil
        newWorkspaceTarget = nil
        niriColumnsByWorkspace = [:]
        dwindleGroupsByWorkspace = [:]
        windowPositionByHandle = [:]
    }

    var showsEverything: Bool {
        zoom <= OverviewLayoutCalculator.everythingZoom
    }

    var closestZoom: CGFloat {
        let smallest = workspaceSections.lazy.filter { !$0.isEmpty && $0.contentScale > 0 }.map(\.contentScale).min()
        return max(OverviewLayoutCalculator.closestZoom, smallest.map { zoom / $0 } ?? 0)
    }

    func contentPoint(at point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + scrollOffset.x, y: point.y + scrollOffset.y)
    }

    func pointInsideMargins(_ point: CGPoint) -> CGPoint {
        let inside = areaFrame.insetBy(dx: 1, dy: 1)
        guard !inside.isEmpty else { return point }
        return CGPoint(x: point.x.clamped(to: inside.minX ... inside.maxX), y: max(point.y, inside.minY))
    }

    var allWindows: [OverviewWindowItem] {
        workspaceSections.flatMap(\.windows)
    }

    mutating func replaceWorkspaceSections(_ sections: [OverviewWorkspaceSection]) {
        workspaceSections = sections
        rebuildWindowIndex()
    }

    mutating func settleRestFrames(anchorWorkspaceId: WorkspaceDescriptor.ID?) {
        self.anchorWorkspaceId = anchorWorkspaceId
        let anchor = workspaceSections
            .first { $0.workspaceId == anchorWorkspaceId }
            .flatMap { OverviewRenderGeometry.restAnchor(for: $0) }
        for sectionIndex in workspaceSections.indices {
            let isAnchor = workspaceSections[sectionIndex].workspaceId == anchorWorkspaceId
            for windowIndex in workspaceSections[sectionIndex].windows.indices {
                let overviewFrame = workspaceSections[sectionIndex].windows[windowIndex].overviewFrame
                workspaceSections[sectionIndex].windows[windowIndex].restFrame = isAnchor
                    ? nil
                    : anchor.map { OverviewRenderGeometry.restFrame(for: overviewFrame, anchor: $0) }
            }
        }
    }

    private mutating func rebuildWindowIndex() {
        windowPositionByHandle.removeAll(keepingCapacity: true)
        for sectionIndex in workspaceSections.indices {
            for windowIndex in workspaceSections[sectionIndex].windows.indices {
                let handle = workspaceSections[sectionIndex].windows[windowIndex].handle
                windowPositionByHandle[handle] = WindowPosition(sectionIndex: sectionIndex, windowIndex: windowIndex)
            }
        }
    }

    func windowAt(point: CGPoint) -> OverviewWindowItem? {
        let contentPoint = contentPoint(at: point)
        return workspaceSections.lazy.filter { $0.contentFrame.contains(contentPoint) }
            .compactMap { section in
                section.windows.last { $0.matchesSearch && $0.isDisplayed && $0.overviewFrame.contains(contentPoint) }
            }.first
    }

    func workspaceSection(at point: CGPoint) -> OverviewWorkspaceSection? {
        let contentPoint = contentPoint(at: point)
        return workspaceSections.first { $0.sectionFrame.contains(contentPoint) }
    }

    func niriColumn(containing handle: WindowHandle, in workspaceId: WorkspaceDescriptor.ID) -> OverviewNiriColumn? {
        niriColumnsByWorkspace[workspaceId]?.first { $0.windowHandles.contains(handle) }
    }

    mutating func revealTab(_ handle: WindowHandle) {
        guard let position = windowPositionByHandle[handle],
              let members = tabGroup(containing: handle, in: workspaceSections[position.sectionIndex].workspaceId)
        else { return }
        for index in workspaceSections[position.sectionIndex].windows.indices {
            let member = workspaceSections[position.sectionIndex].windows[index].handle
            if members.contains(member) {
                workspaceSections[position.sectionIndex].windows[index].isDisplayed = member == handle
            }
        }
    }

    func tabGroup(containing handle: WindowHandle, in workspaceId: WorkspaceDescriptor.ID) -> [WindowHandle]? {
        if let column = niriColumn(containing: handle, in: workspaceId), column.isTabbed {
            return column.windowHandles
        }
        return dwindleGroupsByWorkspace[workspaceId]?
            .first(where: { $0.windowHandles.contains(handle) })?.windowHandles
    }

    func tabbedWindowGroups(in workspaceId: WorkspaceDescriptor.ID) -> [[WindowHandle]] {
        let columns = (niriColumnsByWorkspace[workspaceId] ?? []).filter(\.isTabbed).map(\.windowHandles)
        return columns + (dwindleGroupsByWorkspace[workspaceId] ?? []).map(\.windowHandles)
    }

    func window(for handle: WindowHandle) -> OverviewWindowItem? {
        guard let position = windowPositionByHandle[handle],
              workspaceSections.indices.contains(position.sectionIndex),
              workspaceSections[position.sectionIndex].windows.indices.contains(position.windowIndex)
        else {
            return nil
        }
        return workspaceSections[position.sectionIndex].windows[position.windowIndex]
    }
}

struct OverviewNiriColumn: Equatable {
    let workspaceId: WorkspaceDescriptor.ID
    let columnIndex: Int
    var frame: CGRect
    let windowHandles: [WindowHandle]
    var isTabbed = false
}

enum OverviewDragTarget: Hashable {
    case dwindleInsert(workspaceId: WorkspaceDescriptor.ID, targetHandle: WindowHandle, direction: Direction)
    case floatingPlacement(destination: OverviewFloatingDestination, frame: CGRect, previewFrame: CGRect)
    case newWorkspace(monitorId: Monitor.ID)
    case niriWindowInsert(
        workspaceId: WorkspaceDescriptor.ID,
        targetHandle: WindowHandle,
        position: InsertPosition
    )
    case niriColumnInsert(
        workspaceId: WorkspaceDescriptor.ID,
        insertIndex: Int
    )
    case workspaceMove(
        workspaceId: WorkspaceDescriptor.ID
    )
}

struct OverviewColumnDropZone: Equatable {
    let workspaceId: WorkspaceDescriptor.ID
    let insertIndex: Int
    let frame: CGRect
    let line: CGFloat
}
