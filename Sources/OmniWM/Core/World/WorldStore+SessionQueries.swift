// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension WorldStore {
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
