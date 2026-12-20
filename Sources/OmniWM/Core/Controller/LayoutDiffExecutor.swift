// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

@MainActor
final class LayoutDiffExecutor {
    struct FrameOnlyPreparation {
        let frameUpdates: [AXFrameApplicationTarget]
        let terminalRecoveryFrameUpdates: [AXFrameApplicationTarget]
        let onlyForwardNavigationSamples: Bool
    }

    private unowned let refreshController: LayoutRefreshController

    init(refreshController: LayoutRefreshController) {
        self.refreshController = refreshController
    }

    static func frameBackedLayoutTransientRestoreFrame(
        hiddenState: HiddenState,
        frameChange: CGRect?
    ) -> CGRect? {
        guard hiddenState.offscreenSide != nil else { return nil }
        return frameChange
    }

    func execute(_ plan: WorkspaceLayoutPlan, controller: WMController) {
        guard let monitor = resolveMonitor(from: plan.monitor, controller: controller) else { return }
        if Self.isFrameOnly(plan.diff) {
            executeFrameOnly(plan.diff, plan: plan, monitor: monitor, controller: controller)
            return
        }
        var application = LayoutVisibilityApplication(
            plan: plan, monitor: monitor, controller: controller, refreshController: refreshController
        )
        application.execute()
    }

    nonisolated static func isFrameOnly(_ diff: WorkspaceLayoutDiff) -> Bool {
        diff.visibilityChanges.isEmpty &&
            diff.restoreChanges.isEmpty &&
            diff.deferredHides.isEmpty
    }

    func prepareFrameOnlyUpdates(
        _ changes: [LayoutFrameChange],
        controller: WMController
    ) -> FrameOnlyPreparation {
        var frameUpdates: [AXFrameApplicationTarget] = []
        frameUpdates.reserveCapacity(changes.count)
        var terminalRecoveryFrameUpdates: [AXFrameApplicationTarget] = []
        var onlyForwardNavigationSamples = !changes.isEmpty

        for change in changes {
            if !change.isForwardNavigationSample { onlyForwardNavigationSamples = false }
            guard let (axRef, isNativeFullscreen) = controller.workspaceManager.withEntry(change.token, {
                      ($0.axRef, $0.layoutReason == .nativeFullscreen)
                  }),
                  !isNativeFullscreen
            else {
                continue
            }
            guard let axRef else {
                controller.shellAppWindowManager.setFrame(
                    change.applicationFrame,
                    for: change.token,
                    components: change.components
                )
                continue
            }
            let forceNativeFullscreenRestoreApply = refreshController
                .consumeNativeFullscreenRestoredFrameApply(for: change.token)
            if change.forceApply || forceNativeFullscreenRestoreApply {
                onlyForwardNavigationSamples = false
                controller.axManager.forceApplyNextFrame(for: change.token.windowId)
            }
            let frameUpdate = AXFrameApplicationTarget(
                pid: change.token.pid,
                window: axRef,
                frame: change.applicationFrame,
                components: change.components,
                restoresNativeFullscreen: forceNativeFullscreenRestoreApply,
                allowsPostConfirmationReversion: change.allowsPostConfirmationReversion,
                widthPresetGeneration: change.widthPresetGeneration
            )
            if change.allowsTerminalRecovery {
                terminalRecoveryFrameUpdates.append(frameUpdate)
            } else {
                frameUpdates.append(frameUpdate)
            }
        }

        return FrameOnlyPreparation(
            frameUpdates: frameUpdates,
            terminalRecoveryFrameUpdates: terminalRecoveryFrameUpdates,
            onlyForwardNavigationSamples: onlyForwardNavigationSamples
        )
    }

    private func executeFrameOnly(
        _ diff: WorkspaceLayoutDiff,
        plan: WorkspaceLayoutPlan,
        monitor: Monitor,
        controller: WMController
    ) {
        let preparation = prepareFrameOnlyUpdates(diff.frameChanges, controller: controller)
        let refreshController = refreshController
        Self.applyFrameUpdates(
            preparation.frameUpdates,
            isAnimationTick: plan.isAnimationTick,
            onlyForwardNavigationSamples: preparation.onlyForwardNavigationSamples,
            isInteractiveResize: plan.isInteractiveResize,
            displayId: monitor.displayId,
            workspaceId: plan.workspaceId,
            refreshController: refreshController,
            controller: controller
        )
        refreshController.applyWorkspaceMonitorRelocationFrameUpdates(
            preparation.terminalRecoveryFrameUpdates,
            workspaceId: plan.workspaceId,
            monitorId: monitor.id,
            controller: controller
        )
    }

    static func applyFrameUpdates(
        _ frameUpdates: [AXFrameApplicationTarget],
        isAnimationTick: Bool,
        onlyForwardNavigationSamples: Bool = false,
        isInteractiveResize: Bool = false,
        displayId: CGDirectDisplayID? = nil,
        workspaceId: WorkspaceDescriptor.ID? = nil,
        refreshController: LayoutRefreshController? = nil,
        controller: WMController
    ) {
        guard !frameUpdates.isEmpty else { return }
        let axManager = controller.axManager
        var canSkipReadback = onlyForwardNavigationSamples
        if !isAnimationTick {
            for update in frameUpdates where axManager.skyLightLivePosition(for: update.windowId) != nil {
                axManager.forceApplyNextFrame(for: update.windowId)
                canSkipReadback = false
            }
        }
        guard isInteractiveResize else {
            let animationDisplay: CGDirectDisplayID?
            if let displayId, let refreshController {
                animationDisplay = refreshController.frameAnimationDisplay(
                    on: displayId, in: workspaceId, isAnimationTick: isAnimationTick
                )
            } else {
                animationDisplay = nil
            }
            let skipReadback = canSkipReadback && animationDisplay != nil && axManager.workspaceFrameSettlements.isEmpty
            axManager.applyFramesParallel(
                frameUpdates, verify: !isAnimationTick && !skipReadback, animationDisplay: animationDisplay
            )
            return
        }
        let moves = frameUpdates.filter { $0.components == .position }
        axManager.applyFramesParallel(moves, verify: false)
        axManager.applyFramesParallel(frameUpdates.filter { $0.components != .position })
    }

    private func resolveMonitor(
        from snapshot: LayoutMonitorSnapshot,
        controller: WMController
    ) -> Monitor? {
        if let monitor = controller.workspaceManager.monitor(byId: snapshot.monitorId) {
            return monitor
        }

        return controller.workspaceManager.monitors.first(where: { $0.displayId == snapshot.displayId })
    }
}
