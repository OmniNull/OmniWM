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
              entry.target.hostedMetadata?.role.isSheet != true, !entry.ruleEffects.hidesFocusBorder
        else {
            return nil
        }
        guard !world.hasPendingNativeFullscreenTransition(for: token) else { return nil }
        let lifecycle = world.borderLifecycle
        guard !lifecycle.hasPendingClose(for: entry) else { return nil }
        guard world.systemModalFocusToken != token else { return nil }
        let picture = world.edgePicturePresentation(for: entry)
        guard world.suppressedFocusToken != token,
              isShown(entry, world: world, lifecycle: lifecycle, hasPicture: picture != nil)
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
        return DesiredBorderSurface(
            token: entry.token, frame: frame, config: sharedConfig.applying(entry.mode, entry.ruleEffects),
            presentation: picture.map(BorderPresentation.init), isMoving: world.hasMotion(in: entry.workspaceId)
        )
    }

    @MainActor
    static func deriveInactiveBorders(
        world: borrowing WorldView,
        bounds: inout [WindowToken: InactiveBorderBounds]
    ) -> [DesiredBorderSurface] {
        deriveInactiveBorders(world: world) { entry, world in
            let model = world.cachedBorderFrame(for: entry)
            if world.hasMotion(in: entry.workspaceId) {
                bounds[entry.token] = nil
                return model ?? world.borderFrame(for: entry)
            }
            let token = entry.token
            let admission = entry.admission
            if let known = bounds[token], known.admission == admission, known.model == model {
                return known.frame
            }
            let frame = world.borderFrame(for: entry)
            if let frame, world.reportsFrameChanges(for: entry) {
                bounds[token] = InactiveBorderBounds(admission: admission, model: model, frame: frame)
            }
            return frame
        }
    }

    @MainActor
    static func deriveAnimationInactiveBorders(
        world: borrowing WorldView,
        previous: [WindowToken: DesiredBorderSurface]
    ) -> [DesiredBorderSurface] {
        deriveInactiveBorders(world: world) { entry, world in
            world.cachedBorderFrame(for: entry) ?? previous[entry.token]?.frame
        }
    }

    @MainActor
    private static func deriveInactiveBorders(
        world: borrowing WorldView,
        frame: (borrowing WindowState, borrowing WorldView) -> CGRect?
    ) -> [DesiredBorderSurface] {
        let sharedConfig = world.borderConfig
        guard sharedConfig.enabled, sharedConfig.inactiveColor != nil else { return [] }
        let hiddenApps = world.hiddenAppPIDs
        var surfaces: [DesiredBorderSurface] = []
        for workspaceId in world.visibleWorkspaceIds {
            for entry in world.entries(in: workspaceId) where entry.token != world.borderFocusToken {
                let picture = world.edgePicturePresentation(for: entry)
                guard picture != nil || entry.isModelVisible(
                          workspaceShown: true, appHidden: hiddenApps.contains(entry.pid)
                      ),
                      canBorder(entry, world: world),
                      let config = sharedConfig.inactive(entry.mode, entry.ruleEffects),
                      let surface = borderSurface(
                          for: entry, frame: picture?.frame ?? frame(entry, world), config: config,
                          picture: picture, world: world
                      )
                else { continue }
                surfaces.append(surface)
            }
        }
        return surfaces
    }

    @MainActor
    private static func canBorder(_ entry: borrowing WindowState, world: borrowing WorldView) -> Bool {
        let token = entry.token
        let isSheet = entry.target.hostedMetadata?.role.isSheet == true
        let hidesBorder = entry.ruleEffects.hidesFocusBorder
        guard !isSheet, !hidesBorder, !world.hasPendingNativeFullscreenTransition(for: token) else { return false }
        let lifecycle = world.borderLifecycle
        guard !lifecycle.hasPendingClose(for: entry) else { return false }
        guard world.systemModalFocusToken != token, world.suppressedFocusToken != token else { return false }
        let hasPicture = world.edgePicturePresentation(for: entry) != nil
        return isShown(entry, world: world, lifecycle: lifecycle, hasPicture: hasPicture)
    }

    @MainActor
    private static func borderSurface(
        for entry: borrowing WindowState,
        frame: CGRect?,
        config: BorderConfig,
        picture: NiriEdgePicturePresentation?,
        world: borrowing WorldView
    ) -> DesiredBorderSurface? {
        guard let frame, frame.width > 0, frame.height > 0 else { return nil }
        return DesiredBorderSurface(
            token: entry.token, frame: frame, config: config,
            presentation: picture.map(BorderPresentation.init), isMoving: world.hasMotion(in: entry.workspaceId)
        )
    }

    @MainActor
    static func deriveRing(world: borrowing WorldView, around token: WindowToken, config: BorderConfig)
        -> DesiredBorderSurface?
    {
        deriveRing(world: world, around: token, config: config) { entry in
            if world.hasMotion(in: entry.workspaceId), let planned = world.cachedBorderFrame(for: entry) {
                return planned
            }
            return world.borderFrame(for: entry)
        }
    }

    @MainActor
    static func deriveAnimationRing(world: borrowing WorldView, previous: DesiredBorderSurface)
        -> DesiredBorderSurface?
    {
        deriveRing(world: world, around: previous.token, config: previous.config) { entry in
            world.cachedBorderFrame(for: entry) ?? previous.frame
        }
    }

    @MainActor
    private static func deriveRing(
        world: borrowing WorldView, around token: WindowToken, config: BorderConfig,
        place: (borrowing WindowState) -> CGRect?
    ) -> DesiredBorderSurface? {
        guard let entry = world.entry(for: token), !world.borderLifecycle.hasPendingClose(for: entry) else {
            return nil
        }
        let picture = world.edgePicturePresentation(for: entry)
        guard isShown(entry, world: world, lifecycle: world.borderLifecycle, hasPicture: picture != nil),
              let frame = picture?.frame ?? place(entry), frame.width > 0, frame.height > 0
        else { return nil }
        return DesiredBorderSurface(
            token: token, frame: frame, config: config, presentation: picture.map(BorderPresentation.init),
            isMoving: world.hasMotion(in: entry.workspaceId)
        )
    }

    @MainActor
    private static func isShown(
        _ entry: borrowing WindowState, world: borrowing WorldView,
        lifecycle: borrowing WorldView.BorderLifecycle, hasPicture: Bool
    ) -> Bool {
        guard !world.hasPendingNativeFullscreenTransition(in: entry.workspaceId),
              !world.isWindowFullscreenInLayout(entry)
        else { return false }
        if !hasPicture {
            guard world.isManagedWindowDisplayable(entry), !lifecycle.isSuppressedByOrderOut(for: entry),
                  !world.spaceTopology.isDesktopWindowCoveredByFullscreen(entry.windowId)
            else { return false }
        }
        return world.isWorkspaceVisible(entry.workspaceId)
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

extension BorderPresentation {
    fileprivate init(_ picture: NiriEdgePicturePresentation) {
        self.init(
            windowId: picture.windowId, displayFrame: picture.displayFrame, scale: picture.scale,
            otherDisplayFrames: picture.otherDisplayFrames, isMoving: picture.isMoving,
            clipsToSourceDisplay: picture.clipsToSourceDisplay
        )
    }
}
