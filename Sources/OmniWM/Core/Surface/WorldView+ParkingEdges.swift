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
            setNavigation(in: workspace.id, on: monitor, engine: engine, masks: &masks)
        }
        return masks
    }

    private func setNavigation(
        in workspaceId: WorkspaceDescriptor.ID, on monitor: Monitor, engine: NiriLayoutEngine,
        masks: inout [DesiredParkingEdgeMask]
    ) {
        let columns = engine.projectedColumns(in: workspaceId)
        guard !columns.isEmpty else { return }
        let orientation = controller.settings.monitors.effectiveOrientation(for: monitor)
        let sides: [ParkingEdgeMaskKey.Side] = orientation == .horizontal ? [.left, .right] : [.bottom, .top]
        guard columns.count > 1 else {
            for side in sides { Self.setParkingEdgeMask(side, on: monitor, navigation: nil, masks: &masks) }
            return
        }
        let interaction = controller.niriInteractionGeometry(for: monitor)
        let geometry = NiriSizingGeometry(
            workingFrame: interaction.workingFrame, gaps: interaction.innerGap, orientation: orientation
        )
        engine.resolvePrimaryContainerSpans(in: workspaceId, geometry: geometry)
        let state = controller.workspaceManager.niriViewportState(for: workspaceId)
        for side in sides {
            let target = engine.columnBeyondView(
                step: side.step, columns: columns, state: state, geometry: geometry, in: workspaceId
            )
            let navigation = target.flatMap { index in
                engine.projectedActiveWindow(in: columns[index]).map { window in
                    ParkingEdgeNavigation(
                        workspaceId: workspaceId, target: window.token,
                        hoverEnabled: controller.focusFollowsMouseEnabled,
                        following: side.step > 0 ? columns.count - 1 - index : index
                    )
                }
            }
            Self.setParkingEdgeMask(side, on: monitor, navigation: navigation, masks: &masks)
        }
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
