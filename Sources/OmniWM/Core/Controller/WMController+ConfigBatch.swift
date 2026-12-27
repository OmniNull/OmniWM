// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#if OMNIWM_SCRIPT_ARC_AUDIT
    import ScriptARCCounters
#endif

extension WMController {
    func performConfigScriptBatch(
        _ request: borrowing ConfigScriptBatchRequest, target: ConfigScriptTarget
    ) throws(ConfigScriptDispatchRefusal) -> ExternalCommandResult {
        #if OMNIWM_SCRIPT_ARC_AUDIT
            script_arc_batch_checkpoint(0)
            defer { script_arc_batch_checkpoint(4) }
        #endif
        let plan: NiriBatchPlan
        do throws(NiriBatchRefusal) {
            plan = try prepareConfigScriptBatch(request, target: target)
            if eventIntake.hasPendingEvents,
               let index = eventIntake.firstQueuedClose(in: request.rows.map(\.id.token))
            {
                throw NiriBatchRefusal(row: index + 1, reason: "a close is queued for this window")
            }
        } catch {
            throw ConfigScriptDispatchRefusal(reason: "row \(error.row): \(error.reason)")
        }
        guard workspaceManager.commitNiriBatch(plan) else {
            let row = plan.edits.first?.row.number ?? 1
            throw ConfigScriptDispatchRefusal(reason: "row \(row): the window layout changed")
        }
        guard !plan.edits.isEmpty else { return .noChange }
        layoutRefreshController.requestLayoutCommandRelayout(affectedWorkspaceIds: plan.workspaceIds)
        return .executed
    }

    private func prepareConfigScriptBatch(
        _ request: borrowing ConfigScriptBatchRequest, target: ConfigScriptTarget
    ) throws(NiriBatchRefusal) -> NiriBatchPlan {
        let manager = workspaceManager
        let seq = manager.worldSeq
        guard target.sessionID == scriptSession.identity else {
            throw .init(row: 1, reason: "the request belongs to an earlier session")
        }
        if let automationRefusal {
            let reason = automationRefusal == .ignoredOverview ? "Overview is open" : "OmniWM is disabled"
            throw .init(row: 1, reason: reason)
        }
        guard let engine = niriEngine else { throw .init(row: 1, reason: "a Niri layout is required") }
        var resolved: [NiriBatchRow] = []
        var monitors: [WorkspaceDescriptor.ID: Monitor.ID] = [:]
        resolved.reserveCapacity(request.rows.count)
        for (index, row) in request.rows.enumerated() {
            if let fact = try resolveBatchRow(row, number: index + 1, engine: engine, monitors: &monitors) {
                resolved.append(fact)
            }
        }
        #if OMNIWM_SCRIPT_ARC_AUDIT
            script_arc_batch_checkpoint(1)
        #endif
        let plan = try engine.planBatch(resolved, seq: seq, manager: manager)
        #if OMNIWM_SCRIPT_ARC_AUDIT
            script_arc_batch_checkpoint(2)
        #endif
        return plan
    }

    private func resolveBatchRow(
        _ row: borrowing ConfigScriptBatchRequest.Row, number: Int, engine: NiriLayoutEngine,
        monitors: inout [WorkspaceDescriptor.ID: Monitor.ID]
    ) throws(NiriBatchRefusal) -> NiriBatchRow? {
        let manager = workspaceManager
        let (session, token) = row.id
        guard session == scriptSession.identity else { throw .init(row: number, reason: "the window ID is stale") }
        guard let entry = manager.entry(for: token)
        else { throw .init(row: number, reason: "the window is unavailable") }
        let source = entry.workspaceId
        if let expected = row.fromWorkspaceId, expected != source {
            throw .init(row: number, reason: "the window is no longer in its expected source workspace")
        }
        try requireBatchWindow(entry, number: number)
        guard let node = engine.findNode(for: token, in: source), !node.isFullscreen,
              let column = node.parent as? NiriContainer, column.parent === engine.root(for: source),
              !engine.hasBatchNodeOutside(token, workspace: source),
              !engine.projectionExclusions(in: source).contains(token)
        else { throw .init(row: number, reason: "the window's Niri layout is unavailable") }
        let destination: WorkspaceDescriptor.ID
        let slot: Int?
        switch row.action {
        case let .moveToWorkspace(id): (destination, slot) = (id, nil)
        case let .placeInOwnColumn(index): (destination, slot) = (source, index)
        }
        _ = try batchMonitor(for: source, number: number, engine: engine, monitors: &monitors)
        if destination == source, slot == nil { return nil }
        let monitor = try batchMonitor(for: destination, number: number, engine: engine, monitors: &monitors)
        let assignment = try batchAssignment(entry, to: destination, monitor: monitor, number: number)
        return NiriBatchRow(
            number: number, token: token, node: node.id, column: column.id, source: source, destination: destination,
            slot: slot, sizing: engine.containerSizingState(for: column), assignment: assignment
        )
    }

