// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension WMController {
    func updateManagedDisplays() -> Bool {
        guard hasStartedServices else { return false }
        let lifecycle = serviceLifecycleManager
        return lifecycle.monitorConfiguration.applyExternalTopology(lifecycle.withheldDisplays.connected)
    }

    func withholdUnmanagedDisplays(from connected: [Monitor]) -> [Monitor] {
        let managed = settings.monitors.managedDisplays(in: connected)
        let previous = serviceLifecycleManager.withheldDisplays
        serviceLifecycleManager.withheldDisplays.update(connected: connected, managed: managed)
        let current = serviceLifecycleManager.withheldDisplays
        if current.unmanagedBounds != previous.unmanagedBounds {
            axEventHandler.unmanagedDisplays.bounds = current.unmanagedBounds
            publishPointerExclusions()
            serviceLifecycleManager.externalClaims?.retryReturningWindows()
        }
        if current.unmanaged != previous.unmanaged, managed == workspaceManager.monitors { publishDisplayChanged() }
        return managed
    }

    func publishClaimedDisplays(_ claimed: [ExternalDisplayBounds]) {
        serviceLifecycleManager.withheldDisplays.claimed = claimed
        publishPointerExclusions()
    }

    func publishParkingObstacles() {
        layoutRefreshController.updateParkingObstacles(serviceLifecycleManager.withheldDisplays.bounds)
    }

    private func publishPointerExclusions() {
        let withheld = serviceLifecycleManager.withheldDisplays
        mouseWarpHandler.publishExternalDisplays(withheld.bounds, claimed: !withheld.claimed.isEmpty)
    }
}
