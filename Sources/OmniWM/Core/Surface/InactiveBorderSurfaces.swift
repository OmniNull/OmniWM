// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct InactiveBorderBounds {
    let admission: UInt64
    let model: CGRect?
    let frame: CGRect
}

@MainActor
final class InactiveBorderSurfaces {
    private struct Slot {
        var token: WindowToken
        let applier: BorderSurfaceApplier
        var surface: DesiredBorderSurface?
        var bounds: InactiveBorderBounds?
        var sweep: UInt32
    }

    private var slots: [Slot] = []
    private var sweep: UInt32 = 0
    private var sweptSeq: UInt64?
    var makeApplier: @MainActor (_ surfaceID: String) -> BorderSurfaceApplier = { BorderSurfaceApplier(surfaceID: $0) }
    var onNeedsReconcile: (@MainActor () -> Void)?

    func reconcile(_ world: borrowing WorldView, isAnimationStep: Bool = false, forceOrdering: Bool = false) -> Bool {
        let config = world.borderConfig
        guard world.hasStartedServices, config.enabled, config.inactiveColor != nil else {
            removeAll()
            return false
        }
        let manager = world.controller.workspaceManager
        sweep &+= 1
        sweptSeq = manager.worldSeq
        let visible = manager.visibleWorkspaceIds()
        var needsRetry = false
        for workspaceId in visible {
            for token in manager.windowQueries.tokens(in: workspaceId) {
                let index = slots.firstIndex { $0.token == token }
                var bounds = index.flatMap { slots[$0].bounds }
                let previous = index.flatMap { slots[$0].surface?.frame }
                let surface = manager.withEntry(token) { entry in
                    SurfaceDerivation.deriveInactiveBorder(
                        for: entry, world: world, config: config, bounds: &bounds,
                        place: isAnimationStep ? .animation(previous: previous) : .complete
                    )
                }
                guard let surface = surface ?? nil else { continue }
                let slot = index ?? takeSlot(for: token, visible: visible, manager: manager)
                slots[slot].bounds = bounds
                slots[slot].sweep = sweep
                let refreshesCorners = !isAnimationStep && !surface.isMoving
                    && !world.controller.axManager.hasPendingFrameWrite(for: surface.windowId)
                needsRetry = show(
                    surface, at: slot, forceOrdering: forceOrdering, refreshCornerRadii: refreshesCorners
                ) || needsRetry
            }
        }
        for index in slots.indices where slots[index].sweep != sweep { hide(at: index) }
        return needsRetry
    }

    func follow(_ world: borrowing WorldView) -> Bool {
        let manager = world.controller.workspaceManager
        guard sweptSeq == manager.worldSeq, world.controller.niriEdgePictures.isEmpty else {
            return reconcile(world, isAnimationStep: true)
        }
        var needsRetry = false
        for index in slots.indices {
            guard var surface = slots[index].surface,
                  let place = manager.withEntry(surface.token, { entry in
                      (frame: world.cachedBorderFrame(for: entry), isMoving: world.hasMotion(in: entry.workspaceId))
                  }),
                  let frame = place.frame, frame != surface.frame || place.isMoving != surface.isMoving
            else { continue }
            surface.frame = frame
            surface.isMoving = place.isMoving
            needsRetry = show(surface, at: index, forceOrdering: false, refreshCornerRadii: false) || needsRetry
        }
        return needsRetry
    }

    func isShown(_ token: WindowToken) -> Bool {
        slots.contains { $0.token == token && $0.surface != nil }
    }

    func cornerSample(for token: WindowToken) -> WindowCornerSample? {
        slots.first { $0.token == token }?.applier.rememberedCornerSample(for: token)
    }

    func token(windowId: Int) -> WindowToken? {
        slots.first { $0.token.windowId == windowId && $0.surface != nil }?.token
    }

    func hide(_ token: WindowToken) {
        guard let index = slots.firstIndex(where: { $0.token == token }) else { return }
        hide(at: index)
    }

    func invalidateBounds(for windowId: Int? = nil) {
        for index in slots.indices where windowId == nil || slots[index].token.windowId == windowId {
            slots[index].bounds = nil
        }
    }

    func invalidateShownBounds(of token: WindowToken) -> Bool {
        guard let index = slots.firstIndex(where: { $0.token == token }) else { return false }
        slots[index].bounds = nil
        return slots[index].surface != nil
    }

    func removeAll() {
        sweptSeq = nil
        guard !slots.isEmpty else { return }
        for slot in slots {
            slot.applier.cleanup()
        }
        slots.removeAll()
    }

    private func show(
        _ surface: DesiredBorderSurface, at index: Int, forceOrdering: Bool, refreshCornerRadii: Bool
    ) -> Bool {
        let outcome = slots[index].applier.apply(
            surface, forceOrdering: forceOrdering, refreshCornerRadii: refreshCornerRadii
        )
        slots[index].surface = outcome.didApply ? surface : nil
        return outcome.needsWindowLevelRetry
    }

    private func hide(at index: Int) {
        guard slots[index].surface != nil else { return }
        slots[index].applier.apply(nil, forceOrdering: false)
        slots[index].surface = nil
    }

    private func takeSlot(
        for token: WindowToken, visible: Set<WorkspaceDescriptor.ID>, manager: WorkspaceManager
    ) -> Int {
        if let index = slots.firstIndex(where: { slot in
            slot.sweep != sweep && manager.withEntry(slot.token) { visible.contains($0.workspaceId) } != true
        }) {
            slots[index].token = token
            return index
        }
        let applier = makeApplier("border-surface-\(slots.count + 1)")
        let needsReconcile: @MainActor () -> Void = { [weak self] in self?.onNeedsReconcile?() }
        applier.onWindowLevelResolved = needsReconcile
        applier.onDisplayScaleInvalidated = needsReconcile
        applier.onCornerSampleResolved = needsReconcile
        slots.append(Slot(token: token, applier: applier, sweep: sweep))
        return slots.count - 1
    }
}