    private func requireBatchWindow(_ entry: borrowing WindowState, number: Int) throws(NiriBatchRefusal) {
        let manager = workspaceManager
        let token = entry.token
        let topology = manager.spaceTopology
        if entry.mode != .tiling { throw .init(row: number, reason: "the window is floating") }
        if entry.hiddenState?.isScratchpad == true || manager.scratchpadIndex(for: token) != nil {
            throw .init(row: number, reason: "the window is in the scratchpad")
        }
        if entry.layoutReason == .nativeFullscreen || manager.nativeFullscreenRecord(for: token) != nil
            || topology.isWindowOnFullscreenSpace(token.windowId)
        {
            throw .init(row: number, reason: "the window is fullscreen")
        }
        if entry.observedState.isMinimized { throw .init(row: number, reason: "the window is minimized") }
        if manager.isWindowSuppressedByMacOS(entry) { throw .init(
            row: number,
            reason: "the window is hidden or withdrawn"
        ) }
        if entry.target
            .hostedMetadata != nil { throw .init(row: number, reason: "the window belongs to a hosted family") }
        if topology.isWindowOnKnownInactiveSpace(entry.windowId) {
            throw .init(row: number, reason: "the window is on an inactive macOS Space")
        }
        if axEventHandler.hasPendingWindowClose(token, workspaceId: entry.workspaceId) {
            throw .init(row: number, reason: "a close is queued for this window")
        }
    }

    private func batchAssignment(
        _ entry: WindowState, to destination: WorkspaceDescriptor.ID,
        monitor: Monitor.ID, number: Int
    ) throws(NiriBatchRefusal) -> NiriBatchRow.Assignment? {
        guard entry.workspaceId != destination else { return nil }
        let token = entry.token
        let focus = workspaceManager.focusSession
        guard focus.selectedManagedToken != token, focus.nativeFocusOwner.managedToken != token,
              focus.nativeFocusOwner.externalToken != token, focus.pendingManagedFocus.token != token
        else { throw .init(
            row: number,
            reason: "the batch cannot move the focused window or a window about to get focus"
        ) }
        return NiriBatchRow.Assignment(
            observed: StateReducer.baseObservedState(from: entry, workspaceId: destination, monitorId: monitor),
            desired: StateReducer.baseDesiredState(
                from: entry, workspaceId: destination, monitorId: monitor, mode: .tiling
            )
        )
    }

    private func batchMonitor(
        for workspace: WorkspaceDescriptor.ID, number: Int, engine: NiriLayoutEngine,
        monitors: inout [WorkspaceDescriptor.ID: Monitor.ID]
    ) throws(NiriBatchRefusal) -> Monitor.ID {
        if let found = monitors[workspace] { return found }
        let manager = workspaceManager
        guard manager.descriptor(for: workspace) != nil else {
            throw .init(row: number, reason: "the source or destination workspace ID is unknown")
        }
        guard manager.activeLayoutKind(for: workspace) == .niri, let monitor = manager.monitor(for: workspace) else {
            throw .init(row: number, reason: "the source and destination need Niri workspaces assigned to a display")
        }
        let topology = manager.spaceTopology
        if !topology.displays.isEmpty, topology.isDisplayShowingFullscreenSpace(on: monitor) == true {
            throw .init(row: number, reason: "the workspace is on a fullscreen display")
        }
        if batchInteractionAffects(workspace, on: monitor.id, engine: engine) {
            throw .init(row: number, reason: "a gesture, drag, swipe or resize affects the workspace")
        }
        monitors[workspace] = monitor.id
        return monitor.id
    }

    private func batchInteractionAffects(
        _ workspace: WorkspaceDescriptor.ID, on monitor: Monitor.ID, engine: NiriLayoutEngine
    ) -> Bool {
        let manager = workspaceManager
        func touches(_ active: WorkspaceDescriptor.ID?) -> Bool {
            guard let active else { return false }
            return active == workspace || manager.monitorId(for: active) == monitor
        }

        if manager.animationDriver.hasGesture(in: workspace)
            || layoutRefreshController.workspaceSwipe.flights[monitor] != nil { return true }
        if touches(engine.interactiveResize?.workspaceId) || touches(engine.interactiveMove?.workspaceId)
            || touches(engine.liveColumnMove?.workspaceId) || engine
            .isLiveStackDropPending(in: workspace) { return true }
        if let dwindleEngine, touches(dwindleEngine.interactiveMove?.workspaceId)
            || touches(dwindleEngine.interactiveResize?.workspaceId) { return true }
        let mouse = mouseEventHandler
        if mouse.isTrackpadSwipeSessionActive, mouse.state.lockedGestureContext?.monitorId == monitor { return true }
        if touches(mouse.state.nativeCrossDisplayMove?.workspaceId)
            || touches(mouse.liveCrossDisplayMove?.originWorkspaceId)
            || touches(mouse.liveCrossDisplayMove?.workspaceId) { return true }
        if let token = mouse.liveDragSession?.carriedWindow?.token,
           batchPointerWindow(token, isOn: monitor) { return true }
        if let token = mouse.state.nativeTitleBarDrag?.token, batchPointerWindow(token, isOn: monitor),
           mouse.isNativeTitleBarDragUnsettled { return true }
        if let resize = mouse.state.nativeResizeStart, resize.wasDragged, batchPointerWindow(
            resize.token,
            isOn: monitor
        ) {
            return true
        }
        return false
    }

    private func batchPointerWindow(_ token: WindowToken, isOn monitor: Monitor.ID) -> Bool {
        let manager = workspaceManager
        guard let workspace = manager.withEntry(token, { $0.workspaceId }) else { return false }
        return manager.monitorId(for: workspace) == monitor
    }
}
