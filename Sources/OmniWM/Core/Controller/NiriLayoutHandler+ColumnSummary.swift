// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension NiriLayoutHandler {
    func columnSummary(
        for workspaceId: WorkspaceDescriptor.ID, usesLiveBackingScale: Bool = true
    ) -> NiriColumnSummary? {
        guard let controller,
              let engine = controller.niriEngine,
              controller.workspaceManager.activeLayoutKind(for: workspaceId) == .niri
        else { return nil }
        let geometry = controller.workspaceManager.monitor(for: workspaceId).map { monitor in
            controller.columnSizingGeometry(on: monitor, usesLiveBackingScale: usesLiveBackingScale)
        }
        return engine.columnSummary(
            in: workspaceId,
            state: controller.workspaceManager.niriViewportState(for: workspaceId),
            geometry: geometry
        )
    }
}

extension WMController {
    func columnSizingGeometry(on monitor: Monitor, usesLiveBackingScale: Bool = true) -> NiriSizingGeometry {
        let scale = usesLiveBackingScale ? backingScaleFactor(for: monitor)
            : layoutRefreshController.layoutState.backingScaleByDisplay?[monitor.displayId]
            ?? monitor.backingScale
        let interaction = niriInteractionGeometry(for: monitor, scale: scale)
        return NiriSizingGeometry(
            workingFrame: interaction.workingFrame,
            gaps: interaction.innerGap,
            orientation: settings.monitors.effectiveOrientation(for: monitor)
        )
    }
}
