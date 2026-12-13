// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin

struct InactiveDimmingEligibility {
    let ownProcess = getpid()
    private var transitioning: [UInt32] = []
    private var displays: [(workspace: WorkspaceDescriptor.ID, dims: Bool)] = []
    private var hiddenApps: Set<pid_t> = []

    @MainActor
    mutating func prepare(_ manager: WorkspaceManager, configuration: InactiveDimmingConfiguration) {
        transitioning.removeAll(keepingCapacity: true)
        if !manager.nativeFullscreenRecordsByOriginalToken.isEmpty {
            for record in manager.nativeFullscreenRecordsByOriginalToken.values
                where manager.hasPendingNativeFullscreenTransition(for: record.currentToken)
            {
                if let id = UInt32(exactly: record.currentToken.windowId) { transitioning.append(id) }
            }
        }
        displays.removeAll(keepingCapacity: true)
        let anyFullscreen = !manager.spaceTopology.fullscreenSpaceIds.isEmpty
        for (monitorId, workspaceId) in manager.visibleWorkspaceMap() {
            guard let monitor = manager.monitor(byId: monitorId) else { continue }
            let fullscreen = anyFullscreen && manager.spaceTopology.isDisplayShowingFullscreenSpace(on: monitor) == true
            displays.append((workspaceId, !fullscreen && configuration.dims(on: monitor)))
        }
        hiddenApps = manager.hiddenAppPIDs
    }

    func classify(_ entry: borrowing WindowState) -> (visible: Bool, eligible: Bool) {
        var shown = false
        var dims = false
        for position in displays.indices where displays[position].workspace == entry.workspaceId {
            shown = true
            dims = displays[position].dims
            break
        }
        guard entry.isModelVisible(workspaceShown: shown, appHidden: hiddenApps.contains(entry.pid)) else {
            return (false, false)
        }
        guard dims else { return (true, false) }
        return (true, isEligible(entry))
    }

    @MainActor
    func isVisible(_ token: WindowToken, in manager: WorkspaceManager) -> Bool {
        manager.windowQueries.withEntry(token) { classify($0).visible } == true
    }

    private func isEligible(_ entry: borrowing WindowState) -> Bool {
        guard entry.layoutReason == .standard, entry.pid != ownProcess,
              !entry.ruleEffects.exemptFromInactiveDimming,
              entry.managedReplacementMetadata?.isUtilityWindow != true
        else { return false }
        if !transitioning.isEmpty, transitioning.contains(UInt32(truncatingIfNeeded: entry.windowId)) { return false }
        return true
    }
}
