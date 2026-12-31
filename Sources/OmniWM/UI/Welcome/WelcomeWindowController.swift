// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    static let shared = WelcomeWindowController()

    private(set) var flow: WelcomeFlow?
    private(set) var practice: WelcomePractice?
    private var window: NSWindow?
    private(set) var pointer: NoticePanel?
    private weak var controller: WMController?
    private var chosenDisplay: CGDirectDisplayID?
    private var display: WelcomeDisplay?
    private var quit: @MainActor () -> Void = {}
    private var onDismiss: (@MainActor () -> Void)?
    private let registry: OwnedWindowRegistry
    private let orderFront: @MainActor (NSWindow) -> Void

    init(
        registry: OwnedWindowRegistry = .shared,
        orderFront: @escaping @MainActor (NSWindow) -> Void = { window in
            guard !(window is NSPanel) else {
                window.orderFrontRegardless()
                return
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    ) {
        self.registry = registry
        self.orderFront = orderFront
        super.init()
    }

    var isVisible: Bool {
        flow != nil
    }

    func begin(_ flow: WelcomeFlow, start: @escaping @MainActor () -> Void, quit: @escaping @MainActor () -> Void) {
        flow.start = { [weak self] in
            self?.chosenDisplay = self?.window?.screen?.displayId
            self?.window?.orderOut(nil)
            start()
        }
        self.quit = quit
        adopt(flow)
        if flow.isReadyToStart {
            flow.continueAfterPermissions()
        } else {
            show(flow.step)
        }
    }

    func continueAfterStart(
        with controller: WMController, onDismiss: @escaping @MainActor () -> Void
    ) {
        guard let flow else { return }
        settle(on: controller, onDismiss: onDismiss)
        flow.proceedAfterStart()
    }

    func show(
        settings: SettingsStore, controller: WMController, permissions: LaunchPermissionsModel,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        guard flow == nil else {
            if let window, let flow, !flow.isStarting, !flow.step.isPractice { orderFront(window) }
            return
        }
        settle(on: controller, onDismiss: onDismiss)
        quit = { NSApplication.shared.terminate(nil) }
        let flow = WelcomeFlow(
            reason: .reopened, permissions: permissions, setup: WelcomeSetup(settings: settings)
        )
        adopt(flow)
        show(flow.step)
    }

    func close() {
        let onDismiss = onDismiss
        self.onDismiss = nil
        practice?.close()
        practice = nil
        hidePointer()
        flow = nil
        if let window {
            registry.unregister(window)
            self.window = nil
            window.delegate = nil
            window.close()
        }
        controller = nil
        display = nil
        chosenDisplay = nil
        onDismiss?()
    }

    private func settle(on controller: WMController, onDismiss: @escaping @MainActor () -> Void) {
        self.controller = controller
        self.onDismiss = onDismiss
        chooseDisplay()
    }

    private func chooseDisplay() {
        guard display?.isConnected != true, let controller else { return }
        let monitor = controller.workspaceManager.monitors.first { $0.displayId == chosenDisplay }
            ?? controller.monitorForInteraction()
        display = monitor.map { WelcomeDisplay($0, of: controller) }
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        guard let flow else { return true }
        switch flow.step {
        case .allow where flow.asksForPictures: flow.continueAfterPermissions()
        case .allow: quit()
        case .choose where flow.reason == .firstRun,
             .quick where flow.reason == .firstRun: flow.skip()
        default: close()
        }
        return false
    }

    private func adopt(_ flow: WelcomeFlow) {
        self.flow = flow
        flow.finish = { [weak self] in self?.close() }
        flow.stepChanged = { [weak self] in self?.show($0) }
    }

    private func show(_ step: WelcomeStep) {
        chooseDisplay()
        guard step.isPractice else {
            practice?.close()
            practice = nil
            place(for: step)
            if step == .read { followMenuButton() } else { hidePointer() }
            return
        }
        window?.orderOut(nil)
        guard let display, let flow, let setup = flow.setup else { return }
        if practice == nil {
            practice = WelcomePractice(display: display, flow: flow, setup: setup, orderFront: orderFront)
        }
        practice?.show(step)
    }

    private func place(for step: WelcomeStep) {
        guard let flow, let window = window ?? makeWindow() else { return }
        let screen = window.isVisible ? window.screen
            : NSScreen.screens.first { $0.displayId == display?.monitor.displayId } ?? NSScreen.main
        let area = screen?.visibleFrame ?? window.frame
        let natural = WelcomeView.size(of: step, in: flow)
        let scale = min(1, (area.width - 40) / natural.width, (area.height - 40) / natural.height)
        let content = NSRect(x: 0, y: 0, width: natural.width * scale, height: natural.height * scale)
        let size = window.frameRect(forContentRect: content).size
        let center = window.isVisible ? CGPoint(x: window.frame.midX, y: window.frame.midY)
            : CGPoint(x: area.midX, y: area.midY)
        let frame = FloatingFrameGeometry.clamped(
            CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
            in: area
        )
        window.setFrame(frame, display: true, animate: window.isVisible)
        orderFront(window)
    }

    private func makeWindow() -> NSWindow? {
        guard let flow else { return nil }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: WelcomeView.size(of: flow.step, in: flow)),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = "Welcome to OmniWM"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        let view = WelcomeView(flow: flow, quit: { [weak self] in self?.quit() }, sentences: { [weak self] in
            guard let display = self?.display, let setup = flow.setup else { return [] }
            return WelcomeDesk(setup: setup, display: display).sentences
        })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        registry.register(window)
        self.window = window
        return window
    }

    private func followMenuButton() {
        controller?.surfaceReconciler.onSceneApplied = { [weak self] in self?.placePointer() }
        placePointer()
    }

    private func placePointer() {
        guard let display, let button = display.controller.menuButtonFrame(on: display.monitor) else {
            removePointerPanel()
            return
        }
        let place = WelcomePointer.place(beside: button, in: display.monitor.frame)
        if pointer?.frame == place.frame { return }
        removePointerPanel()
        let panel = NoticePanel(contentRect: place.frame, registry: registry, surfaceID: "welcome-pointer")
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: WelcomePointer(pointsUp: place.pointsUp, tip: place.tip))
        panel.letClicksThrough(registry: registry, surfaceID: "welcome-pointer")
        panel.setFrame(place.frame, display: false)
        orderFront(panel)
        pointer = panel
    }

    private func hidePointer() {
        controller?.surfaceReconciler.onSceneApplied = nil
        removePointerPanel()
    }

    private func removePointerPanel() {
        guard let pointer else { return }
        registry.unregister(pointer)
        pointer.close()
        self.pointer = nil
    }
}

