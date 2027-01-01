// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
final class OverviewViewportProjection {
    struct SelectedViewportAnchor {
        let handle: WindowHandle
        let midpoint: CGPoint
    }

    struct View {
        fileprivate let selection: OverviewSelection?
        fileprivate let zooms: [Monitor.ID: CGFloat]
        fileprivate let offsets: [Monitor.ID: CGPoint]
    }

    static let zoomEpsilon: CGFloat = 0.0001
    private static let closestVisitedScale: CGFloat = 0.42
    private static let widestVisitedScale: CGFloat = 0.6

    private weak var wmController: WMController?
    private let overviewSnapshot: OverviewSnapshot
    private(set) var layoutsByMonitor: [Monitor.ID: OverviewLayout] = [:]
    private var lineStartsByMonitor: [Monitor.ID: OverviewLineMemory.Starts] = [:]
    var searchQuery = ""
    var isSearchTextSelected = false
    var moving: OverviewMoveState? {
        didSet { if (oldValue == nil) != (moving == nil) { refreshControls() } }
    }

    var openingZoom: CGFloat = 1
    var selection: OverviewSelection?
    var selectedWindowHandle: WindowHandle? {
        get { selection?.windowHandle }
        set { selection = newValue.map(OverviewSelection.window) }
    }

    var activeInteractionMonitorId: Monitor.ID?

    init(wmController: WMController, snapshot: OverviewSnapshot) {
        self.wmController = wmController
        overviewSnapshot = snapshot
    }

    func resetLayouts() {
        layoutsByMonitor = [:]
    }

    func rebuildProjectedLayouts(
        preservingSelectedAnchors anchors: [Monitor.ID: SelectedViewportAnchor] = [:],
        revealingSelection: Bool = true,
        keepingLines: Bool = true
    ) {
        guard let wmController else { return }

        let previousLayouts = layoutsByMonitor
        let monitors = wmController.workspaceManager.monitors

        if let selectedWindowHandle, overviewSnapshot.windows[selectedWindowHandle] == nil {
            self.selectedWindowHandle = nil
        }

        layoutsByMonitor = [:]
        for monitor in monitors {
            layoutsByMonitor[monitor.id] = projectedLayout(
                for: monitor,
                zoom: previousLayouts[monitor.id]?.zoom ?? openingZoom,
                after: previousLayouts[monitor.id],
                keepingLines: keepingLines
            )
        }

        reconcileSelectedWindowHandle()

        if let activeInteractionMonitorId, layoutsByMonitor[activeInteractionMonitorId] == nil {
            self.activeInteractionMonitorId = nil
        }
        if activeInteractionMonitorId == nil {
            activeInteractionMonitorId = monitors.first?.id
        }

        restoreSelectedViewportAnchors(anchors)
        if revealingSelection {
            revealSelectedWindow(on: activeInteractionMonitorId)
        } else if let selectedWindowHandle, let activeInteractionMonitorId {
            mutateLayout(for: activeInteractionMonitorId) { $0.revealTab(selectedWindowHandle) }
        }
        settleRestFrames(targetWindow: nil)
    }

    private func projectedLayout(
        for monitor: Monitor,
        zoom: CGFloat,
        after previous: OverviewLayout?,
        keepingLines: Bool = true
    ) -> OverviewLayout {
        let workspaces = overviewSnapshot.workspaces.filter { $0.displayId == monitor.displayId }
        var layout = OverviewLayoutCalculator(
            screenFrame: OverviewLayoutCalculator.viewportFrame(for: monitor.frame),
            zoom: zoom,
            topSafeAreaInset: monitor.notchHeight
        ).calculateLayout(
            workspaces: workspaces,
            windows: overviewSnapshot.localizedWindows(on: monitor, in: workspaces),
            niriSnapshotsByWorkspace: overviewSnapshot.niriSnapshotsByWorkspace,
            dwindleGroupsByWorkspace: overviewSnapshot.dwindleGroupsByWorkspace,
            searchQuery: searchQuery,
            monitorId: monitor.id,
            lines: OverviewLineMemory(
                starts: previous?.lineStarts ?? lineStartsByMonitor[monitor.id] ?? .init(),
                isOpen: previous != nil && keepingLines
            )
        )
        lineStartsByMonitor[monitor.id] = layout.lineStarts
        layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(
            previous?.scrollOffset ?? .zero, layout: layout
        )
        restoreTabPreviews(from: previous, in: &layout)
        layout.dragTarget = previous?.dragTarget
        if moving != nil { layout.controls = OverviewControls(layout: layout, isMoving: true) }
        return layout
    }

    private func refreshControls() {
        for monitorId in Array(layoutsByMonitor.keys) {
            mutateLayout(for: monitorId) { $0.controls = OverviewControls(layout: $0, isMoving: moving != nil) }
        }
    }

