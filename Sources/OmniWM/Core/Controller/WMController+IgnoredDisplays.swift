// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WMController {
    var ignoredDisplays: IgnoredDisplays {
        get { serviceLifecycleManager.ignoredDisplays }
        set { serviceLifecycleManager.ignoredDisplays = newValue }
    }

    func managedDisplays(_ connected: [Monitor]) -> [Monitor] {
        let ignored = displaysToIgnore(in: connected)
        return connected.filter { !ignored.contains($0) }
    }

    func withoutIgnoredDisplays(_ connected: [Monitor]) -> [Monitor] {
        let previousBounds = ignoredDisplays.bounds
        ignoredDisplays.update(connected: connected, ignoring: displaysToIgnore(in: connected))
        if ignoredDisplays.bounds != previousBounds {
            serviceLifecycleManager.externalClaims?.requestApplication()
        }
        axEventHandler.ignoredDisplayBounds = ignoredDisplays.bounds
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

    private func displaysToIgnore(in connected: [Monitor]) -> [Monitor] {
        IgnoredDisplays.select(
            in: connected,
            ranking: settings.monitors.ranking,
            assignments: settings.workspaces.configurations.lazy.map { $0.monitorAssignment.toMonitorDescription() }
        )
    }
}
