// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WMController {
    var ignoredDisplays: IgnoredDisplays {
        get { serviceLifecycleManager.ignoredDisplays }
        set { serviceLifecycleManager.ignoredDisplays = newValue }
    }

    func withoutIgnoredDisplays(_ connected: [Monitor]) -> [Monitor] {
        ignoredDisplays.update(
            connected: connected,
            ignoring: IgnoredDisplays.select(
                in: connected,
                ranking: settings.monitors.ranking,
                assignments: settings.workspaces.configurations.lazy.map { $0.monitorAssignment.toMonitorDescription() }
            )
        )
        publishPointerBarriers(claimed: ignoredDisplays.claimedPointerBounds)
        publishParkingObstacles(claimed: ignoredDisplays.claimedParkingBounds)
        return ignoredDisplays.managed(connected)
    }

    func publishPointerBarriers(claimed: [ExternalDisplayBounds]) {
        ignoredDisplays.claimedPointerBounds = claimed
        mouseWarpHandler.publishExternalDisplays(claimed + ignoredDisplays.bounds)
    }

    func publishParkingObstacles(claimed: [ExternalDisplayBounds]) {
        ignoredDisplays.claimedParkingBounds = claimed
        layoutRefreshController.updateParkingObstacles(claimed + ignoredDisplays.bounds)
    }
}
