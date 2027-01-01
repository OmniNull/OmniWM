// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct OverviewPlacementHistory {
    private enum Peer {
        case niri(NiriLayoutSnapshot)
        case dwindle(DwindleLayoutHistoryEntry)
    }

    struct Step {
        let mutation: StructuralMutation
        let floating: (before: CGRect, after: CGRect)?
    }

    private var steps: [Step] = []
    private var cursor = 0
    private var undoneSources: [Peer?] = []

    mutating func record(_ mutation: StructuralMutation, floating: (before: CGRect, after: CGRect)?) {
        undoneSources.removeAll(keepingCapacity: true)
        steps.removeSubrange(cursor...)
        if steps.count == min(NiriLayoutHistory.limit, DwindleLayoutHistory.limit) {
            steps.removeFirst()
        }
        steps.append(Step(mutation: mutation, floating: floating))
        cursor = steps.count
    }

    @MainActor
    mutating func next(redo: Bool, controller: WMController) -> Step? {
        while true {
            let index = redo ? cursor : cursor - 1
            guard steps.indices.contains(index) else { return nil }
            let step = steps[index]
            let handle = step.mutation.selectedHandle
            if controller.workspaceManager.handle(for: handle.id) === handle { return step }
            steps.remove(at: index)
            if !redo { cursor -= 1 }
            let source = step.mutation.sourceWorkspaceId
            let destination = step.mutation.destinationWorkspaceId
            guard step.floating == nil else { continue }
            _ = Self.takeEntry(in: destination, redo: redo, controller: controller)
            if source != destination {
                if redo { _ = undoneSources.popLast() }
                else { _ = Self.takeEntry(in: source, redo: false, controller: controller) }
            }
        }
    }

    @MainActor
    private static func takeEntry(
        in workspace: WorkspaceDescriptor.ID, redo: Bool, controller: WMController
    ) -> Peer? {
        switch controller.workspaceManager.activeLayoutKind(for: workspace) {
        case .niri:
            return controller.niriEngine?.states[workspace]?.layoutHistory.pop(redo ? .redo : .undo).map(Peer.niri)
        case .dwindle:
            return controller.dwindleEngine?.existingState(for: workspace)?.layoutHistory.pop(redo ? .redo : .undo)
                .map(Peer.dwindle)
        }
    }

    @MainActor
    mutating func didStep(redo: Bool, controller: WMController) {
        let step = steps[redo ? cursor : cursor - 1]
        cursor += redo ? 1 : -1
        let source = step.mutation.sourceWorkspaceId
        guard step.floating == nil, source != step.mutation.destinationWorkspaceId else { return }
        if !redo {
            undoneSources.append(Self.takeEntry(in: source, redo: false, controller: controller))
            return
        }
        switch undoneSources.removeLast() {
        case let .niri(snapshot):
            controller.niriEngine?.states[source]?.layoutHistory.pushUndo(snapshot)
        case let .dwindle(entry):
            controller.dwindleEngine?.existingState(for: source)?.layoutHistory.pushOpposite(of: .redo, entry)
        case nil: break
        }
    }
}

extension OverviewStructuralActions {
    struct ChangeStart {
        let niri: NiriLayoutChangeStart?
        let frame: CGRect?
    }

    func changeStart(
        for handle: WindowHandle, coveringTransfers: Bool, destination: WorkspaceDescriptor.ID? = nil
    ) -> ChangeStart? {
        guard let controller = wmController, let entry = windowFacts.visibleManagedEntry(for: handle),
              windowFacts.isStructurallyMutable(entry)
        else { return nil }
        if entry.mode == .floating {
            return ChangeStart(
                niri: nil,
                frame: windowFacts.floatingPreviewFrame(for: entry)
                    ?? controller.workspaceManager.resolvedFloatingFrame(for: handle.id)
            )
        }
        if let destination, !controller.isNiriStrip(destination) { return ChangeStart(niri: nil, frame: nil) }
        let handler = controller.niriLayoutHandler
        let start = coveringTransfers
            ? handler.layoutChangeStartCoveringEveryNiriWorkspace(in: entry.workspaceId)
            : handler.layoutChangeStart(in: entry.workspaceId, alsoCovering: destination)
        return ChangeStart(niri: start, frame: nil)
    }

    func record(
        _ mutation: StructuralMutation,
        since start: consuming ChangeStart?,
        placedFrame: CGRect? = nil
    ) {
        guard let controller = wmController, let start else { return }
        let manager = controller.workspaceManager
        let token = mutation.selectedHandle.id
        let source = mutation.sourceWorkspaceId
        let destination = mutation.destinationWorkspaceId
        if manager.windowMode(for: token) == .floating {
            guard let frame = start.frame, let after = placedFrame ?? manager.resolvedFloatingFrame(for: token),
                  frame != after || source != destination else { return }
            history.record(mutation, floating: (frame, after))
            return
        }
        if manager.activeLayoutKind(for: source) == .niri, manager.activeLayoutKind(for: destination) == .niri {
            guard controller.niriLayoutHandler.recordLayoutChange(since: start.niri) else { return }
        }
        history.record(mutation, floating: nil)
    }

    func stepHistory(redo: Bool) -> (mutation: StructuralMutation, frame: CGRect?)? {
        guard let controller = wmController,
              let step = history.next(redo: redo, controller: controller) else { return nil }
        let original = step.mutation
        let handle = original.selectedHandle
        let anchor = original.destinationWorkspaceId
        let from = redo ? original.sourceWorkspaceId : anchor
        let to = redo ? anchor : original.sourceWorkspaceId
        let manager = controller.workspaceManager
        guard let entry = windowFacts.visibleManagedEntry(for: handle), entry.workspaceId == from,
              windowFacts.isStructurallyMutable(entry), manager.monitorForWorkspace(to) != nil
        else { return nil }
        var frame: CGRect?
        if let floating = step.floating {
            guard entry.mode == .floating else { return nil }
            if from != to {
                guard controller.workspaceNavigationHandler.moveWindow(handle: handle, toWorkspaceId: to).didMutate
                else { return nil }
            }
            frame = redo ? floating.after : floating.before
        } else {
            guard entry.mode == .tiling else { return nil }
            let changed = switch manager.activeLayoutKind(for: anchor) {
            case .niri:
                controller.niriLayoutHandler.stepLayoutHistory(
                    redo ? .redo : .undo,
                    in: anchor,
                    focus: .overview
                )
            case .dwindle:
                controller.dwindleLayoutHandler.stepLayoutHistory(redo ? .redo : .undo, in: anchor, inOverview: true)
            }
            guard changed, manager.workspace(for: handle.id) == to else { return nil }
        }
        history.didStep(redo: redo, controller: controller)
        return (StructuralMutation(
            sourceWorkspaceId: from, destinationWorkspaceId: to, selectedHandle: handle,
            scrollWorkspaceId: nil, preservesViewport: original.preservesViewport
        ), frame)
    }
}

extension OverviewController {
    func stepPlacementHistory(redo: Bool) -> StructuralMutation? {
        guard case .open = state, !mutationSession.isTransferring, !hasActiveDragSession,
              let change = structuralActions.stepHistory(redo: redo) else { return nil }
        mutationSession.revealAfterHistory(change.mutation)
        mutationSession.completeStructuralMutation(change.mutation, floatingPlacement: change.frame)
        return change.mutation
    }
}
