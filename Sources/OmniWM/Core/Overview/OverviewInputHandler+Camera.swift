// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension OverviewInputHandler {
    func adjustScrollOffset(by delta: CGVector, on monitorId: Monitor.ID) {
        guard case .open = state, controller?.hasActiveDragSession == false else { return }
        if projection.adjustScrollOffset(by: delta, on: monitorId) { showScroll(.immediate, on: monitorId) }
    }

    private func showScroll(_ update: OverviewLayoutUpdate, on monitorId: Monitor.ID) {
        if case .immediate = update, windowSession.scroll(on: monitorId) { return }
        updateWindowDisplays(update: update, on: monitorId)
    }

    func zoom(_ step: OverviewZoomStep, on monitorId: Monitor.ID? = nil) {
        guard case .open = state, let monitorId = monitorId ?? projection.activeInteractionMonitorId,
              let layout = projection.layoutsByMonitor[monitorId]
        else { return }
        let selected = projection.selection?.frame(in: layout).map { CGPoint(x: $0.midX, y: $0.midY) }
        let focus = selected.map { CGPoint(x: $0.x - layout.scrollOffset.x, y: $0.y - layout.scrollOffset.y) }
        let point = focus.flatMap { layout.areaFrame.contains($0) ? $0 : nil }
        if projection.setZoom(step.applied(to: layout.zoom), around: point, on: monitorId) {
            updateWindowDisplays(update: .viewport, on: monitorId)
        }
    }

    func handleScroll(_ event: OverviewScrollInput.Event, on monitorId: Monitor.ID) {
        let suppressed = gestureScrollGate.consumes(event, state: state)
        let tracing = TrackpadScrollTrace.shared.isActive
        let before = tracing ? projection.layoutsByMonitor[monitorId]?.scrollOffset.y : nil
        defer {
            if tracing {
                TrackpadScrollTrace.record(.overviewScroll(
                    phase: event.phase.rawValue, momentum: event.momentumPhase.rawValue, precise: event.isPrecise,
                    state: String(describing: state), suppressed: suppressed,
                    before: before.map { Double($0) },
                    after: projection.layoutsByMonitor[monitorId].map { Double($0.scrollOffset.y) }
                ))
            }
        }
        guard !suppressed else { return }
        if projection.handleScroll(event, on: monitorId) {
            if event.zooms {
                updateWindowDisplays(update: .immediate, on: monitorId)
            } else {
                showScroll(event.isPrecise ? .immediate : .viewport, on: monitorId)
            }
        }
    }
}

extension OverviewInputHandler {
    private static let openingScale: CGFloat = 0.85

    func press(_ control: OverviewControl, on monitorId: Monitor.ID) {
        guard case .open = state, controller?.hasActiveDragSession == false else { return }
        switch control {
        case let .zoom(step): zoom(step, on: monitorId)
        case let .workspace(workspaceId): visit(workspaceId, on: monitorId)
        case .newWorkspace: controller?.createWorkspace(on: monitorId)
        case .move:
            projection.activeInteractionMonitorId = monitorId
            controller?.move.toggle()
        }
    }

    func visit(_ workspaceId: WorkspaceDescriptor.ID, on monitorId: Monitor.ID) {
        guard case .open = state, projection.visit(workspaceId, on: monitorId) else { return }
        updateWindowDisplays(update: .viewport, on: monitorId)
    }

    func magnify(_ pinch: OverviewPinch, at point: CGPoint, on monitorId: Monitor.ID) {
        guard case .open = state else { return }
        let magnification: CGFloat = switch pinch {
        case let .began(_, value),
             let .changed(value),
             let .ended(_, value): value
        case .cancelled: 0
        }
        let zoom = projection.layoutsByMonitor[monitorId]?.zoom ?? 1
        if projection.setZoom(zoom * (1 + magnification), around: point, on: monitorId) {
            updateWindowDisplays(update: .immediate, on: monitorId)
        }
        guard case .ended = pinch, controller?.move.isActive == false,
              let layout = projection.layoutsByMonitor[monitorId],
              layout.workspaceSection(at: point).map({ $0.contentScale >= Self.openingScale }) == true,
              let window = layout.windowAt(point: point)
        else { return }
        selectAndActivateWindow(window.handle)
    }
}

enum OverviewZoomStep: Equatable {
    case closer
    case farther
    case everything

    private static let factor: CGFloat = 1.35

    func applied(to zoom: CGFloat) -> CGFloat {
        switch self {
        case .closer: zoom * Self.factor
        case .farther: zoom / Self.factor
        case .everything: 1
        }
    }
}
