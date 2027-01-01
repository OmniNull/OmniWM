// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    static let shared = WelcomeWindowController()

    private(set) var flow: WelcomeFlow?
    private(set) var practice: WelcomePractice?
    private(set) var extras: FeatureAccessModel?
    private var window: NSWindow?
    private(set) var pointer: NoticePanel?
    private weak var controller: WMController?
    private var runtimeState: RuntimeStateStore?
    private var chosenDisplay: CGDirectDisplayID?
    private var display: WelcomeDisplay?
    private var quit: @MainActor () -> Void = {}
    private var onDismiss: (@MainActor () -> Void)?
    private let registry: OwnedWindowRegistry
    private let presence: AppPresence
    private let permissions: @MainActor () -> LaunchPermissionsModel
    private let orderFront: @MainActor (NSWindow) -> Void
    private let access: @MainActor (WMController?) -> FeatureAccessModel.Environment
    private(set) var session: TourSession?
    private let closeExplore: @MainActor () -> Void

    init(
        registry: OwnedWindowRegistry = .shared,
        presence: AppPresence = .shared,
        permissions: @escaping @MainActor () -> LaunchPermissionsModel = { LaunchPermissionsModel() },
        access: @escaping @MainActor (WMController?) -> FeatureAccessModel.Environment = FeatureAccessModel.Environment
            .live,
        closeExplore: @escaping @MainActor () -> Void = { ExploreWindowController.shared.close() },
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
        self.presence = presence
        self.permissions = permissions
        self.orderFront = orderFront
        self.access = access
        self.closeExplore = closeExplore
        super.init()
    }

    var isVisible: Bool {
        flow != nil
    }

    func begin(
        _ flow: WelcomeFlow, runtimeState: RuntimeStateStore, start: @escaping @MainActor () -> Void,
        quit: @escaping @MainActor () -> Void
    ) {
        flow.start = { [weak self] in
            self?.chosenDisplay = self?.window?.screen?.displayId
            self?.window?.orderOut(nil)
            start()
        }
        self.quit = quit
        self.runtimeState = flow.reason == .permissionsOnly ? nil : runtimeState
        adopt(flow)
        flow.resume()
        show(flow.step)
    }

    func continueAfterStart(
        with controller: WMController, onDismiss: @escaping @MainActor () -> Void
    ) {
        guard let flow else { return }
        settle(on: controller, onDismiss: onDismiss)
        flow.proceedAfterStart()
    }

    func show(
        settings: SettingsStore, controller: WMController, onDismiss: @escaping @MainActor () -> Void
    ) {
        guard flow == nil else {
            comeForward()
            return
        }
        closeExplore()
        settle(on: controller, onDismiss: onDismiss)
        let runtimeState = settings.runtimeState
        self.runtimeState = runtimeState
        quit = { NSApplication.shared.terminate(nil) }
        let flow = WelcomeFlow(
            reason: .reopened, permissions: permissions(), plan: runtimeState.welcomePlan,
            setup: WelcomeSetup(settings: settings)
        )
        flow.remember = { runtimeState.welcomePlan = $0 }
        adopt(flow)
        flow.resume()
        show(flow.step)
    }

    func close() {
        runtimeState?.featureAccessPlace = nil
        if flow?.reason == .reopened { runtimeState?.welcomePlan = nil }
        runtimeState = nil
        let onDismiss = onDismiss
        self.onDismiss = nil
        practice?.close()
        practice = nil
        endTour()
        extras = nil
        hidePointer()
        flow = nil
        if let window {
            registry.unregister(window)
            self.window = nil
            window.delegate = nil
            window.close()
            presence.closed(window)
        }
        controller = nil
        display = nil
        chosenDisplay = nil
        onDismiss?()
    }

    func comeForward() {
        if let session, session.trial != nil {
            session.comeBack(goesOn: false)
        } else if let window, let flow, !flow.isStarting, !flow.step.isOnDesktop {
            presence.opened(window)
            orderFront(window)
        }
    }

    private var mustSeeTour: Bool {
        flow?.step == .tour && flow?.reason == .firstRun
    }

    private func beginTour() {
        guard session == nil, let flow, let controller else { return }
        let session = TourSession(
            controller: controller, isRequired: flow.reason == .firstRun,
            monitor: { [weak self] in
                self?.chooseDisplay()
                return self?.display?.monitor
            },
            orderFront: orderFront,
            showWindow: { [weak self] in if $0 { self?.place(for: .tour) } else { self?.window?.orderOut(nil) } },
            finish: flow.next
        )
        flow.setup?.tourEdits = session.tour.undo
        self.session = session
    }

    private func endTour() {
        session?.close()
        session = nil
    }

    private func settle(on controller: WMController, onDismiss: @escaping @MainActor () -> Void) {
        self.controller = controller
        self.onDismiss = onDismiss
        chooseDisplay()
    }

    private func prepareExtras() -> Bool {
        let withBar = flow?.plan?.preset?.showBar ?? controller?.settings.workspaceBar.enabled ?? true
        let model = FeatureAccessModel(
            features: FeatureAccess.offered(withBar: withBar), environment: access(controller),
            place: runtimeState?.featureAccessPlace
        )
        model.remember = { [weak self] in self?.runtimeState?.featureAccessPlace = $0 }
        model.waitingChanged = { [weak self] in
            if self?.flow?.step == .extras { self?.place(for: .extras) }
        }
        extras = model
        return !model.missing.isEmpty
    }

    private func chooseDisplay() {
        guard display?.isConnected != true, let controller else { return }
        let monitor = controller.workspaceManager.monitors.first { $0.displayId == chosenDisplay }
            ?? controller.monitorForInteraction()
        display = monitor.map { WelcomeDisplay($0, of: controller) }
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        guard let flow else { return true }
        guard !mustSeeTour else { return false }
        if flow.start == nil { close() } else { quit() }
        return false
    }

    private func adopt(_ flow: WelcomeFlow) {
        self.flow = flow
        flow.finish = { [weak self] in self?.close() }
        flow.stepChanged = { [weak self] in self?.show($0) }
        flow.offersExtras = { [weak self] in self?.prepareExtras() == true }
    }

    private func show(_ step: WelcomeStep) {
        chooseDisplay()
        if step != .extras, step != .allow { runtimeState?.featureAccessPlace = nil }
        if step == .tour { beginTour() } else { endTour() }
        guard step.isOnDesktop else {
            practice?.close()
            practice = nil
            place(for: step)
            if step == .read { followMenuButton() } else { hidePointer() }
            return
        }
        window?.orderOut(nil)
        guard let display, let flow, let setup = flow.setup else { return }
        if practice == nil {
            hidePointer()
            practice = WelcomePractice(display: display, flow: flow, setup: setup, orderFront: orderFront)
        }
        practice?.show(step)
    }

    private func place(for step: WelcomeStep) {
        guard let flow, let window = window ?? makeWindow() else { return }
        let screen = window.isVisible ? window.screen
            : NSScreen.screens.first { $0.displayId == display?.monitor.displayId } ?? NSScreen.main
        let area = screen?.visibleFrame ?? window.frame
        let wasBeside = window.level == .floating
        let isBeside = switch step {
        case .allow: flow.stage.isBesideSettings
        case .extras: extras?.waiting != nil
        default: false
        }
        window.level = isBeside ? .floating : .normal
        let stays = mustSeeTour || step == .allow && flow.stage == .ask
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = stays
        }
        let content = WelcomeView.size(of: step, in: flow, extras: extras).fitting(in: area)
        let size = window.frameRect(forContentRect: CGRect(origin: .zero, size: content)).size
        let center = isBeside ? CGPoint(x: area.minX + 20 + size.width / 2, y: area.midY)
            : window.isVisible && !wasBeside ? CGPoint(x: window.frame.midX, y: window.frame.midY)
            : CGPoint(x: area.midX, y: area.midY)
        let frame = FloatingFrameGeometry.clamped(
            CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
            in: area
        )
        window.setFrame(frame, display: true, animate: window.isVisible)
        presence.opened(window)
        orderFront(window)
    }

    private func makeWindow() -> NSWindow? {
        guard let flow else { return nil }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: WelcomeView.size(of: flow.step, in: flow, extras: extras)),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = "Welcome to OmniWM"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        let view = WelcomeView(flow: flow, extras: { [weak self] in self?.extras }, quit: { [weak self] in
            self?.quit()
        }, tour: { [weak self] in self?.session?.page }, sentences: { [weak self] in
            guard let display = self?.display, let setup = flow.setup else { return [] }
            return WelcomeDesk(setup: setup, display: display, adjust: flow.adjust).sentences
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
    let extras: () -> FeatureAccessModel?
    let quit: () -> Void
    let tour: () -> TourPage?
    let sentences: () -> [[WelcomePiece]]

    static func size(of step: WelcomeStep, in flow: WelcomeFlow, extras: FeatureAccessModel?) -> NSSize {
        switch step {
        case .choose: WelcomeChoose.size
        case .quick: WelcomeQuick.size
        case .allow,
             .ready: WelcomeAllow.size(for: flow)
        case .extras: extras?.waiting == nil ? WelcomeExtras.size : WelcomeSettingsHelper.size
        case .tour: TourPage.size
        case .read,
             .focus,
             .move,
             .overview,
             .gap,
             .width: WelcomeRead.size
        }
    }

    var body: some View {
        if flow.step == .tour { tour() } else {
            ScaledPage(natural: Self.size(of: flow.step, in: flow, extras: extras())) { page }
        }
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
        case .allow,
             .ready:
            WelcomeAllow(flow: flow, quit: quit)
        case .extras:
            if let extras = extras() { WelcomeExtras(model: extras, parts: flow.parts, next: flow.next) }
        case .read:
            WelcomeRead(
                sentences: sentences(), canUndo: flow.setup?.canUndo == true, problem: problem,
                undo: flow.undoSetup, done: flow.next
            )
        case .focus,
             .move,
             .overview,
             .tour,
             .gap,
             .width:
            EmptyView()
        }
    }
}
