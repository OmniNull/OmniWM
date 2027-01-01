// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class AppPresence {
    static let shared = AppPresence { policy in
        let app = NSApplication.shared
        app.setActivationPolicy(policy)
        guard policy == .regular, app.isActive else { return }
        NSMenu.setMenuBarVisible(false)
        NSMenu.setMenuBarVisible(true)
    }

    var hiddenChanged: (@MainActor (NSWindow, Bool) -> Void)?
    private let apply: (NSApplication.ActivationPolicy) -> Void
    private var open: [NSWindow] = []
    private var hidden: [NSWindow] = []
    private var policy: NSApplication.ActivationPolicy?
    private var hasLaunched = false
    private var keyObserver: (any NSObjectProtocol)?

    init(apply: @escaping (NSApplication.ActivationPolicy) -> Void) {
        self.apply = apply
    }

    isolated deinit {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
    }

    func launched() {
        hasLaunched = true
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: nil
        ) { [weak self] notification in
            let window = (notification.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, self.open.contains(where: { ObjectIdentifier($0) == window }) else { return }
                self.update(.regular)
            }
        }
        update(open.isEmpty ? .accessory : .regular)
    }

    func opened(_ window: NSWindow) {
        window.canHide = true
        if !open.contains(where: { $0 === window }) { open.append(window) }
        update(.regular)
        guard let index = hidden.firstIndex(where: { $0 === window }) else { return }
        hidden.remove(at: index)
        hiddenChanged?(window, false)
    }

    func closed(_ window: NSWindow) {
        open.removeAll { $0 === window }
        hidden.removeAll { $0 === window }
        if open.isEmpty { update(.accessory) }
    }

    func hide() {
        let shown = open.filter(\.isVisible)
        guard !shown.isEmpty else { return }
        open.removeAll { window in shown.contains { $0 === window } }
        hidden += shown
        for window in shown {
            window.orderOut(nil)
            hiddenChanged?(window, true)
        }
        update(.accessory)
    }

    func isHidden(_ window: NSWindow) -> Bool {
        hidden.contains { $0 === window }
    }

    func restore(_ window: NSWindow) {
        if isHidden(window) { opened(window) }
    }

    func comeForward() -> Bool {
        let windows = hidden + open.filter { $0.isVisible || $0.isMiniaturized }
        guard !windows.isEmpty else { return false }
        for window in windows {
            opened(window)
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        return true
    }

    private func update(_ policy: NSApplication.ActivationPolicy) {
        guard hasLaunched, self.policy != policy else { return }
        self.policy = policy
        apply(policy)
    }
}

extension AppDelegate {
    public func applicationWillHide(_: Notification) {
        AppPresence.shared.hide()
    }

    public func applicationDidHide(_: Notification) {
        NSApplication.shared.unhideWithoutActivation()
    }
}
