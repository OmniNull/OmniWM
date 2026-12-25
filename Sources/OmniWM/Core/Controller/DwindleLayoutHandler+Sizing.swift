// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension DwindleLayoutHandler {
    func swapWindow(direction: Direction) -> WindowMoveOutcome {
        guard let controller else { return .blocked }
        var outcome = WindowMoveOutcome.blocked
        withDwindleContext(recordingHistory: true) { engine, wsId in
            outcome = engine.swapWindowOutcome(direction: direction, in: wsId)
            guard outcome == .movedWithinWorkspace else { return }
            recordLayoutOperation(.windowsSwapped, in: wsId)
            controller.layoutRefreshController.requestLayoutCommandRelayout(
                affectedWorkspaceIds: [wsId]
            )
        }
        return outcome
    }

    func toggleFullscreen() {
        guard let controller else { return }
        withDwindleContext(recordingHistory: true) { engine, wsId in
            if let token = engine.toggleFullscreen(in: wsId) {
                completeFullscreenToggle(for: token, in: wsId, controller: controller)
            }
        }
    }

    @discardableResult
    func toggleFullscreen(
        for token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID,
        focusAfterLayout: Bool = true
    ) -> Bool {
        guard let controller, let engine = controller.dwindleEngine,
              controller.workspaceManager.activeLayoutKind(for: workspaceId) == .dwindle,
              let monitor = controller.workspaceManager.monitor(for: workspaceId)
        else { return false }
        return controller.workspaceManager.withEngineMutationScope(in: workspaceId, source: .mouse) {
            applyResolvedSettings(controller.resolvedDwindleSettings(for: monitor), to: engine)
            let before = engine.layoutSnapshot(in: workspaceId)
            defer { engine.recordLayoutChange(in: workspaceId, since: before) }
            guard engine.toggleFullscreen(for: token, in: workspaceId) else { return false }
            completeFullscreenToggle(
                for: token,
                in: workspaceId,
                controller: controller,
                focusAfterLayout: focusAfterLayout
            )
            return true
        }
    }

    private func completeFullscreenToggle(
        for token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID,
        controller: WMController,
        focusAfterLayout: Bool = true
    ) {
        let rememberedFocus: WindowToken? = if focusAfterLayout {
            token
        } else if let selected = controller.workspaceManager.selectedManagedToken,
                  controller.workspaceManager.workspace(for: selected) == workspaceId
        {
            selected
        } else {
            nil
        }
        recordLayoutOperation(.fullscreenToggled(token: token), in: workspaceId)
        _ = controller.workspaceManager.applySessionPatch(
            .init(
                workspaceId: workspaceId,
                viewportState: nil,
                rememberedFocusToken: rememberedFocus,
                plannedSeq: controller.workspaceManager.worldSeq
            )
        )
        controller.layoutRefreshController.requestLayoutCommandRelayout(
            affectedWorkspaceIds: [workspaceId],
            postLayout: focusAfterLayout ? controller.focusWindowAfterLayout(token, in: workspaceId) : nil
        )
        controller.publishManagedFullscreenChange()
    }

    func cycleSize(forward: Bool) {
        guard let controller else { return }
        withDwindleContext(recordingHistory: true) { engine, wsId in
            if engine.cycleSplitRatio(forward: forward, in: wsId) {
                recordLayoutOperation(.splitRatioChanged, in: wsId)
            }
            controller.layoutRefreshController.requestLayoutCommandRelayout(
                affectedWorkspaceIds: [wsId]
            )
        }
    }

    func toggleEdgeExpansion(for token: WindowToken, edge: ResizeEdge, in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        guard let controller, let engine = controller.dwindleEngine,
              controller.workspaceManager.activeLayoutKind(for: workspaceId) == .dwindle,
              let monitor = controller.workspaceManager.monitor(for: workspaceId)
        else { return false }
        return controller.workspaceManager.withEngineMutationScope(in: workspaceId, source: .mouse) {
            applyResolvedSettings(controller.resolvedDwindleSettings(for: monitor), to: engine)
            let before = engine.layoutSnapshot(in: workspaceId)
            defer { engine.recordLayoutChange(in: workspaceId, since: before) }
            guard engine.toggleEdgeExpansion(for: token, edge: edge, in: workspaceId) else { return false }
            recordLayoutOperation(.splitRatioChanged, in: workspaceId, source: .mouse)
            controller.layoutRefreshController.requestLayoutCommandRelayout(affectedWorkspaceIds: [workspaceId])
            return true
        }
    }

    func balanceSizes() {
        guard let controller else { return }
        withDwindleContext(recordingHistory: true) { engine, wsId in
            if engine.balanceSizes(in: wsId) {
                recordLayoutOperation(.sizesBalanced, in: wsId)
            }
            recheckDisplaySizedWindows(in: wsId, engine: engine, controller: controller)
            controller.layoutRefreshController.requestLayoutCommandRelayout(
                affectedWorkspaceIds: [wsId]
            )
        }
    }

    private func recheckDisplaySizedWindows(
        in workspaceId: WorkspaceDescriptor.ID, engine: DwindleLayoutEngine, controller: WMController
    ) {
        let manager = controller.workspaceManager
        guard let display = manager.monitor(for: workspaceId)?.visibleFrame.size else { return }
        manager.windowQueries.forEachWindowForLayoutSnapshot(in: workspaceId, mode: .tiling) { entry in
            let token = entry.token
            guard let minimum = manager.observedSizeEvidence(for: token)?.minSize,
                  let window = entry.axRef, controller.isManagedWindowDisplayable(entry),
                  engine.containsWindow(token, in: workspaceId),
                  !engine.isInactiveGroupMember(token, in: workspaceId),
                  !engine.isWindowFullscreen(token, in: workspaceId),
                  !controller.axManager.hasLedgerFrameWrite(for: token.windowId)
            else { return }
            controller.axManager.frameLedger.recheckDisplayClamp(
                for: token, window: window, minimum: minimum, display: display
            )
        }
    }

    func enableDwindleLayout() {
        guard let controller else { return }
        let engine = DwindleLayoutEngine()
        let reservation = tabRailReservation
        engine.tabRailWidth = reservation.width
        engine.tabRailEdge = reservation.edge
        engine.animationClock = controller.animationClock
        controller.dwindleEngine = engine
        controller.layoutRefreshController.requestRelayout(reason: .layoutConfigChanged)
    }

    func updateDwindleConfig(
        smartSplit: Bool? = nil,
        defaultSplitRatio: CGFloat? = nil,
        splitWidthMultiplier: CGFloat? = nil,
        singleWindowFit: SingleWindowFit? = nil,
        innerGap: CGFloat? = nil
    ) {
        guard let controller, let engine = controller.dwindleEngine else { return }
        controller.workspaceManager.withEngineMutationScope {
            if let smartSplit { engine.settings.smartSplit = smartSplit }
            if let defaultSplitRatio { engine.settings.defaultSplitRatio = defaultSplitRatio }
            if let splitWidthMultiplier { engine.settings.splitWidthMultiplier = splitWidthMultiplier }
            if let singleWindowFit { engine.settings.singleWindowFit = singleWindowFit }
            if let innerGap { engine.settings.innerGap = innerGap }
        }
        controller.workspaceManager.invalidateAllLayouts()
        controller.layoutRefreshController.requestRelayout(reason: .layoutConfigChanged)
    }

    func withDwindleContext(
        recordingHistory: Bool = false,
        perform: (DwindleLayoutEngine, WorkspaceDescriptor.ID) -> Void
    ) {
        guard let controller,
              let engine = controller.dwindleEngine,
              let wsId = controller.activeWorkspace()?.id,
              let monitor = controller.workspaceManager.monitor(for: wsId)
        else { return }
        controller.workspaceManager.withEngineMutationScope {
            applyResolvedSettings(controller.resolvedDwindleSettings(for: monitor), to: engine)
            let before = recordingHistory ? engine.layoutSnapshot(in: wsId) : nil
            perform(engine, wsId)
            if recordingHistory {
                engine.recordLayoutChange(in: wsId, since: before)
            }
        }
    }
}
