// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMLayerCorners

struct DesiredScratchpadBackdrop: Equatable {
    let monitorId: Monitor.ID
    let frame: CGRect
    let members: [WindowToken]
    let blurRadius: Int
    let dim: Double
}

enum ScratchpadBackdropOrder {
    static func lowest(of members: [CGWindowID], windowsBelow: (CGWindowID) -> [CGWindowID]?) -> CGWindowID? {
        let ids = Set(members)
        return members.first { member in
            windowsBelow(member).map { ids.isDisjoint(with: $0) } ?? false
        }
    }

    static func anchor(
        below lowest: CGWindowID, backdrop: CGWindowID, windowsBelow: [CGWindowID], isOwned: (CGWindowID) -> Bool
    ) -> CGWindowID? {
        var anchor = lowest
        var isPlaced = false
        for window in windowsBelow {
            if window == backdrop {
                isPlaced = true
            } else if isOwned(window) {
                anchor = window
                isPlaced = false
            } else {
                break
            }
        }
        return isPlaced ? nil : anchor
    }
}

enum ScratchpadBackdropRegion {
    static func rects(of frame: CGRect, excluding holes: [CGRect]) -> [CGRect] {
        holes.reduce([frame]) { rects, hole in rects.flatMap { subtract(hole, from: $0) } }
    }

    private static func subtract(_ hole: CGRect, from rect: CGRect) -> [CGRect] {
        let overlap = rect.intersection(hole)
        guard !overlap.isNull, !overlap.isEmpty else { return [rect] }
        return [
            CGRect(x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
            CGRect(x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX, height: overlap.height),
            CGRect(x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX, height: overlap.height)
        ].filter { !$0.isEmpty }
    }
}

@MainActor
final class ScratchpadBackdropManager {
    private var panels: [Monitor.ID: ScratchpadBackdropPanel] = [:]
    private var applied: [DesiredScratchpadBackdrop] = []
    var animationsEnabled: @MainActor () -> Bool = { true }
    var memberFrames: @MainActor ([WindowToken]) -> [CGRect] = { _ in [] }
    var onPress: @MainActor (Monitor.ID) -> Void = { _ in }

    isolated deinit {
        removeAll()
    }

    func apply(_ backdrops: [DesiredScratchpadBackdrop], forceOrdering: Bool) {
        applied = backdrops
        for (id, panel) in panels where !backdrops.contains(where: { $0.monitorId == id }) {
            panel.leave(animated: animationsEnabled())
        }
        for backdrop in backdrops {
            panel(for: backdrop.monitorId).show(
                backdrop, animated: animationsEnabled(), forceOrdering: forceOrdering
            )
        }
    }

    func reorder() {
        apply(applied, forceOrdering: true)
    }

    func removeAll() {
        applied = []
        for panel in panels.values {
            panel.destroy()
        }
        panels.removeAll()
    }

    private func panel(for id: Monitor.ID) -> ScratchpadBackdropPanel {
        if let panel = panels[id] { return panel }
        let panel = ScratchpadBackdropPanel(
            surfaceId: "scratchpad-backdrop-\(id.displayId)",
            memberFrames: { [weak self] in self?.memberFrames($0) ?? [] },
            onPress: { [weak self] in self?.onPress(id) }
        )
        panels[id] = panel
        return panel
    }
}

@MainActor
final class ScratchpadBackdropPanel: NSPanel {
    static let fadeTime: TimeInterval = 0.18
    private static let minimumAlpha = 0.01

    private let surfaceId: String
    private var applied: DesiredScratchpadBackdrop?
    private var fadeGeneration = 0
    private var orderCheck: Task<Void, Never>?