    func settleRestFrames(targetWindow: WindowHandle?) {
        guard let wmController else { return }
        let workspaceManager = wmController.workspaceManager
        let targetWorkspaceId = targetWindow.flatMap { workspaceManager.workspace(for: $0.id) }
        let targetMonitorId = targetWorkspaceId.flatMap { workspaceManager.monitorForWorkspace($0)?.id }
        for monitorId in layoutsByMonitor.keys {
            let anchorWorkspaceId = monitorId == targetMonitorId
                ? targetWorkspaceId
                : workspaceManager.activeWorkspace(on: monitorId)?.id
            mutateLayout(for: monitorId) { $0.settleRestFrames(anchorWorkspaceId: anchorWorkspaceId) }
        }
    }

    func canonicalLayout(preferredMonitorId: Monitor.ID? = nil) -> OverviewLayout? {
        let monitorId = preferredMonitorId
            ?? activeInteractionMonitorId
            ?? wmController?.workspaceManager.monitors.first?.id
        if let monitorId, let layout = layoutsByMonitor[monitorId] {
            return layout
        }
        return layoutsByMonitor.values.first
    }

    func captureSelectedViewportAnchors() -> [Monitor.ID: SelectedViewportAnchor] {
        guard let selectedWindowHandle else { return [:] }
        return layoutsByMonitor.compactMapValues { layout in
            guard let window = layout.window(for: selectedWindowHandle), window.matchesSearch else { return nil }
            return SelectedViewportAnchor(
                handle: selectedWindowHandle,
                midpoint: CGPoint(
                    x: window.overviewFrame.midX - layout.scrollOffset.x,
                    y: window.overviewFrame.midY - layout.scrollOffset.y
                )
            )
        }
    }

    private func restoreSelectedViewportAnchors(_ anchors: [Monitor.ID: SelectedViewportAnchor]) {
        guard let selectedWindowHandle else { return }
        for (monitorId, anchor) in anchors where anchor.handle == selectedWindowHandle {
            mutateLayout(for: monitorId) { layout in
                guard let window = layout.window(for: selectedWindowHandle), window.matchesSearch else { return }
                layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(
                    CGPoint(
                        x: window.overviewFrame.midX - anchor.midpoint.x,
                        y: window.overviewFrame.midY - anchor.midpoint.y
                    ),
                    layout: layout
                )
            }
        }
    }

    @discardableResult
    func revealSelectedWindow(on monitorId: Monitor.ID?) -> Bool {
        guard let monitorId, let selection, var layout = layoutsByMonitor[monitorId] else { return false }
        var revealedTab = false
        if let handle = selection.windowHandle {
            guard let window = layout.window(for: handle), window.matchesSearch else { return false }
            revealedTab = !window.isDisplayed
            layout.revealTab(handle)
        }
        guard let frame = selection.frame(in: layout) else { return false }
        let offset = OverviewLayoutCalculator.scrollOffsetRevealing(frame, layout: layout)
        guard revealedTab || offset != layout.scrollOffset else { return false }
        layout.scrollOffset = offset
        layoutsByMonitor[monitorId] = layout
        return true
    }

    var view: View {
        View(
            selection: selection,
            zooms: layoutsByMonitor.mapValues(\.zoom),
            offsets: layoutsByMonitor.mapValues(\.scrollOffset)
        )
    }

    func restore(_ view: View, keepingSelection: Bool = false) {
        let activeMonitorId = activeInteractionMonitorId
        defer { activeInteractionMonitorId = activeMonitorId }
        if !keepingSelection { selection = view.selection }
        rebuildProjectedLayouts(revealingSelection: false)
        for (monitorId, zoom) in view.zooms {
            setZoom(zoom, on: monitorId)
            guard let offset = view.offsets[monitorId] else { continue }
            mutateLayout(for: monitorId) {
                $0.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(offset, layout: $0)
            }
        }
    }

    func setSelectedWindowHandle(_ handle: WindowHandle?) {
        selectedWindowHandle = handle
    }

    private func reconcileSelectedWindowHandle() {
        guard let layout = canonicalLayout(preferredMonitorId: activeInteractionMonitorId) else {
            selectedWindowHandle = nil
            return
        }

        if searchQuery.isEmpty, let selection, selection.windowHandle == nil,
           selection.frame(in: layout) != nil { return }

        if let selectedWindowHandle,
           let selectedWindow = layout.window(for: selectedWindowHandle),
           selectedWindow.matchesSearch
        {
            return
        }

        selection = OverviewSearchFilter.firstMatchingWindow(in: layout).map { .window($0.handle) }
            ?? OverviewNavigation.selections(in: layout, searching: !searchQuery.isEmpty).first
    }

