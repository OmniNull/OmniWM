// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class OverviewDragAutoScroll: NSObject {
    private var link: CADisplayLink?
    private(set) var monitorId: Monitor.ID?
    private(set) var pointer: CGPoint = .zero
    private(set) var velocity: CGVector = .zero
    var onTick: ((Monitor.ID, CGVector) -> Void)?

    func update(monitorId: Monitor.ID, pointer: CGPoint, velocity: CGVector) {
        self.pointer = pointer
        guard velocity != .zero else {
            stop()
            return
        }
        if self.monitorId != monitorId || link == nil {
            stop()
            guard let screen = NSScreen.screens.first(where: { $0.displayId == monitorId.displayId }) else { return }
            let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
            self.monitorId = monitorId
        }
        self.velocity = velocity
    }

    func stop() {
        link?.invalidate()
        link = nil
        monitorId = nil
        velocity = .zero
    }

    @objc private func tick(_ link: CADisplayLink) {
        advance(by: link.targetTimestamp - link.timestamp)
    }

    func advance(by duration: CFTimeInterval) {
        guard let monitorId, velocity != .zero else { return }
        onTick?(monitorId, CGVector(dx: velocity.dx * CGFloat(duration), dy: velocity.dy * CGFloat(duration)))
    }
}

@MainActor
final class OverviewDragSession {
    private weak var overview: OverviewController?
    private let projection: OverviewViewportProjection
    private let overviewSnapshot: OverviewSnapshot
    private let windowSession: OverviewWindowSession
    private let structuralActions: OverviewStructuralActions
    private let mutationSession: OverviewMutationSession
    private struct Payload: ~Copyable {
        var session: OverviewStructuralActions.DragSession?
        var placements = OverviewPlacements()
    }

    private struct Hold {
        let workspaceId: WorkspaceDescriptor.ID
        let cancel: () -> Void
        var isDone = false
    }

    private static let holdTime: TimeInterval = 0.55
    private var payload = Payload()
    private var hold: Hold?
    private var viewBeforeHold: OverviewViewportProjection.View?
    private var lastPointer = CGPoint.zero
    var scheduleHold: (@escaping @MainActor () -> Void) -> () -> Void = { action in
        let item = DispatchWorkItem { MainActor.assumeIsolated(action) }
        DispatchQueue.main.asyncAfter(deadline: .now() + holdTime, execute: item)
        return { item.cancel() }
    }

    let autoScroll = OverviewDragAutoScroll()

    private var state: OverviewState {
        overview?.state ?? .closed
    }

    private var windowFacts: OverviewWindowFacts {
        structuralActions.windowFacts
    }

    var isActive: Bool {
        payload.session != nil
    }

    var draggedHandle: WindowHandle? {
        payload.session?.handle
    }

    init(
        projection: OverviewViewportProjection,
        snapshot: OverviewSnapshot,
        windowSession: OverviewWindowSession,
        structuralActions: OverviewStructuralActions,
        mutationSession: OverviewMutationSession
    ) {
        self.projection = projection
        overviewSnapshot = snapshot
        self.windowSession = windowSession
        self.structuralActions = structuralActions
        self.mutationSession = mutationSession
    }

    func layout(on id: Monitor.ID) -> OverviewLayout? {
        projection.layoutsByMonitor[id]
    }

    func connect(overview: OverviewController) {
        self.overview = overview
        autoScroll.onTick = { [weak self] monitorId, delta in
            self?.autoScrollStep(on: monitorId, by: delta)
        }
    }

    func reset() {
        autoScroll.stop()
        endHold()
        viewBeforeHold = nil
        payload = Payload()
        windowSession.endDragPreview()
    }

    private func autoScrollStep(on monitorId: Monitor.ID, by delta: CGVector) {
        guard payload.session != nil, case .open = state, projection.adjustScrollOffset(by: delta, on: monitorId)
        else {
            autoScroll.stop()
            return
        }
        aim(at: autoScroll.pointer, on: monitorId)
        updateWindowDisplays()
    }

    private func aim(at point: CGPoint, on monitorId: Monitor.ID) {
        let target = resolveDragTarget(at: point, on: monitorId)
        guard layout(on: monitorId)?.dragTarget != target else { return }
        updateFeedback(target)
        projection.setDragTarget(target, for: monitorId)
    }

    private func updateWindowDisplays() {
        windowSession.updateWindowDisplays(state: state, update: .immediate)
    }

    func beginDrag(on monitorId: Monitor.ID, handle: WindowHandle, startPoint: CGPoint) {
        guard case .open = state,
              !mutationSession.isTransferring
        else {
            return
        }
        guard let entry = windowFacts.visibleManagedEntry(for: handle),
              windowFacts.isStructurallyMutable(entry)
        else { return }

        if entry.mode == .tiling, !structuralActions.movableTile(handle, in: entry.workspaceId) { return }
        projection.activeInteractionMonitorId = monitorId
        payload.session = OverviewStructuralActions.DragSession(handle: handle, workspaceId: entry.workspaceId)
        refreshPlacements()

        if let data = overviewSnapshot.windows[handle] {
            windowSession.beginDragPreview(
                for: handle,
                data: data,
                cursorLocation: projection.globalPoint(from: startPoint, on: monitorId)
            )
        }
        updateDrag(on: monitorId, at: startPoint, initial: true)
        updateWindowDisplays()
    }

