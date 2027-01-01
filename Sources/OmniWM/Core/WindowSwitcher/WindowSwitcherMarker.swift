// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class WindowSwitcherMarker {
    private enum WindowOrder {
        case unknown
        case unasked
        case known([UInt32: Int])
    }

    let ring: WindowSwitcherRing
    let spotlight: WindowSwitcherSpotlight
    private let windowRanks: () -> [UInt32: Int]
    private var order = WindowOrder.unknown
    private var tracked: DesiredBorderSurface?
    private var seen: DesiredBorderSurface?

    init(
        ring: WindowSwitcherRing, spotlight: WindowSwitcherSpotlight,
        windowRanks: @escaping () -> [UInt32: Int] = { SkyLight.shared.onScreenWindowRanksFrontToBack() }
    ) {
        self.ring = ring
        self.spotlight = spotlight
        self.windowRanks = windowRanks
    }

    func mark(_ tile: WindowSwitcherTile?, look: WindowSwitcherLook, panel: NSPanel, controller: WMController) {
        let world = WorldView(controller: controller)
        order = .unknown
        tracked = look == .name ? nil : tile.flatMap {
            find($0.item.handle.id, world: world, manager: controller.workspaceManager)
        }
        if look == .place {
            spotlight.open(
                monitors: controller.workspaceManager.monitors, fades: controller.motionPolicy.userAnimationsEnabled,
                appearance: panel.effectiveAppearance, registry: controller.ownedWindowRegistry
            )
        } else {
            spotlight.close()
        }
        let size = look == .place ? tracked?.frame.size ?? tile.flatMap { size(of: $0.item, world: world) } : nil
        show(tile, size: size, look: look, panel: panel, controller: controller)
    }

    func follow(
        _ tile: WindowSwitcherTile?, look: WindowSwitcherLook, panel: NSPanel, controller: WMController
    ) -> Bool {
        guard let last = tracked, let tile else { return false }
        let wasSeen = seen != nil
        if case .unknown = order { order = .unasked }
        tracked = SurfaceDerivation.deriveAnimationRing(world: WorldView(controller: controller), previous: last)
        show(tile, size: tracked?.frame.size ?? last.frame.size, look: look, panel: panel, controller: controller)
        return wasSeen != (seen != nil)
    }

    func close() {
        tracked = nil
        seen = nil
        order = .unknown
        ring.show(nil)
        spotlight.close()
    }

    func isOnScreen(_ item: WindowSwitcherItem, controller: WMController) -> Bool {
        let world = WorldView(controller: controller), manager = controller.workspaceManager
        guard let entry = world.entry(for: item.handle.id), world.isWorkspaceVisible(entry.workspaceId),
              let monitor = manager.monitor(for: entry.workspaceId)
        else { return false }
        return world.cachedBorderFrame(for: entry)
            .map { WindowSwitcherVisibility(of: $0, on: monitor.frame).isEnough } ?? true
    }

    func pictureSize(of item: WindowSwitcherItem, controller: WMController) -> CGSize? {
        if let target = spotlight.target, target.item.handle === item.handle {
            return spotlight.pictureSize(for: target.size)
        }
        return spotlight.pictureSize(for: size(of: item, world: WorldView(controller: controller)))
    }

    private func show(
        _ tile: WindowSwitcherTile?, size: CGSize?, look: WindowSwitcherLook, panel: NSPanel, controller: WMController
    ) {
        let manager = controller.workspaceManager
        let workspace = tile.flatMap { manager.workspace(for: $0.item.handle.id) }
        let monitor = workspace.flatMap { manager.monitor(for: $0) }
        seen = nil
        if let tracked, let workspace, let monitor,
           isSeen(
               tracked, in: workspace, on: monitor.frame, strip: look == .place ? panel.frame : nil,
               controller: controller
           )
        {
            seen = tracked
        }
        let corners = seen.flatMap { controller.surfaceReconciler.cornerSample(for: $0.token) }
        ring.show(look == .picture ? seen : nil, corners: corners)
        guard look == .place else { return }
        spotlight.show(tile.map {
            WindowSwitcherSpotlight.Target(
                item: $0.item, name: $0.name, place: seen?.frame, display: monitor?.displayId,
                radii: corners?.radii ?? .systemDefault, size: size
            )
        }, strip: panel.frame)
    }

    private func find(
        _ token: WindowToken, world: borrowing WorldView, manager: WorkspaceManager
    ) -> DesiredBorderSurface? {
        guard let workspace = manager.workspace(for: token), !manager.isInactiveTabMember(token, in: workspace) else {
            return nil
        }
        return SurfaceDerivation.deriveRing(world: world, around: token, config: ring.config)
    }

    private func size(of item: WindowSwitcherItem, world: borrowing WorldView) -> CGSize? {
        world.entry(for: item.handle.id).flatMap {
            world.cachedBorderFrame(for: $0) ?? world.observedWindowBounds(windowId: $0.windowId)
        }?.size
    }

    private func isSeen(
        _ window: DesiredBorderSurface, in workspace: WorkspaceDescriptor.ID, on display: CGRect, strip: CGRect?,
        controller: WMController
    ) -> Bool {
        var visibility = WindowSwitcherVisibility(of: window.frame, on: display)
        guard let strip, visibility.isEnough else { return visibility.isEnough }
        visibility.cover(with: strip)
        guard visibility.isEnough else { return false }
        let world = WorldView(controller: controller)
        var others: [(windowId: UInt32, frame: CGRect)] = []
        for mode in [TrackedWindowMode.tiling, .floating] {
            controller.workspaceManager.windowQueries.forEachWindowForLayoutSnapshot(in: workspace, mode: mode) {
                guard $0.token != window.token, let frame = world.cachedBorderFrame(for: $0),
                      frame.intersects(window.frame), world.isManagedWindowDisplayable($0)
                else { return }
                others.append((UInt32($0.windowId), frame))
            }
        }
        var worst = visibility
        for other in others { worst.cover(with: other.frame) }
        if worst.isEnough { return true }
        if case .unknown = order { order = .known(windowRanks()) }
        guard case let .known(ranks) = order, let own = ranks[UInt32(window.token.windowId)] else { return true }
        for other in others where ranks[other.windowId].map({ $0 < own }) == true {
            visibility.cover(with: other.frame)
        }
        return visibility.isEnough
    }
}