    private func mutateLayout(
        for monitorId: Monitor.ID,
        _ mutate: (inout OverviewLayout) -> Void
    ) {
        guard let index = layoutsByMonitor.index(forKey: monitorId) else { return }
        mutate(&layoutsByMonitor.values[index])
    }

    private func restoreTabPreviews(from previous: OverviewLayout?, in layout: inout OverviewLayout) {
        guard let previous else { return }
        for section in previous.workspaceSections {
            for members in previous.tabbedWindowGroups(in: section.workspaceId) {
                if let handle = members.first(where: { previous.window(for: $0)?.isDisplayed == true }),
                   layout.window(for: handle)?.matchesSearch == true
                {
                    layout.revealTab(handle)
                }
            }
        }
    }
}

extension OverviewViewportProjection {
    func setDragTarget(_ target: OverviewDragTarget?, for monitorId: Monitor.ID?) {
        var index = layoutsByMonitor.startIndex
        while index != layoutsByMonitor.endIndex {
            let next = layoutsByMonitor.keys[index] == monitorId ? target : nil
            if layoutsByMonitor.values[index].dragTarget != next {
                layoutsByMonitor.values[index].dragTarget = next
            }
            layoutsByMonitor.formIndex(after: &index)
        }
    }

    func clearDragTargets() {
        setDragTarget(nil, for: nil)
    }

    func pointerLocation(
        from localPoint: CGPoint,
        on monitorId: Monitor.ID
    ) -> (monitorId: Monitor.ID, point: CGPoint) {
        guard let wmController else { return (monitorId, localPoint) }
        let global = globalPoint(from: localPoint, on: monitorId)
        guard let monitor = wmController.workspaceManager.monitors.first(where: { $0.frame.contains(global) }),
              monitor.id != monitorId,
              layoutsByMonitor[monitor.id] != nil
        else { return (monitorId, localPoint) }
        return (monitor.id, CGPoint(x: global.x - monitor.frame.minX, y: global.y - monitor.frame.minY))
    }

    func globalPoint(from localPoint: CGPoint, on monitorId: Monitor.ID) -> CGPoint {
        guard let monitor = wmController?.workspaceManager.monitor(byId: monitorId) else { return localPoint }
        return CGPoint(x: monitor.frame.minX + localPoint.x, y: monitor.frame.minY + localPoint.y)
    }

    func performSelectionNavigation(
        on monitorId: Monitor.ID?,
        resolveNextSelection: (OverviewLayout, OverviewSelection?) -> OverviewSelection?
    ) -> (changed: Bool, revealed: Bool) {
        let targetMonitorId = monitorId ?? activeInteractionMonitorId
        if let targetMonitorId {
            activeInteractionMonitorId = targetMonitorId
        }

        guard let layout = canonicalLayout(preferredMonitorId: targetMonitorId),
              let nextSelection = resolveNextSelection(layout, selection)
        else { return (false, false) }

        guard nextSelection != selection else { return (false, false) }
        selection = nextSelection
        return (true, revealSelectedWindow(on: targetMonitorId))
    }
}

extension OverviewViewportProjection {
    private enum ScrollTuning {
        static let wheelStep: CGFloat = 40
        static let preciseZoomRate: CGFloat = 0.005
        static let wheelZoomRate: CGFloat = 0.1
    }

    @discardableResult
    func adjustScrollOffset(by delta: CGVector, on monitorId: Monitor.ID) -> Bool {
        activeInteractionMonitorId = monitorId
        var changed = false
        mutateLayout(for: monitorId) { layout in
            let offset = OverviewLayoutCalculator.clampedScrollOffset(
                CGPoint(x: layout.scrollOffset.x + delta.dx, y: layout.scrollOffset.y + delta.dy),
                layout: layout
            )
            changed = offset != layout.scrollOffset
            layout.scrollOffset = offset
        }
        return changed
    }

    @discardableResult
    func setZoom(_ zoom: CGFloat, around point: CGPoint? = nil, on monitorId: Monitor.ID) -> Bool {
        guard let previous = layoutsByMonitor[monitorId],
              let monitor = wmController?.workspaceManager.monitor(byId: monitorId)
        else { return false }
        activeInteractionMonitorId = monitorId
        let zoom = min(OverviewLayoutCalculator.clampedZoom(zoom), previous.closestZoom)
        guard abs(zoom - previous.zoom) > Self.zoomEpsilon else { return false }
        let focus = point ?? CGPoint(x: previous.areaFrame.midX, y: previous.areaFrame.midY)
        let anchor = OverviewZoomAnchor(at: previous.contentPoint(at: focus), in: previous)
        var layout = projectedLayout(for: monitor, zoom: zoom, after: previous)
        let target = anchor.point(in: layout)
        layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(
            CGPoint(x: target.x - focus.x, y: target.y - focus.y), layout: layout
        )
        layout.settleRestFrames(
            anchorWorkspaceId: wmController?.workspaceManager.activeWorkspace(on: monitorId)?.id
        )
        if moving?.monitorId == monitorId, let target = moving?.place?.target,
           let frame = layout.placeFrame(for: target)
        {
            moving?.place?.frame = frame
        }
        layoutsByMonitor[monitorId] = layout
        return true
    }

