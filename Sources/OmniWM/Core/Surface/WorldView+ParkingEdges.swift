// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension WorldView {
    func parkingEdgeMasks() -> [DesiredParkingEdgeMask] {
        guard !controller.settings.focus.parkingEdgeMasksEnabledUntracked else { return navigableParkingEdgeMasks() }
        guard controller.settings.focus.edgeNavigationEnabledUntracked else { return [] }
        var masks = navigableParkingEdgeMasks()
        var kept = 0
        for index in masks.indices where masks[index].navigation != nil {
            masks.swapAt(kept, index)
            masks[kept].drawsMask = false
            kept += 1
        }
        masks.removeSubrange(kept...)
        return masks
    }

    private func navigableParkingEdgeMasks() -> [DesiredParkingEdgeMask] {
        var masks = SurfaceDerivation.deriveParkingEdgeMasks(monitors: monitors, spaceTopology: spaceTopology)
        guard controller.isEnabled, !controller.isOverviewOpen(),
              !controller.mouseEventHandler.isInputSuppressed,
              let engine = controller.niriEngine
        else { return masks }

        let navigationEnabled = controller.settings.focus.edgeNavigationEnabledUntracked
        for monitor in monitors {
            guard masks.contains(where: { $0.key.monitorId == monitor.id }),
                  let workspace = controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id),
                  controller.workspaceManager.activeLayoutKind(for: workspace.id) == .niri,
                  !hasPendingNativeFullscreenTransition(in: workspace.id)
            else { continue }
            if !navigationEnabled {
                guard engine.hasProjectedColumns(in: workspace.id),
                      controller.settings.monitors.effectiveOrientation(for: monitor) == .vertical
                else { continue }
                Self.setParkingEdgeMask(.bottom, on: monitor, navigation: nil, masks: &masks)
                Self.setParkingEdgeMask(.top, on: monitor, navigation: nil, masks: &masks)
                continue
            }
            let columns = engine.projectedColumns(in: workspace.id)
            guard !columns.isEmpty else { continue }
            let state = controller.workspaceManager.niriViewportState(for: workspace.id)
            let activeIndex = engine.projectedActiveColumnIndex(state: state, columns: columns, in: workspace.id)
            let orientation = controller.settings.monitors.effectiveOrientation(for: monitor)
            let sides: [ParkingEdgeMaskKey.Side] = orientation == .horizontal ? [.left, .right] : [.bottom, .top]
            for side in sides {
                let targetIndex = activeIndex + side.step
                let navigation: ParkingEdgeNavigation? = if columns.indices.contains(targetIndex),
                                                            let window = engine
                                                                .projectedActiveWindow(in: columns[targetIndex])
                {
                    ParkingEdgeNavigation(
                        workspaceId: workspace.id,
                        target: window.token,
                        hoverEnabled: controller.focusFollowsMouseEnabled,
                        following: side.step > 0 ? columns.count - 1 - targetIndex : targetIndex
                    )
                } else {
                    nil
                }
                Self.setParkingEdgeMask(side, on: monitor, navigation: navigation, masks: &masks)
            }
        }
        return masks
    }

    private static func setParkingEdgeMask(
        _ side: ParkingEdgeMaskKey.Side,
        on monitor: borrowing Monitor,
        navigation: ParkingEdgeNavigation?,
        masks: inout [DesiredParkingEdgeMask]
    ) {
        let key = ParkingEdgeMaskKey(monitorId: monitor.id, side: side)
        if let index = masks.firstIndex(where: { $0.key == key }) {
            masks[index].navigation = navigation
        } else {
            let frame = side.frame(in: monitor.visibleFrame)
            masks.append(DesiredParkingEdgeMask(key: key, frame: frame, navigation: navigation))
        }
    }
}
