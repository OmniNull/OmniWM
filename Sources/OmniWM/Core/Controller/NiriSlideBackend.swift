// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

extension NiriSlidePresentation {
    struct Backend {
        var scene: @MainActor (WMController, CGDirectDisplayID) -> NiriSlideScene?
        var orderIn: @MainActor (NSPanel) -> Void
        var canCapture: @MainActor () -> Bool
        var windowOrder: @MainActor (CGRect) async -> [OnScreenWindow]?
        var wallpaper: @MainActor (CGRect) async -> CGImage?
        var feed: @MainActor (
            _ token: WindowToken, _ size: CGSize, _ scale: CGFloat,
            _ onFrame: @escaping @MainActor (OverviewPreviewFrame) -> Void, _ onEnd: @escaping @MainActor () -> Void
        ) -> AnyObject?
        var windowInfo: @MainActor (Set<UInt32>) async throws -> [UInt32: WindowServerInfo]?
        var motion: @MainActor (WMController, WorkspaceDescriptor.ID) -> NiriSlideMotion
        var endMotion: @MainActor (WMController, WorkspaceDescriptor.ID) -> Void
        var placeUnderFingers: @MainActor (WMController, NiriSlideSession) -> Bool
        var modifiers: @MainActor () -> NSEvent.ModifierFlags
        var sleep: @MainActor (Duration) async throws -> Void

        @MainActor
        static let live = Backend(
            scene: { $0.slideScene(on: $1) },
            orderIn: { $0.orderFrontRegardless() },
            canCapture: { ScreenCapturePermissionMonitor.shared.isGranted },
            windowOrder: { area in
                try? await SkyLight.shared.normalWindowsDeferred(in: ScreenCoordinateSpace.toWindowServer(rect: area))
            },
            wallpaper: { frame in
                try? await SkyLight.shared
                    .wallpaperPictureDeferred(in: ScreenCoordinateSpace.toWindowServer(rect: frame))
            },
            feed: { NiriSlideFeed(of: $0, size: $1, scale: $2, onFrame: $3, onEnd: $4) },
            windowInfo: { try await SkyLight.shared.queryWindowInfoDeferred(windowIds: $0) },
            motion: { $0.slideMotion(in: $1) },
            endMotion: { $0.niriLayoutHandler.cancelAnimationMotion(for: $1) },
            placeUnderFingers: { $0.placeWindowsUnderFingers(in: $1.workspaceId, monitor: $1.monitor) },
            modifiers: { NSEvent.modifierFlags },
            sleep: { try await Task.sleep(for: $0) }
        )
    }
}

enum NiriSlideMotion { case fingers, toRest, live }

extension WMController {
    func slideMotion(in workspaceId: WorkspaceDescriptor.ID) -> NiriSlideMotion {
        guard mouseEventHandler.routesClicksToPictures else { return .live }
        let driver = workspaceManager.animationDriver
        if driver.hasGesture(in: workspaceId) { return .fingers }
        guard let engine = niriEngine, engine.liveColumnMove == nil, !driver.hasEdgeScroll(in: workspaceId),
              !engine.hasAnyWindowAnimationsRunning(in: workspaceId), !engine.hasAnyColumnResizing(in: workspaceId)
        else { return .live }
        return .toRest
    }

    func placeWindowsUnderFingers(in workspaceId: WorkspaceDescriptor.ID, monitor: Monitor) -> Bool {
        guard let engine = niriEngine else { return false }
        return niriLayoutHandler.applyTrackpadMovement(in: workspaceId, engine: engine, monitor: monitor)
    }

    func slideScene(on displayId: CGDirectDisplayID) -> NiriSlideScene? {
        guard let monitor = workspaceManager.monitors.first(where: { $0.displayId == displayId }),
              let workspaceId = workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id,
              workspaceManager.activeLayoutKind(for: workspaceId) == .niri, !isOverviewOpen(), let engine = niriEngine
        else { return nil }
        let scale = layoutRefreshController.backingScale(for: monitor)
        let area = workspaceSwipeFrame(for: monitor, scale: scale)
        let columns = engine.projectedColumns(in: workspaceId)
        let visible = columns.indices.filter { index in
            !columns[index].column.isParked
                && columns[index].windows.contains { $0.renderedFrame?.intersects(area) == true }
        }
        guard let first = visible.first, let last = visible.last else { return nil }
        func tiles(in indices: some Sequence<Int>, areVisible: Bool) -> [NiriSlideScene.Tile] {
            indices.flatMap { index in
                columns[index].windows.compactMap { window in
                    (window.renderedFrame ?? window.frame).map {
                        NiriSlideScene.Tile(
                            token: window.token, size: $0.size, isVisible: areVisible,
                            isTabbed: columns[index].column.isTabbed
                        )
                    }
                }
            }
        }
        let neighbors = [first - 1, last + 1].filter(columns.indices.contains)
        return NiriSlideScene(
            workspaceId: workspaceId, monitor: monitor, area: area, scale: scale,
            tiles: tiles(in: visible, areVisible: true) + tiles(in: neighbors, areVisible: false),
            floating: workspaceManager.floatingEntries(in: workspaceId).filter { $0.hiddenState == nil }.map(\.token)
        )
    }

    func syncPicturesWhileSliding() {
        let isOn = settings.niri.picturesWhileSliding && hasStartedServices
        guard isOn != (layoutRefreshController.slidePictures != nil) else { return }
        layoutRefreshController.slidePictures?.stop()
        layoutRefreshController.slidePictures = isOn ? NiriSlidePresentation(controller: self) : nil
        layoutRefreshController.slidePictures?.setShortcuts(hotkeys.configuration.bindings)
    }
}

extension NiriLayoutHandler {
    func restingLayoutPlan(for workspaceId: WorkspaceDescriptor.ID) -> WorkspaceLayoutPlan? {
        guard let controller, let engine = controller.niriEngine,
              let monitor = controller.workspaceManager.monitor(for: workspaceId),
              let snapshot = makeWorkspaceSnapshot(
                  workspaceId: workspaceId, monitor: monitor,
                  options: SnapshotOptions(
                      viewportState: controller.workspaceManager.niriViewportState(for: workspaceId),
                      useScrollAnimationPath: true, removalSeed: nil, isActiveWorkspace: true
                  )
              )
        else { return nil }
        var plan = engine.keepingRenderedFrames(in: workspaceId) {
            buildOnDemandLayoutPlan(
                snapshot: snapshot, engine: engine, monitor: monitor, animationTime: nil, settlesAnimation: true,
                edgeTuck: .settledOnly, atRest: true
            )
        }
        plan.isSlideInFlight = true
        return plan
    }
}
