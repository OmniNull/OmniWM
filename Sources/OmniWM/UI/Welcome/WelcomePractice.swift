// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class WelcomePractice {
    private let controller: WMController
    private let flow: WelcomeFlow
    private let orderFront: @MainActor (NSWindow) -> Void
    let model: WelcomePracticeModel
    private(set) var card: NoticePanel?
    private(set) var overlay: NoticePanel?
    private var overlayStep: WelcomeStep?
    private var observers: [any NSObjectProtocol] = []

    init(
        display: WelcomeDisplay, flow: WelcomeFlow, setup: WelcomeSetup,
        orderFront: @escaping @MainActor (NSWindow) -> Void
    ) {
        controller = display.controller
        self.flow = flow
        self.orderFront = orderFront
        model = WelcomePracticeModel(display: display, setup: setup)
    }

    func show(_ step: WelcomeStep) {
        observe()
        model.endGapDrag()
        model.refresh(for: step)
        let area = model.monitor.visibleFrame, size = WelcomePracticeCard.size(of: step)
        let frame = CGRect(
            x: area.midX - size.width / 2, y: area.minY + 26, width: size.width, height: size.height
        )
        placeOverlay(for: step)
        if let card {
            card.setFrame(frame, display: true)
        } else {
            card = panel(
                "welcome-practice-card", frame: frame, content: WelcomePracticeCard(model: model, flow: flow)
            )
        }
        card.map(orderFront)
    }

    func close() {
        model.endGapDrag()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        controller.surfaceReconciler.onSceneApplied = nil
        card.map(discard)
        card = nil
        overlay.map(discard)
        overlay = nil
        overlayStep = nil
    }

    private func discard(_ panel: NoticePanel) {
        controller.ownedWindowRegistry.unregister(panel)
        panel.close()
    }

    private func observe() {
        guard observers.isEmpty else { return }
        observers = [Notification.Name.omniwmFocusChanged, .omniwmOverviewVisibilityChanged].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            }
        }
        controller.surfaceReconciler.onSceneApplied = { [weak self] in self?.changed() }
    }

    private func changed() {
        guard model.display.isConnected else {
            flow.endPractice()
            return
        }
        let hadOverlay = overlay != nil
        model.refresh(for: flow.step)
        placeOverlay(for: flow.step)
        if !hadOverlay, overlay != nil { card.map(orderFront) }
    }

    private func overlayFrame(for step: WelcomeStep) -> CGRect? {
        switch step {
        case .focus,
             .move,
             .width: model.monitor.frame
        case .gap: model.gapPlace.map(WelcomeGapHandle.frame)
        default: nil
        }
    }

    private func placeOverlay(for step: WelcomeStep) {
        let frame = overlayFrame(for: step)
        if overlayStep != step || frame == nil {
            overlay.map(discard)
            overlay = nil
        }
        overlayStep = step
        guard let frame else { return }
        if let overlay {
            if overlay.frame != frame { overlay.setFrame(frame, display: true) }
            return
        }
        let id = "welcome-practice-mark"
        let panel = switch step {
        case .focus: panel(id, frame: frame, content: WelcomeFocusMark(model: model))
        case .move: panel(id, frame: frame, content: WelcomeMoveMark(model: model))
        case .gap: panel(id, frame: frame, content: WelcomeGapHandle(model: model))
        default: panel(id, frame: frame, content: WelcomeWidthFrame(model: model))
        }
        if step == .focus || step == .move { panel.letClicksThrough(
            registry: controller.ownedWindowRegistry,
            surfaceID: id
        ) }
        orderFront(panel)
        overlay = panel
    }

    private func panel(_ id: String, frame: CGRect, content: some View) -> NoticePanel {
        let panel = NoticePanel(contentRect: frame, registry: controller.ownedWindowRegistry, surfaceID: id)
        panel.hasShadow = false
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setFrame(frame, display: false)
        return panel
    }
}

extension NoticePanel {
    func letClicksThrough(registry: OwnedWindowRegistry, surfaceID: String) {
        ignoresMouseEvents = true
        registry.unregister(self)
        registry.register(self, surfaceId: surfaceID, policy: SurfacePolicy(
            kind: .utility, hitTestPolicy: .passthrough, capturePolicy: .excluded,
            suppressesManagedFocusRecovery: false
        ))
    }
}
