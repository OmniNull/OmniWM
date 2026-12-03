// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum SurfaceDerivation {
    private enum BorderFramePolicy {
        case complete
        case animation(previous: DesiredBorderSurface?)
    }

    @MainActor
    static func derive(world: WorldView) -> DesiredSurfaceScene {
        var retainedBounds: SettledBorderBounds?
        return derive(world: world, retainedBounds: &retainedBounds)
    }

    @MainActor
    static func derive(world: borrowing WorldView, retainedBounds: inout SettledBorderBounds?) -> DesiredSurfaceScene {
        guard world.hasStartedServices else { return .empty }
        let niriColumnsForIPC = world.publishesNiriColumnsToIPC
        let niriColumnsAreFlexOnly = !niriColumnsForIPC && world.observesScriptLayout
        return DesiredSurfaceScene(
            border: deriveBorder(world: world, retainedBounds: &retainedBounds),
            tabRails: world.tabRailInfos(),
            tabRailStyle: world.tabRailStyle,
            placeholders: world.nativeFullscreenPlaceholders(),
            bars: world.barSurfaces(),
            islands: world.islandSurfaces(),
            parkingEdgeMasks: world.parkingEdgeMasks(),
            niriColumns: niriColumnsForIPC || niriColumnsAreFlexOnly
                ? world.niriColumnSummaries(usesLiveBackingScale: niriColumnsForIPC) : [:],
            niriColumnsAreFlexOnly: niriColumnsAreFlexOnly
        )
    }

    static func deriveParkingEdgeMasks(
        monitors: [Monitor],
        spaceTopology: SpaceTopology
    ) -> [DesiredParkingEdgeMask] {
        let width: CGFloat = 1
        var masks: [DesiredParkingEdgeMask] = []
        masks.reserveCapacity(monitors.count * 2)

        for monitor in monitors {
            guard spaceTopology.isDisplayShowingFullscreenSpace(on: monitor) != true else { continue }
            let frame = monitor.visibleFrame
            guard !frame.isNull,
                  !frame.isInfinite,
                  frame.width >= width * 2,
                  frame.height > 0
            else { continue }

            masks.append(
                DesiredParkingEdgeMask(
                    key: ParkingEdgeMaskKey(monitorId: monitor.id, side: .left),
                    frame: CGRect(x: frame.minX, y: frame.minY, width: width, height: frame.height)
                )
            )
            masks.append(
                DesiredParkingEdgeMask(
                    key: ParkingEdgeMaskKey(monitorId: monitor.id, side: .right),
                    frame: CGRect(x: frame.maxX - width, y: frame.minY, width: width, height: frame.height)
                )
            )
        }

        return masks
    }

    @MainActor
    static func deriveBorder(world: WorldView) -> DesiredBorderSurface? {
        var retainedBounds: SettledBorderBounds?
        return deriveBorder(world: world, retainedBounds: &retainedBounds)
    }

    @MainActor
    static func deriveBorder(
        world: borrowing WorldView,
        retainedBounds: inout SettledBorderBounds?
    ) -> DesiredBorderSurface? {
        deriveBorder(world: world, framePolicy: .complete, retainedBounds: &retainedBounds)
    }

    @MainActor
    static func deriveAnimationBorder(
        world: WorldView,
        previous: DesiredBorderSurface?
    ) -> DesiredBorderSurface? {
        var retainedBounds: SettledBorderBounds?
        return deriveBorder(world: world, framePolicy: .animation(previous: previous), retainedBounds: &retainedBounds)
    }

    @MainActor
    private static func deriveBorder(
        world: borrowing WorldView,
        framePolicy: BorderFramePolicy,
        retainedBounds: inout SettledBorderBounds?
    ) -> DesiredBorderSurface? {
        let sharedConfig = world.borderConfig
        guard sharedConfig.enabled else { return nil }
        guard let token = world.borderFocusToken,
              let entry = world.entry(for: token),
              entry.target.hostedMetadata?.role.isSheet != true
        else {
            return nil
        }
        guard !world.hasPendingNativeFullscreenTransition(for: token) else { return nil }
        let lifecycle = world.borderLifecycle
        guard !lifecycle.hasPendingClose(for: entry) else { return nil }
        guard world.systemModalFocusToken != token else { return nil }
        let picture = world.edgePicturePresentation(for: entry)
        guard world.suppressedFocusToken != token,
              !world.hasPendingNativeFullscreenTransition(in: entry.workspaceId),
              !world.isWindowFullscreenInLayout(entry),
              picture != nil ||
              (world.isManagedWindowDisplayable(entry) && !lifecycle.isSuppressedByOrderOut(for: entry)
                  && !world.spaceTopology.isDesktopWindowCoveredByFullscreen(entry.windowId)),
              world.isWorkspaceVisible(entry.workspaceId)
        else {
            return nil
        }
        let frame: CGRect? = if let picture {
            picture.frame
        } else {
            borderFrame(
                for: entry,
                world: world,
                lifecycle: lifecycle,
                policy: framePolicy,
                retainedBounds: &retainedBounds
            )
        }
        guard let frame,
              frame.width > 0, frame.height > 0
        else {
            return nil
        }
        let metadata = entry.managedReplacementMetadata
        return DesiredBorderSurface(
            token: entry.token, frame: frame, config: sharedConfig.applying(entry.mode),
            presentation: picture.map {
                BorderPresentation(
                    windowId: $0.windowId, displayFrame: $0.displayFrame, scale: $0.scale,
                    otherDisplayFrames: $0.otherDisplayFrames, isMoving: $0.isMoving,
                    clipsToSourceDisplay: $0.clipsToSourceDisplay
                )
            },
            isMoving: world.hasMotion(in: entry.workspaceId),
            requiresOpaqueTarget: picture == nil && AXWindowService.isFinderQuickLook(
                bundleId: metadata?.bundleId, role: metadata?.role, subrole: metadata?.subrole
            )
        )
    }

    @MainActor
    private static func borderFrame(
        for entry: borrowing WindowState,
        world: borrowing WorldView,
        lifecycle: borrowing WorldView.BorderLifecycle,
        policy: BorderFramePolicy,
        retainedBounds: inout SettledBorderBounds?
    ) -> CGRect? {
        switch policy {
        case .complete:
            if world.hasMotion(in: entry.workspaceId) {
                if let planned = world.cachedBorderFrame(for: entry) { return planned }
                return world.borderFrame(for: entry)
            }
            return world.settledBorderFrame(for: entry, lifecycle: lifecycle, retainedBounds: &retainedBounds)
        case let .animation(previous):
            if let cached = world.cachedBorderFrame(for: entry) {
                return cached
            }
            guard previous?.token == entry.token else { return nil }
            return previous?.frame
        }
    }
}
