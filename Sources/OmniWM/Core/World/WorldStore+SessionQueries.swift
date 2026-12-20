// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension WorldStore {
    func snapshotAfterPlan(
        _ plan: ActionPlan,
        for event: WMEvent,
        from base: ReconcileSnapshot,
        windowsUnchanged: Bool,
        rebuild: () -> ReconcileSnapshot
    ) -> ReconcileSnapshot {
        guard windowsUnchanged, !event.mutatesSnapshotAfterPlan else { return rebuild() }
        guard plan.mutatesRuntimeState else { return base }
        guard event.reconcileDomain == .focus || event.reconcileDomain == .viewport,
              plan.topologyTransition == nil, plan.restoreRefresh == nil, plan.persistedHydration == nil
        else { return rebuild() }
        return ReconcileSnapshot(
            topologyProfile: base.topologyProfile,
            focusSession: focus,
            windows: base.windows,
            viewports: viewports
        )
    }

    func layoutTopology(for workspaceId: WorkspaceDescriptor.ID) -> LayoutTopology {
        switch activeLayoutResolver?(workspaceId) {
        case .dwindle:
            return LayoutTopology(dwindleFullscreenTokens: dwindleEngine?.fullscreenTokens(in: workspaceId) ?? [])
        case .niri,
             nil:
            return LayoutTopology(columns: niriEngine?.topologyColumns(in: workspaceId) ?? [])
        }
    }

    func isAppHidden(pid: pid_t) -> Bool {
        hiddenAppPIDs.contains(pid)
    }

    func scratchpadIndex(for token: WindowToken) -> ScratchpadIndex? {
        scratchpads.membersBySlot.first { $0.value.contains(token) }?.key
    }
}
