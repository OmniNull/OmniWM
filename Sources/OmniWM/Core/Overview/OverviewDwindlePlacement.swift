// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct OverviewDwindleFit {
    let engine: DwindleLayoutEngine
    let workspace: WorkspaceDescriptor.ID
    let incoming: CGSize
    let gap: CGFloat
    let area: CGSize
    let excluded: Set<WindowToken>

    @MainActor
    init?(
        controller: WMController,
        handle: WindowHandle,
        source: WorkspaceDescriptor.ID,
        destination: WorkspaceDescriptor.ID
    ) {
        let manager = controller.workspaceManager
        guard let engine = controller.dwindleEngine, engine.interactiveMove == nil, engine.interactiveResize == nil,
              manager.activeLayoutKind(for: destination) == .dwindle,
              let monitor = manager.monitorForWorkspace(destination),
              !engine.visibleTiles(in: destination).fullscreen
        else { return nil }
        let refresh = controller.layoutRefreshController
        let area = refresh.buildMonitorSnapshot(for: monitor).workingFrame.size
        let bounds = (workArea: area, cappedAxes: monitor.neighborAxes(among: manager.monitors))
        var minimum = refresh.cachedLayoutConstraints(for: handle.id, bounds: bounds).minSize
        let stored = controller.niriEngine?.findNode(for: handle, in: source)?.constraints.minSize
            ?? engine.constraints(for: handle.id).minSize
        minimum.width = max(minimum.width, stored.width)
        minimum.height = max(minimum.height, stored.height)
        guard minimum.width <= area.width, minimum.height <= area.height else { return nil }
        self.engine = engine
        workspace = destination
        self.area = area
        incoming = minimum
        gap = controller.resolvedDwindleSettings(for: monitor).innerGap
        var excluded = engine.excludedTokens(in: destination)
        if source == destination { excluded.insert(handle.id) }
        self.excluded = excluded
    }

    func unchangedSide(of moved: WindowToken, beside target: WindowToken) -> Direction? {
        guard let node = engine.findNode(for: moved, in: workspace), node.tile?.members.count == 1,
              let parent = node.parent, parent.splitRatio == 1,
              node.sibling() === engine.findNode(for: target, in: workspace) else { return nil }
        let first = node.isFirstChild(of: parent)
        return parent.splitOrientation == .horizontal ? (first ? .left : .right) : (first ? .down : .up)
    }

    func axes(beside token: WindowToken) -> (horizontal: Bool, vertical: Bool) {
        guard !excluded.contains(token), let node = engine.findNode(for: token, in: workspace),
              let tile = node.tile, tile.member(for: token)?.isFullscreen == false
        else { return (false, false) }
        var space = area
        var child = node
        while let parent = child.parent {
            if let sibling = child.sibling(), engine.subtreeHasVisibleMember(sibling, excluding: excluded) {
                let peer = engine.computeProjectedMinSizeForSubtree(
                    sibling, boundaryEdges: .all, excludedTokens: excluded, innerGap: gap
                )
                guard peer.width <= space.width, peer.height <= space.height else { return (false, false) }
                if parent.splitOrientation == .horizontal {
                    space.width -= peer.width + gap
                } else {
                    space.height -= peer.height + gap
                }
            }
            child = parent
        }
        let minimum = engine.minimumSize(for: tile, excluding: excluded)
        return (
            minimum.width + gap + incoming.width <= space.width && max(minimum.height, incoming.height) <= space.height,
            minimum.height + gap + incoming.height <= space.height && max(minimum.width, incoming.width) <= space.width
        )
    }
}

extension OverviewStructuralActions {
    func movableTile(_ handle: WindowHandle, in workspace: WorkspaceDescriptor.ID) -> Bool {
        guard let wmController, let entry = windowFacts.visibleManagedEntry(for: handle),
              entry.workspaceId == workspace, entry.mode == .tiling, windowFacts.isStructurallyMutable(entry),
              !wmController.isManagedWindowSuspendedForNativeFullscreen(handle.id)
        else { return false }
        switch wmController.workspaceManager.activeLayoutKind(for: workspace) {
        case .niri:
            guard let engine = wmController.niriEngine, let node = engine.findNode(for: handle, in: workspace)
            else { return false }
            return !node.isFullscreen && !engine.isExcludedFromProjection(handle.id, in: workspace)
        case .dwindle:
            guard let engine = wmController.dwindleEngine else { return false }
            return engine.containsWindow(handle.id, in: workspace)
                && !engine.excludedTokens(in: workspace).contains(handle.id)
                && !engine.isWindowFullscreen(handle.id, in: workspace)
        }
    }

