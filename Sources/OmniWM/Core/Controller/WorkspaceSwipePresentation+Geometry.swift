// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceSwipePresentation {
    func warmPreviews() {
        guard preparation == nil,
              let controller, controller.hasStartedServices,
              controller.motionPolicy.animationsEnabled,
              controller.settings.gestures.workspaceSwipeEnabled || controller.settings.slideWorkspaceSwitchesUntracked,
              !controller.isOverviewOpen(),
              let monitor = controller.monitorForInteraction(),
              flights[monitor.id] == nil,
              let preparation = makePreparation(monitorId: monitor.id, liveFrames: false)
        else { return }
        previewSurface(controller, for: monitor.id).warm(
            source: preparation.source.items,
            destination: (preparation.previous?.items ?? []) + (preparation.next?.items ?? []),
            monitor: preparation.monitor,
            workingFrame: preparation.frame
        )
    }

    func handleInvalidation(workspaceId: WorkspaceDescriptor.ID?, domains: InvalidationDomain) {
        for flight in Array(flights.values) {
            if flight.committing {
                if !participantsAreCurrent(flight) { cancel(flight, reason: "commit-superseded") }
            } else if flight.chained {
                if !participantsAreCurrent(flight) { cancel(flight, reason: "world-invalidated") }
            } else if !domains.isDisjoint(with: .layoutCommit),
                      workspaceId == nil || workspaceId == flight.preparation.source.id
                      || workspaceId == flight.destination.id
            {
                cancel(flight, reason: "world-invalidated")
            }
        }
    }

    func makePreparation(
        monitorId: Monitor.ID, chainedSource: Workspace? = nil, liveFrames: Bool = true
    ) -> Preparation? {
        guard let controller, let monitor = controller.workspaceManager.monitor(byId: monitorId),
              let current = chainedSource.flatMap({ controller.workspaceManager.descriptor(for: $0.id) })
              ?? controller.workspaceManager.activeWorkspaceOrFirst(on: monitorId),
              let source = chainedSource
              ?? makeWorkspace(current.id, monitor: monitor, active: true, liveFrames: liveFrames)
        else { return nil }
        let navigation = controller.workspaceNavigationHandler
        let previous = navigation.swipeTargetWorkspace(
            isNext: false, from: current.id, on: monitorId, createIfNeeded: false
        )
        .flatMap { makeWorkspace($0.id, monitor: monitor, active: false) }
        let next = navigation.swipeTargetWorkspace(isNext: true, from: current.id, on: monitorId, createIfNeeded: false)
            .flatMap { makeWorkspace($0.id, monitor: monitor, active: false) }
        return Preparation(
            monitor: monitor,
            frame: controller.workspaceSwipeFrame(for: monitor),
            source: source,
            previous: previous,
            next: next
        )
    }

    func currentPreparation() -> Preparation? {
        guard let preparation, let controller,
              let monitor = controller.workspaceManager.monitor(byId: preparation.monitor.id),
              monitor.frame == preparation.monitor.frame,
              monitor.visibleFrame == preparation.monitor.visibleFrame,
              controller.workspaceSwipeFrame(for: monitor) == preparation.frame
        else { return nil }
        return Preparation(
            monitor: monitor, frame: preparation.frame, source: preparation.source,
            previous: preparation.previous, next: preparation.next
        )
    }

    func makeWorkspace(
        _ id: WorkspaceDescriptor.ID, monitor: Monitor, active: Bool, liveFrames: Bool = true
    ) -> Workspace? {
        guard let controller, let refreshController else { return nil }
        let entries = controller.workspaceManager.entries(in: id).filter {
            !controller.workspaceManager.isWindowSuppressedByMacOS($0.token)
        }
        guard entries.allSatisfy({ $0.layoutReason == .standard }) else { return nil }
        let frames: [WindowToken: CGRect]
        if controller.workspaceManager.activeLayoutKind(for: id) == .niri {
            frames = refreshController.niriHandler.settledFrames(in: id, visibleOnly: true) ?? [:]
        } else if let engine = controller.dwindleEngine,
                  let snapshot = refreshController.dwindleHandler.makeWorkspaceSnapshot(
                      workspaceId: id, monitor: monitor, resolveConstraints: false, isActiveWorkspace: active
                  )
        {
            let plan = refreshController.dwindleHandler.buildOnDemandLayoutPlan(snapshot: snapshot, engine: engine)
            frames = Dictionary(
                plan.diff.frameChanges.map { ($0.token, $0.frame) },
                uniquingKeysWith: { _, last in last }
            )
        } else {
            frames = [:]
        }
        let live = active && liveFrames
        var items: [WorkspaceSwipePreview.Item] = []
        for entry in entries {
            guard let handle = controller.workspaceManager.handle(for: entry.token) else { return nil }
            let frame: CGRect?
            if entry.mode == .floating {
                frame = live ? controller.liveFrame(for: entry)
                    : controller.workspaceManager.resolvedFloatingFrame(for: entry.token, preferredMonitor: monitor)
            } else if let projected = frames[entry.token] {
                frame = live ? (controller.liveFrame(for: entry) ?? projected) : projected
            } else {
                continue
            }
            guard let frame, !frame.isNull, !frame.isInfinite, frame.width > 0, frame.height > 0 else { return nil }
            if frame.intersects(monitor.visibleFrame) { items.append(.init(handle: handle, frame: frame)) }
        }
        return Workspace(id: id, items: items)
    }

    func participantsAreCurrent(_ flight: Flight) -> Bool {
        guard let controller,
              let monitor = controller.workspaceManager.monitor(byId: flight.preparation.monitor.id),
              monitor.frame == flight.preparation.monitor.frame,
              monitor.visibleFrame == flight.preparation.monitor.visibleFrame,
              !controller.isOverviewOpen(),
              let activeId = controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id,
              activeId == (flight.committing ? flight.destination.id : flight.preparation.source.id)
              || (flight.phase == .committing && activeId == flight.preparation.source.id)
        else { return false }
        let manager = controller.workspaceManager
        let context = manager.monitorResolutionContext()
        func isCurrent(_ workspace: Workspace) -> Bool {
            guard manager.resolvedWorkspaceMonitorId(for: workspace.id, context: context) == monitor.id else {
                return false
            }
            for item in workspace.items {
                guard item.handle.token == item.token,
                      manager.withEntry(item.token, { entry in
                          entry.workspaceId == workspace.id && entry.layoutReason == .standard
                              && !manager.isWindowSuppressedByMacOS(entry)
                      }) == true
                else { return false }
            }
            return true
        }
        return isCurrent(flight.preparation.source) && isCurrent(flight.destination)
    }
}

extension WMController {
    func workspaceSwipeFrame(for monitor: Monitor) -> CGRect {
        let visibleFrame = monitor.visibleFrame
        let layoutFrame = fullscreenLayoutFrame(for: monitor)
        guard !layoutFrame.isEmpty else { return visibleFrame }

        // Keep the top strip reserved by the layout outside both the capture and the sliding panel.
        let top = min(visibleFrame.maxY, layoutFrame.maxY)
        guard top > visibleFrame.minY else { return visibleFrame }
        return CGRect(
            x: visibleFrame.minX, y: visibleFrame.minY,
            width: visibleFrame.width, height: top - visibleFrame.minY
        )
    }
}
