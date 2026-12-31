// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct OverviewMoveState {
    let handle: WindowHandle
    let title: String
    let appIcon: CGImage?
    var query = ""
    var place: OverviewPlace?
    var monitorId: Monitor.ID
}

@MainActor
final class OverviewMoveSession {
    private weak var overview: OverviewController?
    private let projection: OverviewViewportProjection
    private let windowSession: OverviewWindowSession
    private var places = OverviewPlacements()
    private var ranges: [Monitor.ID: (zoom: CGFloat, indices: Range<Int>)] = [:]

    init(projection: OverviewViewportProjection, windowSession: OverviewWindowSession) {
        self.projection = projection
        self.windowSession = windowSession
    }

    func connect(overview: OverviewController) {
        self.overview = overview
    }

    var isActive: Bool {
        projection.moving != nil
    }

    func toggle() {
        if isActive { cancel() } else { begin() }
    }

    private func begin() {
        guard let overview, case .open = overview.state, !overview.hasActiveDragSession,
              overview.canPerformStructuralHotkey else { return }
        guard let handle = projection.selectedWindowHandle, let monitorId = projection.activeInteractionMonitorId,
              let window = projection.layoutsByMonitor[monitorId]?.window(for: handle), window.matchesSearch
        else {
            windowSession.show(OverviewNotice(text: "Choose a window first."))
            return
        }
        guard overview.structuralActions.movableTile(handle, in: window.workspaceId) else {
            let isFloating = !window.isTiled && !window.isNativeFullscreen
            windowSession.show(OverviewNotice(
                text: isFloating ? "Drag this floating window to move it." : "This window can’t be moved."
            ))
            return
        }
        var center = window.overviewFrame.center
        if !projection.searchQuery.isEmpty {
            overview.input.endSearch()
            guard let restored = projection.layoutsByMonitor[monitorId]?.window(for: handle) else { return }
            center = restored.overviewFrame.center
        }
        projection.moving = OverviewMoveState(
            handle: handle, title: window.title, appIcon: window.appIcon, monitorId: monitorId
        )
        collectPlaces()
        show(OverviewPlaceFinder.nearest(to: center, in: choices(on: monitorId)), on: monitorId)
    }

    func cancel() {
        guard isActive else { return }
        end()
        windowSession.show(OverviewNotice(text: "It stays where it was."))
    }

    func end() {
        guard let handle = projection.moving?.handle else { return }
        if let source = projection.layoutsByMonitor.first(where: { $0.value.window(for: handle) != nil }) {
            projection.activeInteractionMonitorId = source.key
        }
        projection.moving = nil
        places = OverviewPlacements()
        ranges = [:]
        projection.clearDragTargets()
        refreshDisplays()
    }

    func commit() {
        guard let moving = projection.moving else { return }
        end()
        guard let overview, let place = moving.place,
              let mutation = overview.placeWindow(moving.handle, at: place.target)
        else {
            windowSession.show(OverviewNotice(text: "It stays where it was."))
            return
        }
        overview.announce(mutation, place: place.label.firstIndex(of: ",").map { String(place.label[$0...]) } ?? "")
    }

    func refresh() {
        guard let moving = projection.moving else { return }
        guard projection.layoutsByMonitor.values.contains(where: { $0.window(for: moving.handle) != nil }) else {
            end()
            return
        }
        collectPlaces()
        let place = moving.place.flatMap { current in
            places[current.target]
        }
        projection.moving?.place = place
        projection.setDragTarget(place?.target, for: moving.monitorId)
    }

    private func collectPlaces() {
        places = OverviewPlacements()
        ranges.removeAll(keepingCapacity: true)
        guard let overview, let handle = projection.moving?.handle,
              let source = overview.wmController?.workspaceManager.workspace(for: handle.id) else { return }
        for (monitorId, layout) in projection.layoutsByMonitor {
            let start = places.places.count
            places.append(
                layout: layout,
                draggedHandle: handle,
                sourceWorkspaceId: source,
                actions: overview.structuralActions
            )
            ranges[monitorId] = (layout.zoom, start ..< places.places.count)
        }
    }