    func visit(_ workspaceId: WorkspaceDescriptor.ID, on monitorId: Monitor.ID) -> Bool {
        guard let layout = layoutsByMonitor[monitorId],
              let section = layout.workspaceSections.first(where: { $0.workspaceId == workspaceId })
        else { return false }
        let area = layout.areaFrame.size
        let fitting = min(
            (area.width - layout.metrics.padding * 2) / max(1, section.contentFrame.width),
            (area.height - layout.metrics.header - layout.metrics.padding) / max(1, section.contentFrame.height)
        ) * section.contentScale
        let scale = max(Self.closestVisitedScale, min(Self.widestVisitedScale, fitting))
        let before = (layout.zoom, layout.scrollOffset)
        if !section.isEmpty {
            setZoom(layout.zoom * scale / max(section.contentScale, Self.zoomEpsilon), on: monitorId)
        }
        guard let visited = layoutsByMonitor[monitorId]?.workspaceSections
            .first(where: { $0.workspaceId == workspaceId }) else { return false }
        let frame = visited.isEmpty ? visited.sectionFrame : visited.visibleFrame
        center(on: CGPoint(x: frame.midX, y: visited.sectionFrame.midY), on: monitorId)
        guard let layout = layoutsByMonitor[monitorId] else { return false }
        return before.0 != layout.zoom || before.1 != layout.scrollOffset
    }

    func centerSelections() {
        for (monitorId, layout) in layoutsByMonitor where !layout.showsEverything {
            let active = layout.workspaceSections.first(where: \.isActive)?.visibleFrame
            let frame = selectedWindowHandle.flatMap { layout.window(for: $0)?.overviewFrame } ?? active
            guard let frame else { continue }
            center(on: CGPoint(x: frame.midX, y: frame.midY), on: monitorId)
        }
    }

    func reveal(_ frame: CGRect, on monitorId: Monitor.ID) {
        mutateLayout(for: monitorId) { layout in
            let margin = layout.metrics.header
            layout.scrollOffset = OverviewLayoutCalculator.scrollOffsetRevealing(
                frame.insetBy(dx: -margin, dy: -margin), layout: layout
            )
        }
    }

    func center(on point: CGPoint, on monitorId: Monitor.ID) {
        mutateLayout(for: monitorId) { layout in
            layout.scrollOffset = OverviewLayoutCalculator.centeredScrollOffset(on: point, layout: layout)
        }
    }

    func handleScroll(_ event: OverviewScrollInput.Event, on monitorId: Monitor.ID) -> Bool {
        if event.zooms {
            let rate = event.isPrecise ? ScrollTuning.preciseZoomRate : ScrollTuning.wheelZoomRate
            return setZoom(
                (layoutsByMonitor[monitorId]?.zoom ?? 1) * exp(event.dominantDelta * rate),
                around: event.location, on: monitorId
            )
        }
        let settings = wmController?.settings.overview
        let step = event.isPrecise
            ? 1
            : ScrollTuning.wheelStep
            * CGFloat(OverviewSettings.validatedMouseScrollSpeed(settings?.mouseScrollSpeed ?? 1))
        let direction: CGFloat = settings?.invertScrollDirection == true ? -step : step
        return adjustScrollOffset(
            by: CGVector(dx: -event.deltaX * direction, dy: event.deltaY * direction), on: monitorId
        )
    }
}

struct OverviewZoomAnchor {
    private let workspaceId: WorkspaceDescriptor.ID?
    private let fraction: CGPoint

    init(at point: CGPoint, in layout: OverviewLayout) {
        let nearest = layout.workspaceSections.min {
            Self.distance(from: point, to: $0.sectionFrame) < Self.distance(from: point, to: $1.sectionFrame)
        }
        workspaceId = nearest?.workspaceId
        let frame = nearest?.contentFrame ?? layout.contentFrame
        fraction = CGPoint(
            x: frame.width > 0 ? (point.x - frame.minX) / frame.width : 0,
            y: frame.height > 0 ? (point.y - frame.minY) / frame.height : 0
        )
    }

    func point(in layout: OverviewLayout) -> CGPoint {
        let frame = layout.workspaceSections.first { $0.workspaceId == workspaceId }?.contentFrame
            ?? layout.contentFrame
        return CGPoint(x: frame.minX + fraction.x * frame.width, y: frame.minY + fraction.y * frame.height)
    }

    private static func distance(from point: CGPoint, to frame: CGRect) -> CGFloat {
        hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
    }
}
