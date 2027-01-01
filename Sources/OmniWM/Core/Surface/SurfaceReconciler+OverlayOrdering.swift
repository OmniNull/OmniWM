// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import OmniWMLayerCorners

extension SurfaceReconciler {
    func applyAcceptedTabRailGeometry(
        _ commands: [TabRailGeometryCommand],
        workspaceId: WorkspaceDescriptor.ID,
        displayId: CGDirectDisplayID
    ) {
        guard !commands.isEmpty,
              let controller,
              controller.hasStartedServices,
              let monitor = controller.workspaceManager.monitor(for: workspaceId),
              monitor.displayId == displayId,
              controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id == workspaceId
        else {
            return
        }
        controller.tabRailManager.applyAnimationGeometry(commands, in: workspaceId)
    }

    static func liveOverlaysBelow(
        _ target: CGWindowID, ring: CGWindowID?, rail: CGWindowID?
    ) -> (ring: Bool, rail: Bool)? {
        guard let windows = omniwm_copy_window_ids_below(target) else { return nil }
        var below = (ring: false, rail: false)
        for index in 0 ..< CFArrayGetCount(windows) {
            guard let id = UInt32(exactly: UInt(bitPattern: CFArrayGetValueAtIndex(windows, index))) else { continue }
            if id == ring { below.ring = true } else if id == rail { below.rail = true }
            if below.ring || ring == nil, below.rail || rail == nil { break }
        }
        return below
    }

    func noteTabSelection(_ token: WindowToken) {
        guard controller?.effectiveTabRailMode == .overlay else { return }
        overlayOrderCheckTask?.cancel()
        overlayOrderCheckTask = nil
        pendingOverlaySelection = token
        checkSelectedTabWhenFocused()
    }

    func checkSelectedTabWhenFocused() {
        guard let token = pendingOverlaySelection,
              controller?.workspaceManager.nativeManagedFocusToken == token else { return }
        pendingOverlaySelection = nil
        scheduleOverlayOrderCheck(for: token)
    }

    func recheckOverlayOrderingAfterMouseUp(at location: CGPoint, in controller: WMController) {
        guard let token = controller.workspaceManager.nativeManagedFocusToken,
              let target = CGWindowID(exactly: token.windowId) else { return }
        let ring = appliedScene.border.flatMap { border in
            border.token == token && border.frame.contains(location) ? ringWindowId(orderedAbove: target) : nil
        }
        guard ring != nil || overlayRail(for: token, in: controller, at: location) != nil else { return }
        scheduleOverlayOrderCheck(for: token, ring: ring)
    }

    private func overlayRail(
        for token: WindowToken,
        in controller: WMController,
        at location: CGPoint? = nil
    ) -> TabRailWindow? {
        guard controller.effectiveTabRailMode == .overlay else { return nil }
        return controller.tabRailManager.rail(orderedAbove: token.windowId, at: location)
    }

    private func scheduleOverlayOrderCheck(for token: WindowToken, ring: CGWindowID? = nil) {
        guard let target = CGWindowID(exactly: token.windowId) else { return }
        overlayOrderCheckTask?.cancel()
        overlayOrderCheckTask = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.overlayOrderCheckTask = nil }
            }
            for delay in [Duration.milliseconds(100), .milliseconds(400)] {
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled,
                      let controller, controller.isEnabled, !controller.isLockScreenActive,
                      controller.workspaceManager.nativeManagedFocusToken == token
                else { return }
                checkOverlayOrdering(for: token, target: target, ring: ring, in: controller)
            }
        }
    }

    private func checkOverlayOrdering(
        for token: WindowToken,
        target: CGWindowID,
        ring: CGWindowID?,
        in controller: WMController
    ) {
        let rail = overlayRail(for: token, in: controller)
        let ringAbove = ringWindowId(orderedAbove: target)
        let restoresRing = ring != nil && ring == ringAbove && appliedScene.border?.token == token
        guard restoresRing || rail != nil,
              let below = overlaysBelow(target, ringAbove, rail.flatMap { CGWindowID(exactly: $0.windowNumber) })
        else { return }
        if restoresRing, below.ring {
            restoreRingOrdering(above: token)
        }
        if let rail, below.rail {
            rail.restoreOrdering(coveredRing: below.ring && !restoresRing ? ringAbove : nil)
        }
    }
}