    private func choices(on monitorId: Monitor.ID) -> ArraySlice<OverviewPlace> {
        guard let range = ranges[monitorId], let layout = projection.layoutsByMonitor[monitorId] else { return [] }
        if range.zoom != layout.zoom {
            places.reproject(range.indices, in: layout)
            ranges[monitorId]?.zoom = layout.zoom
        }
        return places.places[range.indices]
    }

    private func show(_ place: OverviewPlace?, on monitorId: Monitor.ID, following: Bool = true) {
        var place = place
        if ranges[monitorId]?.zoom != projection.layoutsByMonitor[monitorId]?.zoom, let target = place?.target,
           let frame = projection.layoutsByMonitor[monitorId]?.placeFrame(for: target)
        {
            place?.frame = frame
        }
        projection.moving?.place = place
        projection.moving?.monitorId = monitorId
        projection.activeInteractionMonitorId = monitorId
        projection.setDragTarget(place?.target, for: monitorId)
        if following {
            if let place { projection.reveal(place.frame, on: monitorId) }
            refreshDisplays()
        } else {
            windowSession.updateDropTargets()
        }
    }

    private func refreshDisplays() {
        windowSession.updateWindowDisplays(state: overview?.state ?? .closed, update: .viewport)
    }
}

extension OverviewMoveSession {
    func walk(_ direction: Direction) {
        guard let moving = projection.moving else { return }
        let stops = choices(on: moving.monitorId)
        guard let current = moving.place else {
            let window = projection.layoutsByMonitor[moving.monitorId]?.window(for: moving.handle)
            show(
                OverviewPlaceFinder.nearest(to: window?.overviewFrame.center ?? .zero, in: stops), on: moving.monitorId
            )
            return
        }
        guard let next = OverviewPlaceFinder.next(from: current, direction: direction, in: stops) else { return }
        show(next, on: moving.monitorId)
    }

    func edit(_ query: String) {
        guard let moving = projection.moving else { return }
        projection.moving?.query = query
        guard !query.isEmpty else {
            refreshDisplays()
            return
        }
        let room = workspace { $0.number == query }
            ?? workspace { $0.name.compare(query, options: .caseInsensitive) == .orderedSame }
        if let (monitorId, workspaceId) = room {
            show(places[.workspaceMove(workspaceId: workspaceId)], on: monitorId)
        } else if let (monitorId, place) = search(from: moving.monitorId, { monitorId, layout in
            OverviewPlaceFinder.find(query, in: layout, among: choices(on: monitorId), moving: moving.handle)
        }) {
            show(place, on: monitorId)
        } else {
            show(nil, on: moving.monitorId)
        }
    }

    private func workspace(
        where matches: (OverviewWorkspaceSection) -> Bool
    ) -> (Monitor.ID, WorkspaceDescriptor.ID)? {
        guard let first = projection.moving?.monitorId else { return nil }
        return search(from: first) { _, layout in layout.workspaceSections.first(where: matches)?.workspaceId }
    }

    private func search<Found>(
        from first: Monitor.ID, _ find: (Monitor.ID, OverviewLayout) -> Found?
    ) -> (Monitor.ID, Found)? {
        if let layout = projection.layoutsByMonitor[first], let found = find(first, layout) { return (first, found) }
        for (monitorId, layout) in projection.layoutsByMonitor where monitorId != first {
            if let found = find(monitorId, layout) { return (monitorId, found) }
        }
        return nil
    }

    func goToDisplay(_ monitorId: Monitor.ID) {
        guard isActive, let layout = projection.layoutsByMonitor[monitorId] else { return }
        show(OverviewPlaceFinder.nearest(to: layout.contentFrame.center, in: choices(on: monitorId)), on: monitorId)
    }

    func point(at point: CGPoint, on monitorId: Monitor.ID) {
        guard let moving = projection.moving, let layout = projection.layoutsByMonitor[monitorId],
              let target = layout.placementTarget(at: point, excluding: moving.handle),
              target != moving.place?.target || monitorId != moving.monitorId,
              let place = places[target] else { return }
        show(place, on: monitorId, following: false)
    }

    func press(at point: CGPoint, on monitorId: Monitor.ID) {
        self.point(at: point, on: monitorId)
        guard let moving = projection.moving, let layout = projection.layoutsByMonitor[monitorId],
              layout.placementTarget(at: point, excluding: moving.handle) == moving.place?.target else { return }
        commit()
    }
}
