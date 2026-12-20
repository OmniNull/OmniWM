// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension MouseEventHandler {
    func handleModifierCrossing(
        at location: CGPoint, released: Bool, from source: WorkspaceDescriptor.ID,
        to destination: Monitor, controller: borrowing WMController
    ) {
        let dwindle = state.moveLayout == .dwindle
        guard let token = dwindle ? controller.dwindleEngine?.liveMoveToken : liveDragSession?.carriedWindow?.token
        else {
            cancelActiveMouseInteraction()
            return
        }
        if released {
            if dwindle {
                _ = cancelCarriedDwindleMove(controller)
                clearMoveInteractionState()
                NSCursor.arrow.set()
            } else {
                cancelLiveColumnDrag(refresh: false)
            }
        } else if !dwindle, livePointer.location != nil {
            endLiveEdgeScroll()
            cancelLiveHoverCheck()
            cancelLiveDragFollowUp()
            livePointer.location = nil
        }
        let target = classifyCrossDisplayDrop(
            at: location, sourceToken: token, from: source, to: destination, controller: controller
        )
        if released {
            guard case let .crossDisplay(drop) = target, let plan = controller.crossDisplayDropPlan(for: drop),
                  controller.performCrossDisplayDrop(plan)
            else {
                if !dwindle, let engine = controller.niriEngine {
                    refreshLiveColumnLayout(in: source, engine: engine)
                } else {
                    restoreManagedMove(in: source)
                }
                return
            }
        } else if case let .crossDisplay(drop) = target {
            showModifierDrop(drop.previewFrame.intersection(destination.frame), controller: controller)
        } else {
            hideModifierDrop()
        }
    }

    private func showModifierDrop(_ frame: CGRect, controller: borrowing WMController) {
        guard state.modifierDropFrame != frame else { return }
        let reveal = state.modifierDropFrame == nil
        state.modifierDropFrame = frame
        guard controller.hasStartedServices else { return }
        let panel: ModifierDropPanel
        if let existing = modifierDropPanel {
            panel = existing
            panel.setFrame(frame, display: true)
        } else {
            panel = ModifierDropPanel(frame: frame)
            modifierDropPanel = panel
            controller.ownedWindowRegistry.register(
                panel, surfaceId: "modifier-drop-\(ObjectIdentifier(panel).hashValue)",
                policy: SurfacePolicy(
                    kind: .dragGhost, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                    suppressesManagedFocusRecovery: false
                ),
                visibilityProvider: { [weak self] in self?.state.modifierDropFrame != nil }
            )
        }
        if reveal { panel.reveal() }
    }

    func hideModifierDrop() {
        guard state.modifierDropFrame != nil else { return }
        state.modifierDropFrame = nil
        modifierDropPanel?.hidePreview()
    }

    func destroyModifierDropPanel() {
        guard let panel = modifierDropPanel else { return }
        controller?.ownedWindowRegistry.unregister(panel)
        panel.close()
        modifierDropPanel = nil
    }
}

@MainActor
final class ModifierDropPanel: NSPanel {
    init(frame: CGRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.borderWidth = 2
        view.layer?.cornerRadius = 10
        contentView = view
    }

    func reveal() {
        let accent = NSColor.controlAccentColor
        contentView?.layer?.backgroundColor = accent.withAlphaComponent(0.18).cgColor
        contentView?.layer?.borderColor = accent.cgColor
        if !isVisible || !SkyLight.shared.transactionOrder(UInt32(windowNumber), .above) {
            orderFrontRegardless()
        }
    }

    func hidePreview() {
        if !SkyLight.shared.transactionOrder(UInt32(windowNumber), .out) {
            orderOut(nil)
        }
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }
}