struct WelcomeView: View {
    let flow: WelcomeFlow
    let quit: () -> Void
    let sentences: () -> [[WelcomePiece]]

    static func size(of step: WelcomeStep, in flow: WelcomeFlow) -> NSSize {
        switch step {
        case .choose: WelcomeChoose.size
        case .quick: WelcomeQuick.size
        case .allow: WelcomeAllow.size(for: flow)
        case .read,
             .focus,
             .gap,
             .width: WelcomeRead.size
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let natural = Self.size(of: flow.step, in: flow)
            page.frame(width: natural.width, height: natural.height)
                .scaleEffect(min(1, proxy.size.width / natural.width), anchor: .topLeading)
        }
        .background(.background)
        .ignoresSafeArea()
    }

    @ViewBuilder private var page: some View {
        let problem = flow.setup?.errorMessage
        switch flow.step {
        case .choose:
            WelcomeChoose(
                current: flow.layout, problem: problem, choose: flow.choose, quickSetup: flow.openQuickSetup,
                skip: flow.skip
            )
        case .quick:
            WelcomeQuick(preset: flow.quickPreset, problem: problem, use: flow.use, back: flow.back)
        case .allow:
            WelcomeAllow(flow: flow, quit: quit)
        case .read:
            WelcomeRead(
                sentences: sentences(), canUndo: flow.setup?.canUndo == true, problem: problem,
                undo: flow.undoEverything, done: flow.next
            )
        case .focus,
             .gap,
             .width:
            EmptyView()
        }
    }
}
