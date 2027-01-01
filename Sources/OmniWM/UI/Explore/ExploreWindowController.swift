// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class ExploreWindowController {
    static let shared = ExploreWindowController()

    private let presenter: HostedWindowPresenter
    private var onClose: (@MainActor () -> Void)?

    init(presenter: HostedWindowPresenter = HostedWindowPresenter()) {
        self.presenter = presenter
    }

    var hasNextStep: Bool {
        onClose != nil
    }

    func show(_ controller: WMController, on screen: NSScreen? = .main, onClose: (@MainActor () -> Void)? = nil) {
        if let onClose { self.onClose = onClose }
        let area = screen?.visibleFrame ?? CGRect(origin: .zero, size: ExploreView.size)
        let size = ExploreView.size.fitting(in: area)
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
                let onClose = self?.onClose
                self?.onClose = nil
                onClose?()
            },
            content: {
                ExploreView(
                    groups: { ExploreGroup.all(for: controller) }, open: { $0.open(controller) },
                    done: { [weak self] in self?.presenter.close() }
                )
            }
        )
    }
}