    init(
        surfaceId: String, memberFrames: @escaping @MainActor ([WindowToken]) -> [CGRect],
        onPress: @escaping @MainActor () -> Void
    ) {
        self.surfaceId = surfaceId
        omniwm_window_manager_begin_coordinator_capture()
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isFloatingPanel = false
        level = .normal
        isOpaque = false
        backgroundColor = .clear
        alphaValue = 0
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        isRestorable = false
        animationBehavior = .none
        omniwm_window_manager_end_coordinator_capture()

        let view = ScratchpadBackdropView(frame: .zero)
        view.onPress = { [weak self] in
            guard self?.applied != nil else { return }
            onPress()
        }
        contentView = view
        SurfaceCoordinator.shared.register(
            window: self,
            id: surfaceId,
            policy: SurfacePolicy(
                kind: .scratchpadBackdrop, hitTestPolicy: .interactive, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            ),
            regionProvider: { [weak self] in
                guard let self, let applied else { return [] }
                return ScratchpadBackdropRegion.rects(of: frame, excluding: memberFrames(applied.members))
            },
            visibilityProvider: { [weak self] in self?.applied != nil }
        )
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
        frameRect
    }

    func show(_ backdrop: DesiredScratchpadBackdrop, animated: Bool, forceOrdering: Bool) {
        let previous = applied
        guard previous != backdrop || forceOrdering else { return }
        applied = backdrop
        if frame != backdrop.frame { setFrame(backdrop.frame, display: false) }
        if previous?.dim != backdrop.dim {
            backgroundColor = NSColor.black.withAlphaComponent(max(backdrop.dim, Self.minimumAlpha))
        }
        ignoresMouseEvents = false
        if !isVisible { orderFrontRegardless() }
        order(below: backdrop.members)
        scheduleOrderCheck()
        if previous?.blurRadius != backdrop.blurRadius {
            SkyLight.shared.setWindowBackgroundBlurRadius(UInt32(windowNumber), radius: backdrop.blurRadius)
        }
        if previous == nil { fade(to: 1, animated: animated) }
    }

    func leave(animated: Bool) {
        guard applied != nil else { return }
        applied = nil
        orderCheck?.cancel()
        ignoresMouseEvents = true
        fade(to: 0, animated: animated)
    }

    func destroy() {
        applied = nil
        orderCheck?.cancel()
        fadeGeneration += 1
        SurfaceCoordinator.shared.unregister(id: surfaceId)
        orderOut(nil)
        close()
    }

    private func scheduleOrderCheck() {
        orderCheck?.cancel()
        orderCheck = Task { [weak self] in
            for delay in [Duration.milliseconds(40), .milliseconds(100), .milliseconds(400)] {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, let applied else { return }
                order(below: applied.members)
            }
        }
    }

    private func order(below members: [WindowToken]) {
        let ids = members.compactMap { CGWindowID(exactly: $0.windowId) }
        let backdrop = CGWindowID(windowNumber)
        guard let lowest = ScratchpadBackdropOrder.lowest(of: ids, windowsBelow: Self.windowsBelow),
              let anchor = ScratchpadBackdropOrder.anchor(
                  below: lowest, backdrop: backdrop, windowsBelow: Self.windowsBelow(lowest) ?? [],
                  isOwned: Self.isOverlay
              )
        else { return }
        order(.below, directlyRelativeTo: anchor)
    }

    private func fade(to alpha: CGFloat, animated: Bool) {
        fadeGeneration += 1
        let generation = fadeGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? Self.fadeTime : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fadeGeneration == generation, alpha == 0 else { return }
                self.orderOut(nil)
            }
        }
    }

    private static func isOverlay(_ window: CGWindowID) -> Bool {
        SurfaceCoordinator.shared.contains(windowNumber: Int(window))
            && NSApp.window(withWindowNumber: Int(window))?.styleMask.contains(.titled) != true
    }

    private static func windowsBelow(_ window: CGWindowID) -> [CGWindowID]? {
        guard let windows = omniwm_copy_window_ids_below(window) else { return nil }
        return (0 ..< CFArrayGetCount(windows)).compactMap {
            CGWindowID(exactly: UInt(bitPattern: CFArrayGetValueAtIndex(windows, $0)))
        }
    }
}

private final class ScratchpadBackdropView: NSView {
    var onPress: (@MainActor () -> Void)?

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with _: NSEvent) {
        onPress?()
    }
}
