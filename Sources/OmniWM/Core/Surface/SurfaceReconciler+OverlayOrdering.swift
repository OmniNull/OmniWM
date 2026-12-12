// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension SurfaceReconciler {
    static func liveWindowIDsBelow(_ target: CGWindowID) -> Set<CGWindowID>? {
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenBelowWindow, target) as? [[String: Any]]
        else { return nil }
        return Set(windows.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
    }

    func noteTabSelection(_ token: WindowToken) {
        guard controller?.settings.tabRailModeUntracked == .overlay else { return }
        overlayOrderCheckTask?.cancel()
        overlayOrderCheckTask = nil
        pendingOverlaySelection = token
        checkSelectedTabWhenFocused()
    }

    func checkSelectedTabWhenFocused() {
        // Dwindle can keep focus on the previous tab until the new frame is verified.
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
        guard controller.settings.tabRailModeUntracked == .overlay else { return nil }
        return controller.tabRailManager.rail(orderedAbove: token.windowId, at: location)
    }

    private func scheduleOverlayOrderCheck(for token: WindowToken, ring: CGWindowID? = nil) {
        guard let target = CGWindowID(exactly: token.windowId) else { return }
        overlayOrderCheckTask?.cancel()
        overlayOrderCheckTask = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.overlayOrderCheckTask = nil }
            }
            // The app can raise its focused window after the mouse-up event without sending an order notification.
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
        let currentRing = ring.flatMap { id in
            appliedScene.border?.token == token && ringWindowId(orderedAbove: target) == id ? id : nil
        }
        guard currentRing != nil || rail != nil, var below = windowIDsBelow(target) else { return }
        if let currentRing, below.remove(currentRing) != nil {
            // A forced scene update would replay the rail's pre-animation frame.
            restoreRingOrdering(above: token)
        }
        if let rail, let id = CGWindowID(exactly: rail.windowNumber), below.contains(id) {
            rail.restoreOrdering(windowsBelowTarget: below)
        }
    }
}
