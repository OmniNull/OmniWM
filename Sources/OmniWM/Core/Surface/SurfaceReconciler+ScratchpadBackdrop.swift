// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension WorldView {
    func scratchpadBackdrops() -> [DesiredScratchpadBackdrop] {
        let backdrop = controller.settings.scratchpadBackdrop
        let manager = controller.workspaceManager
        guard backdrop.enabled, let index = manager.revealedScratchpadIndex() else { return [] }
        let members = manager.scratchpadMembers(in: index)
        return monitors.compactMap { monitor in
            let tokens = members.filter { token in
                guard let entry = manager.entry(for: token) else { return false }
                return entry.hiddenState == nil && isWorkspaceVisible(entry.workspaceId)
                    && isManagedWindowDisplayable(entry) && manager.monitor(for: entry.workspaceId)?.id == monitor.id
            }
            guard !tokens.isEmpty, spaceTopology.isDisplayShowingFullscreenSpace(on: monitor) != true
            else { return nil }
            return DesiredScratchpadBackdrop(
                monitorId: monitor.id, frame: monitor.frame, members: tokens,
                blurRadius: Int(backdrop.blur.rounded()), dim: backdrop.dim
            )
        }
    }
}

extension SurfaceReconciler {
    func reconcileScratchpadBackdrops(on controller: WMController, forceOrdering: Bool) {
        guard settings.scratchpadsUntracked.backdrop.enabled || scratchpadBackdrops.isShown else { return }
        let world = WorldView(controller: controller)
        let backdrops = world.hasStartedServices ? world.scratchpadBackdrops() : []
        controller.mouseEventHandler.scratchpadBackdropAreas = scratchpadBackdrops.apply(
            backdrops, animated: controller.motionPolicy.animationsEnabled, forceOrdering: forceOrdering
        )
    }
}

extension WMController {
    func bringForwardOverScratchpadBackdrop(_ token: WindowToken) {
        guard settings.scratchpadBackdrop.enabled, workspaceManager.hiddenState(for: token) == nil,
              !workspaceManager.isWindowSuppressedByMacOS(token), let entry = workspaceManager.entry(for: token)
        else { return }
        if let axRef = entry.axRef {
            windowFocusOperations.raiseWindow(axRef.element)
        } else {
            _ = shellAppWindowManager.orderFront(token)
        }
        surfaceReconciler.noteRestackOccurred()
    }

    func dismissScratchpad(on monitorId: Monitor.ID) {
        guard let index = workspaceManager.revealedScratchpadIndex(),
              let monitor = workspaceManager.monitor(byId: monitorId)
        else { return }
        parkRevealedScratchpad(scratchpadEntries(in: index), on: monitor, focusOrigin: .pointerSelection)
    }
}
