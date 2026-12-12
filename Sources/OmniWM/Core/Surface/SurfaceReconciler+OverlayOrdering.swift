// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension SurfaceReconciler {
    func recheckOverlayOrderingAfterMouseUp(at location: CGPoint) {
        guard let controller, let token = controller.workspaceManager.nativeManagedFocusToken,
              let target = CGWindowID(exactly: token.windowId) else { return }
        let ring = appliedScene.border.flatMap { border in
            border.token == token && border.frame.contains(location) ? ringWindowId(orderedAbove: target) : nil
        }
        guard ring != nil || overlayRail(for: token, at: location) != nil else { return }
        scheduleOverlayOrderCheck(for: token, ring: ring)
    }

    private func overlayRail(for token: WindowToken, at location: CGPoint? = nil) -> TabRailWindow? {
        guard let controller, controller.settings.tabRailModeUntracked == .overlay else { return nil }
        return controller.tabRailManager.rail(orderedAbove: token.windowId, at: location)
    }

    func scheduleOverlayOrderCheck(for token: WindowToken, ring: CGWindowID? = nil) {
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
                if let ring, appliedScene.border?.token == token,
                   ringWindowId(orderedAbove: target) == ring, isWindowBelow(ring, target)
                {
                    noteRestackOccurred()
                } else if let rail = overlayRail(for: token), let id = CGWindowID(exactly: rail.windowNumber),
                          isWindowBelow(id, target)
                {
                    rail.restoreOrdering(isWindowBelow: isWindowBelow)
                }
            }
        }
    }
}
