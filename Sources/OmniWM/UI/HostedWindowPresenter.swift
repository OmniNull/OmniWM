// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class HostedWindowPresenter {
    private(set) var window: NSWindow?
    private let ownedWindowRegistry: OwnedWindowRegistry
    private let presence: AppPresence
    private let orderFront: @MainActor (NSWindow) -> Void
    private var closeObserver: (any NSObjectProtocol)?

    init(
        ownedWindowRegistry: OwnedWindowRegistry = .shared,
        presence: AppPresence = .shared,
        orderFront: @escaping @MainActor (NSWindow) -> Void = { window in
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    ) {
        self.ownedWindowRegistry = ownedWindowRegistry
        self.presence = presence
        self.orderFront = orderFront
    }

    func present(
        title: String,
        styleMask: NSWindow.StyleMask,
        contentSize: NSSize,
        minSize: NSSize,
        center: (NSWindow) -> Void = { $0.center() },
        configure: (NSWindow) -> Void = { _ in },
        onWillClose: @escaping @MainActor () -> Void = {},
        onPresented: (NSWindow) -> Void = { _ in },
        content: () -> some View
    ) {
        if let window {
            presence.opened(window)
            orderFront(window)
            return
        }

        let host = NSHostingController(rootView: content())
        host.view.setFrameSize(contentSize)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize), styleMask: styleMask, backing: .buffered,
            defer: false
        )
        window.contentViewController = host
        window.title = title
        window.setContentSize(contentSize)
        window.minSize = minSize
        window.isReleasedWhenClosed = false
        configure(window)
        center(window)
        ownedWindowRegistry.register(window)
        presence.opened(window)
        orderFront(window)

        closeObserver = NotificationCenter.default
            .addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let closeObserver = self.closeObserver {
                        NotificationCenter.default.removeObserver(closeObserver)
                    }
                    self.closeObserver = nil
                    self.ownedWindowRegistry.windowWillClose(window)
                    self.window = nil
                    onWillClose()
                    self.presence.closed(window)
                }
            }
        self.window = window
        onPresented(window)
    }

    func restore() {
        if let window { presence.restore(window) }
    }

    func close() {
        window?.close()
    }
}
