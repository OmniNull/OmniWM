// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension WorldView {
    func scratchpadBackdrops() -> [DesiredScratchpadBackdrop] {
        let backdrop = controller.settings.scratchpadBackdrop
        let manager = controller.workspaceManager
        guard backdrop.enabled, let index = manager.revealedScratchpadIndex() else { return [] }
        var members: [Monitor.ID: [WindowToken]] = [:]
        for token in manager.scratchpadMembers(in: index) {
            guard let entry = manager.entry(for: token), entry.hiddenState == nil,
                  isWorkspaceVisible(entry.workspaceId), isManagedWindowDisplayable(entry),
                  let monitor = manager.monitor(for: entry.workspaceId)
            else { continue }
            members[monitor.id, default: []].append(token)
        }
        return monitors.compactMap { monitor in
            guard let tokens = members[monitor.id],
                  spaceTopology.isDisplayShowingFullscreenSpace(on: monitor) != true
            else { return nil }
            return DesiredScratchpadBackdrop(
                monitorId: monitor.id, frame: monitor.frame, members: tokens,
                blurRadius: Int(backdrop.blur.rounded()), dim: backdrop.dim
            )
        }
    }
}

extension SurfaceReconciler {
    func configureScratchpadBackdrop(_ manager: ScratchpadBackdropManager) {
        manager.animationsEnabled = { [weak self] in self?.controller?.motionPolicy.animationsEnabled == true }
        manager.memberFrames = { [weak self] tokens in
            guard let controller = self?.controller else { return [] }
            let world = WorldView(controller: controller)
            return tokens.compactMap { token in
                world.entry(for: token).flatMap { world.cachedBorderFrame(for: $0) }
            }
        }
        manager.onPress = { [weak self] in self?.controller?.dismissScratchpad(on: $0) }
    }

    func reconcileScratchpadBackdrops(on controller: WMController, forceOrdering: Bool) {
        let world = WorldView(controller: controller)
        let backdrops = world.hasStartedServices ? world.scratchpadBackdrops() : []
        showsScratchpadBackdrops = !backdrops.isEmpty
        scratchpadBackdropManager.apply(backdrops, forceOrdering: forceOrdering)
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