    func workspacePlacement(
        for session: DragSession, in destination: WorkspaceDescriptor.ID
    ) -> DwindleTransferPlacement? {
        guard let controller = wmController else { return nil }
        let manager = controller.workspaceManager
        guard manager.activeLayoutKind(for: destination) == .dwindle else { return .defaultPlacement }
        guard let fit = OverviewDwindleFit(
            controller: controller, handle: session.handle, source: session.workspaceId, destination: destination
        ) else { return nil }
        let engine = fit.engine
        if engine.windowCount(in: destination) == 0 { return .defaultPlacement }
        func beside(_ token: WindowToken) -> DwindleTransferPlacement? {
            guard let handle = manager.handle(for: token), movableTile(handle, in: destination),
                  !engine.isInactiveGroupMember(token, in: destination) else { return nil }
            let axes = fit.axes(beside: token)
            if axes.horizontal { return .beside(token, .right) }
            return axes.vertical ? .beside(token, .down) : nil
        }
        let selected = engine.projectedActiveToken(in: destination)
        if let selected, let placement = beside(selected) { return placement }
        for entry in manager.entries(in: destination) where entry.token != selected {
            if let placement = beside(entry.token) { return placement }
        }
        return nil
    }

    func moveDwindle(
        _ handle: WindowHandle, direction: Direction, in workspace: WorkspaceDescriptor.ID, swapping: Bool
    ) -> StructuralMutationOutcome {
        guard let controller = wmController, movableTile(handle, in: workspace), let engine = controller.dwindleEngine,
              engine.interactiveMove == nil, engine.interactiveResize == nil else { return .unchanged }
        let handler = controller.dwindleLayoutHandler
        let outcome = controller.workspaceManager.withEngineMutationScope(in: workspace, source: .command) {
            let before = engine.layoutSnapshot(in: workspace, focused: handle.id)
            let outcome = swapping
                ? engine.swapLeafTile(of: handle.id, toward: direction, in: workspace)
                : handler.moveTile(handle.id, direction: direction, in: workspace, engine: engine).outcome
            engine.recordLayoutChange(in: workspace, since: consume before)
            return outcome
        }
        switch outcome {
        case .movedWithinWorkspace:
            return .changed(StructuralMutation(
                sourceWorkspaceId: workspace, destinationWorkspaceId: workspace, selectedHandle: handle,
                scrollWorkspaceId: nil
            ))
        case .atWorkspaceEdge: return .atWorkspaceEdge
        case .blocked: return .unchanged
        }
    }

    func insertDwindle(
        session: DragSession,
        destination: WorkspaceDescriptor.ID,
        beside target: WindowHandle,
        direction: Direction
    ) -> DragMutationOutcome {
        let handle = session.handle
        let source = session.workspaceId
        guard let controller = wmController, handle !== target,
              movableTile(handle, in: source), movableTile(target, in: destination),
              let fit = OverviewDwindleFit(
                  controller: controller, handle: handle, source: source, destination: destination
              )
        else { return .unchanged }
        let axes = fit.axes(beside: target.id)
        guard direction.dwindleOrientation == .horizontal ? axes.horizontal : axes.vertical,
              fit.unchangedSide(of: handle.id, beside: target.id) != direction else { return .unchanged }
        if source != destination {
            guard case let .changed(mutation) = controller.workspaceNavigationHandler.moveWindow(
                handle: handle,
                toWorkspaceId: destination,
                dwindlePlacement: .beside(target.id, direction)
            ) else { return .unchanged }
            return .changed(mutation)
        }
        let engine = fit.engine
        return controller.workspaceManager.withEngineMutationScope(in: source, source: .mouse) {
            let before = engine.layoutSnapshot(in: source, focused: handle.id)
            if let tile = engine.tile(containing: handle.id, in: source), tile.members.count > 1 {
                guard let member = engine.detachForTransfer(token: handle.id, wholeTile: false, from: source)
                else { return .unchanged }
                engine.attachTransferredTile(member, placement: .beside(target.id, direction), in: source)
            } else {
                guard engine.insertLeafTile(of: handle.id, beside: target.id, direction: direction, in: source)
                else { return .unchanged }
            }
            engine.recordLayoutChange(in: source, since: consume before)
            return .changed(StructuralMutation(
                sourceWorkspaceId: source, destinationWorkspaceId: source,
                selectedHandle: handle, scrollWorkspaceId: nil
            ))
        }
    }
}
