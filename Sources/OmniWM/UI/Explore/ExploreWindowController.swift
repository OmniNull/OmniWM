// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class ExploreWindowController {
    static let shared = ExploreWindowController()

    private let presenter: HostedWindowPresenter
    private let orderFront: @MainActor (NSWindow) -> Void
    private let setup: @MainActor () -> WelcomeWindowController
    private(set) var session: TourSession?

    init(
        presenter: HostedWindowPresenter = HostedWindowPresenter(),
        orderFront: @escaping @MainActor (NSWindow) -> Void = { $0.orderFrontRegardless() },
        setup: @escaping @MainActor () -> WelcomeWindowController = { .shared }
    ) {
        self.presenter = presenter
        self.orderFront = orderFront
        self.setup = setup
    }

    func close() {
        session?.close()
        presenter.close()
        session = nil
    }

    func show(_ controller: WMController, on screen: NSScreen? = .main) {
        guard !setup().isVisible else {
            setup().comeForward()
            return
        }
        if let session, session.trial != nil {
            session.comeBack(goesOn: false)
            return
        }
        let display = screen?.displayId
        let session = session ?? TourSession(
            controller: controller,
            monitor: { [weak controller] in
                controller?.workspaceManager.monitors.first { $0.displayId == display }
                    ?? controller?.monitorForInteraction()
            },
            orderFront: orderFront,
            showWindow: { [weak self] isShown in
                if isShown { self?.present(on: screen) } else { self?.presenter.close() }
            },
            finish: { [weak self] in self?.presenter.close() }
        )
        self.session = session
        present(on: screen)
    }

    private func present(on screen: NSScreen?) {
        guard let session else { return }
        let area = screen?.visibleFrame ?? CGRect(origin: .zero, size: TourPage.size)
        let size = TourPage.size.fitting(in: area)
        presenter.present(
            title: "Explore OmniWM",
            styleMask: [.titled, .closable, .fullSizeContentView],
            contentSize: size,
            minSize: size,
            center: { window in
                window.setFrameOrigin(CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2))
            },
            configure: { window in
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isMovableByWindowBackground = true
            },
            onWillClose: { [weak self] in
                guard session.trial == nil else { return }
                session.close()
                self?.session = nil
            },
            content: { session.page }
        )
    }
}
