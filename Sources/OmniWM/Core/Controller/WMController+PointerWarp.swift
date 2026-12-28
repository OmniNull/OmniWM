// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

extension WMController {
    var warpsPointer: Bool {
        settings.pointer.enabled || displayArranging.holdsMouseWarp
    }

    func shouldUseMouseWarp(for monitors: [Monitor]? = nil) -> Bool {
        let effectiveMonitors = monitors ?? workspaceManager.monitors
        return effectiveMonitors.count > 1
    }

    func resetMouseWarpTransientState() {
        mouseWarpHandler.resetTransientState()
        pointerEdgeBarrier.reset()
        publishPointerEdgeTopology()
    }

    func syncLiveDragPointerHold(active: Bool) {
        guard !warpsPointer, hasStartedServices, shouldUseMouseWarp() else { return }
        if active {
            pointerEdgeBarrier.start()
            publishPointerEdgeTopology()
        } else {
            pointerEdgeBarrier.stop()
        }
    }

    var mouseWarpOwnsPointerEdgeTap: Bool {
        warpsPointer && shouldUseMouseWarp()
    }

    func holdPointerForEdgeResize(_ hold: PointerEdgeBarrier.ResizeHold?) {
        pointerEdgeBarrier.publishResizeHold(hold)
        guard !mouseWarpOwnsPointerEdgeTap, hasStartedServices, !mouseEventHandler.isLiveColumnDragActive else {
            return
        }
        if hold != nil {
            pointerEdgeBarrier.start()
            publishPointerEdgeTopology()
        } else {
            pointerEdgeBarrier.stop()
        }
    }

    func publishPointerEdgeTopology() {
        let monitors = workspaceManager.monitors
        var topology = PointerEdgeTopology()
        topology.isEnabled = isEnabled && (warpsPointer || pointerEdgeBarrier.isStarted)
            && monitors.count > 1 && !mouseEventHandler.isInputSuppressed
        topology.warpsPointer = warpsPointer
        guard topology.isEnabled else {
            pointerEdgeBarrier.publish(topology)
            return
        }
        topology.margin = CGFloat(settings.pointer.margin)
        topology.alignment = settings.pointer.crossingAlignment
        topology.flipY = NSScreen.screens.first?.frame.maxY ?? 0
        topology.monitors = monitors
        if settings.pointer.constrainToArrangement, settings.monitors.routingMode == .custom {
            topology.containment = MouseContainment(
                layout: MonitorRouting.layout(for: monitors, in: settings.monitors.arrangements),
                monitors: monitors
            )
        }
        let fins = surfaceReconciler.pointerEdgeFinSpans()
        let grid = workspaceManager.monitorRoutingGrid()
        for monitor in monitors {
            for direction in [Direction.left, .right, .up, .down] {
                let side: ParkingEdgeMaskKey.Side = switch direction {
                case .left: .left
                case .right: .right
                case .up: .top
                case .down: .bottom
                }
                let target = workspaceManager.adjacentMonitor(from: monitor.id, direction: direction, grid: grid)
                let fin = fins[ParkingEdgeMaskKey(monitorId: monitor.id, side: side)]
                guard target != nil || fin != nil else { continue }
                topology.edges[.init(monitorId: monitor.id, direction: direction)] = .init(target: target, finSpan: fin)
            }
        }
        pointerEdgeBarrier.publish(topology)
    }

    func screen(for monitorId: Monitor.ID) -> NSScreen? {
        guard let monitor = workspaceManager.monitor(byId: monitorId) else { return nil }
        return NSScreen.screens.first(where: { $0.displayId == monitor.displayId })
    }

    func retryDeferredNiriFocusWarp() {
        guard let warp = deferredNiriFocusWarp else { return }
        guard workspaceManager.nativeManagedFocusToken == warp.token,
              workspaceManager.workspace(for: warp.token) == warp.workspaceId,
              workspaceManager.monitorIdShowingWorkspace(warp.workspaceId) != nil
        else {
            deferredNiriFocusWarp = nil
            return
        }
        guard !niriLayoutHandler.hasScrollAnimation(for: warp.workspaceId) else { return }
        finishNiriFocusWarp(in: warp.workspaceId)
    }

    func finishNiriFocusWarp(in workspaceId: WorkspaceDescriptor.ID) {
        guard moveMouseToFocusedWindowEnabled,
              workspaceManager.pendingFocusedToken == nil,
              let token = workspaceManager.nativeManagedFocusToken,
              workspaceManager.workspace(for: token) == workspaceId
        else { return }

        deferredNiriFocusWarp = nil
        guard isManagedWindowDisplayable(token), intentLedger.allowsMouseToFocusedWarp(for: token) else { return }
        moveMouseToWindow(token, preferredFrame: preferredKeyboardFocusFrame(for: token))
    }

    func moveMouseToWindow(_ handle: WindowHandle, preferredFrame: CGRect? = nil) {
        moveMouseToWindow(handle.id, preferredFrame: preferredFrame)
    }

    func moveMouseToWindow(_ token: WindowToken, preferredFrame: CGRect? = nil) {
        guard !axEventHandler.suppressesMouseWarp(for: token) else {
            MouseTrace.record("focus-warp suppressed (pointer-intent) token=\(token)")
            return
        }
        guard let entry = workspaceManager.entry(for: token) else { return }
        guard let frame = preferredFrame ?? entry.axRef.flatMap(AXWindowService.framePreferFast)
            ?? shellAppWindowManager.frame(for: token)
        else { return }

        let center = frame.center

        guard NSScreen.screens.contains(where: { $0.frame.contains(center) }) else {
            MouseTrace.record("focus-warp suppressed (off-screen) token=\(token) center=\(TraceFormat.point(center))")
            return
        }

        let mouse = currentMouseLocation()
        guard !frame.contains(mouse) else {
            MouseTrace.record(
                "focus-warp suppressed (cursor-inside) token=\(token) mouse=\(TraceFormat.point(mouse))"
            )
            return
        }

        MouseTrace.record("focus-warp token=\(token) center=\(TraceFormat.point(center))")
        warpMouseCursorPosition(ScreenCoordinateSpace.toWindowServer(point: center))
        mouseWarpHandler.noteProgrammaticCursorMove(to: center)
    }
}
