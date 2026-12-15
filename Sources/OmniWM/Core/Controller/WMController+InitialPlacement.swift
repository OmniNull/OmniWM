// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

struct InitialPlacementContext {
    let rung: WorkspacePlacementRung
    let anchor: InitialTabAnchor?

    init(_ rung: WorkspacePlacementRung, captured: borrowing WindowCreatePlacementContext) {
        self.rung = rung
        anchor = captured.initialPlacementAnchor
    }

    func tabAnchor(for window: WindowToken, in workspaceId: WorkspaceDescriptor.ID) -> WindowToken? {
        guard let anchor, anchor.workspaceId == workspaceId,
              anchor.activatingPID == nil || anchor.activatingPID == window.pid else { return nil }
        return anchor.token
    }
}

struct InitialWindowPlacement {
    let workspaceId: WorkspaceDescriptor.ID
    let niri: NiriInitialPlacement?
}

extension WMController {
    func initialPlacement(
        for token: WindowToken,
        metadata: borrowing ManagedReplacementMetadata,
        context: borrowing InitialPlacementContext,
        resolvedMonitorId: inout Monitor.ID?
    ) -> InitialWindowPlacement? {
        guard !initialPlacementPolicies.isEmpty, metadata.mode == .tiling,
              context.rung != .existingEntry, context.rung != .structuralReplacement, context.rung != .trackedParent
        else { return nil }
        guard let index = matchingInitialPlacement(for: metadata, resolvedMonitorId: &resolvedMonitorId) else {
            return nil
        }
        let policy = initialPlacementPolicies.decision(at: index)
        let manager = workspaceManager
        let originalWorkspace = metadata.workspaceId
        let topology = manager.spaceTopology
        guard !topology.isWindowOnFullscreenSpace(token.windowId),
              !topology.isWindowOnKnownInactiveSpace(token.windowId),
              !manager.isAppHidden(pid: token.pid)
        else { return nil }

        let workspaceId: WorkspaceDescriptor.ID
        let redirectedMonitorId: Monitor.ID?
        if let name = policy.workspace, context.rung != .workspaceRule {
            guard let destination = manager.workspaceId(named: name)
                ?? settings.workspaces.rawName(matchingPlacementDisplayName: name).flatMap(manager.workspaceId(named:)),
                let monitor = manager.monitor(for: destination),
                topology.isDisplayShowingFullscreenSpace(on: monitor) != true
            else { return nil }
            workspaceId = destination
            redirectedMonitorId = monitor.id
        } else {
            workspaceId = originalWorkspace
            redirectedMonitorId = nil
        }

        let niri: NiriInitialPlacement?
        if let action = policy.niri, action.otherwise != .default || action.atCountAction != .default,
           manager.activeLayoutKind(for: workspaceId) == .niri
        {
            let anchor = context.tabAnchor(for: token, in: workspaceId)
            niri = NiriInitialPlacement(workspaceId: workspaceId, action: action, anchor: anchor)
        } else {
            niri = nil
        }
        guard workspaceId != originalWorkspace || niri != nil else { return nil }
        guard !manager.hasPreparedAdmissionRestore(for: token, metadata: metadata) else { return nil }
        if let redirectedMonitorId { resolvedMonitorId = redirectedMonitorId }
        return InitialWindowPlacement(workspaceId: workspaceId, niri: niri)
    }

    private func matchingInitialPlacement(
        for metadata: borrowing ManagedReplacementMetadata, resolvedMonitorId: inout Monitor.ID?
    ) -> Int? {
        if !initialPlacementPolicies.needsWorkspaceName, !initialPlacementPolicies.needsDisplayName {
            return initialPlacementPolicies.firstBundleIndex(bundleId: metadata.bundleId)
        }
        let manager = workspaceManager
        if initialPlacementPolicies.needsDisplayName {
            resolvedMonitorId = manager.monitorId(for: metadata.workspaceId)
        }
        let workspaceId = initialPlacementPolicies.needsWorkspaceName ? metadata.workspaceId : nil
        let monitorId = resolvedMonitorId
        return manager.workspaceCatalog.withPlacementName(workspaceId, bundleId: metadata.bundleId) { name, bundleId in
            settings.workspaces.firstInitialPlacementIndex(
                in: initialPlacementPolicies, bundleId: bundleId, workspaceName: name,
                monitorId: monitorId, monitors: manager.monitors.span
            )
        }
    }
}