    func updateDrag(on originMonitorId: Monitor.ID, at originPoint: CGPoint, initial: Bool = false) {
        guard case .open = state else {
            cancelDrag()
            return
        }
        guard payload.session != nil else { return }
        let (monitorId, point) = projection.pointerLocation(from: originPoint, on: originMonitorId)
        let previousMonitorId = projection.activeInteractionMonitorId
        projection.activeInteractionMonitorId = monitorId
        lastPointer = point
        windowSession.updateDragPreviewPosition(cursorLocation: projection.globalPoint(from: point, on: monitorId))

        let holds = updateHold(at: point, on: monitorId)
        let target = resolveDragTarget(at: point, on: monitorId)
        let currentTarget = layout(on: monitorId)?.dragTarget
        let changed = previousMonitorId != monitorId || target != currentTarget
        if initial || changed || holds { updateFeedback(target) }
        if changed {
            projection.setDragTarget(target, for: monitorId)
            if !initial {
                if previousMonitorId == monitorId {
                    windowSession.updateDropTargets()
                } else {
                    updateWindowDisplays()
                }
            }
        }
        autoScroll.update(
            monitorId: monitorId,
            pointer: point,
            velocity: layout(on: monitorId).map {
                OverviewLayoutCalculator.dragAutoScrollVelocity(pointer: point, layout: $0)
            } ?? .zero
        )
    }

    func endDrag(on originMonitorId: Monitor.ID, at originPoint: CGPoint) {
        guard case .open = state else {
            cancelDrag()
            return
        }
        guard let session = payload.session else { return }
        autoScroll.stop()
        let (monitorId, point) = projection.pointerLocation(from: originPoint, on: originMonitorId)
        projection.activeInteractionMonitorId = monitorId
        windowSession.updateDragPreviewPosition(cursorLocation: projection.globalPoint(from: point, on: monitorId))

        let target = resolveDragTarget(at: point, on: monitorId)
        finish()
        guard let target, let mutation = mutationSession.place(session, at: target) else {
            windowSession.updateWindowDisplays(state: state, update: .viewport)
            return
        }
        overview?.announce(mutation)
    }

    private func finish() {
        autoScroll.stop()
        endHold()
        projection.clearDragTargets()
        payload = Payload()
        windowSession.endDragPreview()
        guard let viewBeforeHold else { return }
        self.viewBeforeHold = nil
        projection.restore(viewBeforeHold, keepingSelection: true)
    }

    func cancelDrag() {
        finish()
        updateWindowDisplays()
    }

    private func updateHold(at point: CGPoint, on monitorId: Monitor.ID) -> Bool {
        let workspaceId = layout(on: monitorId)?.workspaceToHoldOver(at: point)
        guard workspaceId != hold?.workspaceId else { return false }
        endHold()
        guard let workspaceId else { return true }
        hold = Hold(workspaceId: workspaceId, cancel: scheduleHold { [weak self] in
            self?.comeCloser(to: workspaceId, on: monitorId)
        })
        return true
    }

    private func endHold() {
        hold?.cancel()
        hold = nil
    }

    private func comeCloser(to workspaceId: WorkspaceDescriptor.ID, on monitorId: Monitor.ID) {
        guard payload.session != nil, case .open = state, hold?.workspaceId == workspaceId else { return }
        hold?.isDone = true
        if viewBeforeHold == nil { viewBeforeHold = projection.view }
        guard projection.visit(workspaceId, on: monitorId) else { return }
        refreshPlacements()
        aim(at: lastPointer, on: monitorId)
        windowSession.updateWindowDisplays(state: state, update: .viewport)
    }

    private func updateFeedback(_ target: OverviewDragTarget?) {
        let resolution = payload.placements.resolution(for: target)
        let hint = resolution.target != nil && hold?.isDone == false ? " · hold to come closer" : ""
        windowSession.updateDragPreviewFeedback(resolution.label + hint, isValid: resolution.target != nil)
    }

    private func resolveDragTarget(at point: CGPoint, on monitorId: Monitor.ID) -> OverviewDragTarget? {
        resolveDragTarget(at: point, on: monitorId, using: payload)
    }

    private func resolveDragTarget(
        at point: CGPoint, on monitorId: Monitor.ID, using payload: borrowing Payload
    ) -> OverviewDragTarget? {
        guard let session = payload.session,
              let entry = structuralActions.windowFacts.visibleManagedEntry(for: session.handle),
              entry.workspaceId == session.workspaceId,
              structuralActions.windowFacts.isStructurallyMutable(entry),
              let layout = projection.layoutsByMonitor[monitorId]
        else { return nil }
        if entry.mode == .floating {
            guard let monitor = structuralActions.wmController?.workspaceManager.monitor(byId: monitorId),
                  let frame = structuralActions.windowFacts.floatingPreviewFrame(for: entry)
                  ?? overviewSnapshot.windows[session.handle]?.frame else { return nil }
            return layout.resolveFloatingDrop(at: point, size: frame.size, monitor: monitor)
        }
        return layout.resolveTiledDrop(at: point, draggedHandle: session.handle, placements: payload.placements)
    }

    func refreshPlacements() {
        guard let session = payload.session else { return }
        payload.placements = OverviewPlacements()
        for layout in projection.layoutsByMonitor.values {
            payload.placements.append(
                layout: layout, draggedHandle: session.handle, sourceWorkspaceId: session.workspaceId,
                actions: structuralActions
            )
        }
    }
}
