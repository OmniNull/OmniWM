// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    var needsAutoHideMouseMoves: Bool {
        !autoHideState.targets.isEmpty
    }

    func isPointerRevealed(on monitorId: Monitor.ID) -> Bool {
        autoHideState.revealed.contains(monitorId)
    }

    func handleAutoHideMouseMoved(at pointer: CGPoint) {
        handleShellEdgeHover(at: pointer)
        guard needsAutoHideMouseMoves || !autoHideState.revealed.isEmpty || !autoHideDelays.pendingIds.isEmpty
        else { return }
        let desired = autoHideState.desired(pointer: pointer)
        var changed = false
        for id in desired.union(autoHideState.revealed).union(autoHideDelays.pendingIds) {
            let reveals = desired.contains(id)
            guard reveals != autoHideState.revealed.contains(id) else {
                autoHideDelays.cancel(id)
                continue
            }
            let delay = autoHideDelayMilliseconds(revealing: reveals, for: id)
            guard delay <= 0 else {
                autoHideDelays.schedule(revealing: reveals, for: id, afterMilliseconds: delay) { [weak self] in
                    self?.completeAutoHideDelay(for: id)
                }
                continue
            }
            autoHideDelays.cancel(id)
            autoHideState.setRevealed(reveals, for: id)
            changed = true
        }
        if changed {
            controller?.requestWorkspaceBarRefresh()
        }
    }

    private func autoHideDelayMilliseconds(revealing: Bool, for id: Monitor.ID) -> Double {
        guard let settings = controller?.settings.workspaceBar,
              let isVisible = autoHideState.isVisible(on: id)
        else { return 0 }
        guard revealing else { return settings.resolvedAutoHideHideDelayMilliseconds }
        return isVisible ? 0 : settings.resolvedAutoHideRevealDelayMilliseconds
    }

    private func completeAutoHideDelay(for id: Monitor.ID) {
        guard let controller else { return }
        let reveals = autoHideState.desired(pointer: controller.currentMouseLocation())
            .contains(id)
        guard reveals != autoHideState.revealed.contains(id) else { return }
        autoHideState.setRevealed(reveals, for: id)
        controller.requestWorkspaceBarRefresh()
    }

    func refreshAutoHide() {
        guard let controller, needsAutoHideMouseMoves else { return }
        let popupFrames = controller.ownedWindowRegistry.visibleSurfaceInfos().filter {
            [.hiddenBarPanel, .statusPanel].contains($0.kind)
        }.compactMap(\.frame)
        for index in autoHideState.targets.indices {
            guard let instance = barsByMonitor[autoHideState.targets[index].id] else { continue }
            let isPinned = dragController.isDragging
                || barEditLayer?.monitor == instance.monitorId
                || menuMonitorId == instance.monitorId
                || (renamePanel?.isVisible == true && renameMonitorId == instance.monitorId)
                || hoverPreview?.visibleTarget.map { instance.monitor.frame.contains($0.attachment.anchor) } == true
                || popupFrames.contains { instance.monitor.frame.contains($0.center) }
                || (shellHost?.popout?.key.placement == .bar
                    && shellHost?.popout?.key.monitor == instance.monitorId)
            autoHideState.setPresentation(at: index, isVisible: instance.primary.panel.isVisible, isPinned: isPinned)
        }
        handleAutoHideMouseMoved(at: controller.currentMouseLocation())
    }

    func rebuildAutoHideTargets() {
        syncBarEditLayer()
        guard let controller else { return }
        let hadTargets = !autoHideState.targets.isEmpty
        let targets = barsByMonitor.values.compactMap { instance -> WorkspaceBarAutoHideTarget? in
            let resolved = controller.settings.workspaceBar.resolved(for: instance.monitor)
            guard resolved.edgeReveal, controller.canAutoHideWorkspaceBar(on: instance.monitor, resolved: resolved)
            else { return nil }
            let panels = [instance.primary.panel, instance.secondary?.panel].compactMap { $0 }
            return WorkspaceBarAutoHideTarget(
                monitor: instance.monitor,
                frames: panels.map(\.frame),
                resolved: resolved
            )
        }
        autoHideState.replaceTargets(targets)
        if hadTargets || !targets.isEmpty {
            controller.pointerEdgeBarrier.publishBarRevealTargets(targets)
        }
        controller.mouseEventHandler.reconcileMouseMoveSubscription()
        if needsAutoHideMouseMoves {
            refreshAutoHide()
        } else {
            handleAutoHideMouseMoved(at: controller.currentMouseLocation())
        }
    }

    func applyVisibility(_ visible: Bool, on monitorId: Monitor.ID) {
        guard let instance = barsByMonitor[monitorId] else { return }
        shownBarFrames[monitorId] = WorkspaceBarShownFrames(
            primary: Self.order(instance.primary.panel, visible: visible),
            secondary: instance.secondary.flatMap { Self.order($0.panel, visible: visible) }
        )
        if !visible { closeShellSystemStats(on: monitorId) }
        shellHost?.setBar(on: monitorId, hidden: !visible)
    }

    private static func order(_ panel: WorkspaceBarPanel, visible: Bool) -> CGRect? {
        var shown = panel.isVisible
        if shown != visible {
            if visible { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
            shown = panel.isVisible
        }
        return shown ? panel.frame : nil
    }
}
