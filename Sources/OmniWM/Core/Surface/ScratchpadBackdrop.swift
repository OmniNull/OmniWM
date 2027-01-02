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

struct ScratchpadBackdropArea {
    let frame: CGRect
    let windowNumber: Int
}

enum ScratchpadBackdropPlacement: Equatable {
    case unknown
    case settled
    case above(CGWindowID?)

    init(
        of backdrop: CGWindowID, members: [WindowToken], frontToBack stack: some Sequence<CGWindowID>,
        isOverlay: (CGWindowID) -> Bool
    ) {
        self = .unknown
        var followsMember = false
        for window in stack {
            if members.contains(where: { $0.windowId == Int(window) }) {
                self = .above(nil)
                followsMember = true
            } else if followsMember, window == backdrop {
                self = .settled
            } else if followsMember, isOverlay(window) {
                self = .above(nil)
            } else if followsMember {
                if self != .settled { self = .above(window) }
                followsMember = false
            }
        }
    }
}

@MainActor
final class ScratchpadBackdropManager {
    private var panels: [Monitor.ID: ScratchpadBackdropPanel] = [:]
    private var applied: [DesiredScratchpadBackdrop] = []
    private let onPress: @MainActor (Monitor.ID) -> Void

    init(onPress: @escaping @MainActor (Monitor.ID) -> Void) {
        self.onPress = onPress
    }

    isolated deinit {
        removeAll()
    }

    func apply(
        _ backdrops: [DesiredScratchpadBackdrop], animated: Bool, forceOrdering: Bool
    ) -> [ScratchpadBackdropArea] {
        applied = backdrops
        for (id, panel) in panels where !backdrops.contains(where: { $0.monitorId == id }) {
            panel.leave(animated: animated)
        }
        return backdrops.map { backdrop in
            let panel = panel(for: backdrop.monitorId)
            panel.show(backdrop, animated: animated, forceOrdering: forceOrdering)
            return ScratchpadBackdropArea(frame: backdrop.frame, windowNumber: panel.windowNumber)
        }
    }

    func reorder(animated: Bool) {
        for backdrop in applied {
            panels[backdrop.monitorId]?.show(backdrop, animated: animated, forceOrdering: true)
        }
    }

    func removeAll() {
        applied = []
        for panel in panels.values { panel.destroy() }
        panels.removeAll()
    }

    private func panel(for id: Monitor.ID) -> ScratchpadBackdropPanel {
        if let panel = panels[id] { return panel }
        let panel = ScratchpadBackdropPanel(surfaceId: "scratchpad-backdrop-\(id.displayId)") { [onPress] in
            onPress(id)
        }
        panels[id] = panel
        return panel
    }
}

@MainActor
final class ScratchpadBackdropPanel: NSPanel {
    private static let fadeTime: TimeInterval = 0.18
    private static let leastVisibleAlpha = 0.01

    private let surfaceId: String
    private var applied: DesiredScratchpadBackdrop?
    private var isShown = false
    private var fadeGeneration = 0

    init(surfaceId: String, onPress: @escaping @MainActor () -> Void) {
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
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        isRestorable = false
        animationBehavior = .none
        omniwm_window_manager_end_coordinator_capture()
        contentView = ScratchpadBackdropView(onPress: onPress)
        SurfaceCoordinator.shared.register(
            window: self,
            id: surfaceId,
            policy: SurfacePolicy(
                kind: .scratchpadBackdrop, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            )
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
        guard previous != backdrop || forceOrdering || !isShown else { return }
        applied = backdrop
        if frame != backdrop.frame { setFrame(backdrop.frame, display: false) }
        if previous?.dim != backdrop.dim {
            backgroundColor = .black.withAlphaComponent(max(backdrop.dim, Self.leastVisibleAlpha))
        }
        if previous?.blurRadius != backdrop.blurRadius {
            SkyLight.shared.setWindowBackgroundBlurRadius(UInt32(windowNumber), radius: backdrop.blurRadius)
        }
        switch placement(below: backdrop.members) {
        case .unknown:
            isShown = false
            ignoresMouseEvents = true
            fade(to: 0, animated: false)
            return
        case .settled: break
        case let .above(window):
            if !isVisible { orderFrontRegardless() }
            if let window { order(.above, directlyRelativeTo: window) } else { orderBack(nil) }
        }
        guard !isShown else { return }
        isShown = true
        ignoresMouseEvents = false
        fade(to: 1, animated: animated)
    }

    func leave(animated: Bool) {
        guard applied != nil else { return }
        applied = nil
        isShown = false
        ignoresMouseEvents = true
        fade(to: 0, animated: animated)
    }

    func destroy() {
        fadeGeneration += 1
        SurfaceCoordinator.shared.unregister(id: surfaceId)
        orderOut(nil)
        close()
    }

    private func placement(below members: [WindowToken]) -> ScratchpadBackdropPlacement {
        guard let windows = omniwm_copy_on_screen_window_ids() else { return .unknown }
        return ScratchpadBackdropPlacement(
            of: CGWindowID(windowNumber), members: members,
            frontToBack: (0 ..< CFArrayGetCount(windows)).lazy.map {
                CGWindowID(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(windows, $0)))
            },
            isOverlay: {
                SurfaceCoordinator.shared.contains(windowNumber: Int($0))
                    && NSApp.window(withWindowNumber: Int($0))?.styleMask.contains(.titled) != true
            }
        )
    }

    private func fade(to alpha: CGFloat, animated: Bool) {
        fadeGeneration += 1
        let generation = fadeGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? Self.fadeTime : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, fadeGeneration == generation, !isShown else { return }
                orderOut(nil)
            }
        }
    }
}

private final class ScratchpadBackdropView: NSView {
    private let onPress: @MainActor () -> Void

    init(onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with _: NSEvent) {
        onPress()
    }
}
