// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class QuakeTerminalPopOut: NSObject {
    private weak var manager: ShellAppWindowManager?
    private weak var panel: QuakeTerminalWindow?
    private weak var terminalContent: NSView?
    private(set) weak var titleBarBackground: NSBox?
    private(set) var window: NSWindow?
    var onClose: (() -> Void)?
    var onKeyChange: ((Bool) -> Void)?

    init(manager: ShellAppWindowManager?) {
        self.manager = manager
    }

    // Admit the tile before detaching anything so a failed admission leaves Quake usable.
    @discardableResult
    func present(from panel: QuakeTerminalWindow, focusedView: NSView?) -> Bool {
        guard window == nil, let manager, manager.controller.hasStartedServices,
              let workspace = manager.controller.activeWorkspace(),
              let content = panel.contentView else { return false }
        let tile = makeWindow(frame: panel.frame)
        guard let host = tile.contentView, let guide = tile.contentLayoutGuide as? NSLayoutGuide else {
            tile.close()
            return false
        }
        let metadata = HostedWindowMetadata(
            appId: "com.omniwm.quakeTerminal", title: tile.title,
            minimumSize: tile.minSize,
            icon: "terminal"
        )
        guard let token = manager.admit(tile, metadata: metadata, to: workspace.id) else {
            tile.close()
            return false
        }
        window = tile
        self.panel = panel
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willClose), name: NSWindow.willCloseNotification, object: tile)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            center.addObserver(self, selector: #selector(keyChanged), name: name, object: tile)
        }

        panel.isAnimating = false
        panel.orderOut(nil)
        panel.makeFirstResponder(nil)
        panel.contentView = nil
        attach(content, to: host, guide: guide)
        setTransparentTitleBar(manager.controller.settings.quakeTerminal.transparentPopOutTitleBar)
        tile.makeFirstResponder(focusedView)
        manager.focusAdmittedWindow(token, in: workspace.id)
        return true
    }

    // Keep the title bar solid independently of Ghostty's opacity and glass settings.
    private func attach(_ content: NSView, to host: NSView, guide: NSLayoutGuide) {
        let background = NSBox()
        background.boxType = .custom
        background.borderWidth = 0
        background.cornerRadius = 0
        background.titlePosition = .noTitle
        background.fillColor = .windowBackgroundColor.withAlphaComponent(1)
        background.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(background)
        titleBarBackground = background

        content.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(content)
        terminalContent = content
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: host.topAnchor),
            background.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            background.bottomAnchor.constraint(equalTo: guide.topAnchor),
            content.topAnchor.constraint(equalTo: guide.topAnchor),
            content.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: guide.trailingAnchor)
        ])
        host.layoutSubtreeIfNeeded()
    }

    func setTransparentTitleBar(_ transparent: Bool) {
        titleBarBackground?.isHidden = transparent
    }

    private func makeWindow(frame: CGRect) -> NSWindow {
        let tile = ShellAppNativeWindow(
            contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        tile.title = "Quake Terminal"
        tile.isReleasedWhenClosed = false
        tile.tabbingMode = .disallowed
        tile.animationBehavior = .none
        tile.backgroundColor = .clear
        tile.isOpaque = false
        let minimum = CGSize(
            width: QuakeTerminalGeometryPolicy.minimumFrameWidthPoints,
            height: QuakeTerminalGeometryPolicy.minimumFrameHeightPoints
        )
        let minimumFrame = tile.frameRect(forContentRect: CGRect(origin: .zero, size: minimum))
        tile.styleMask.insert(.fullSizeContentView)
        tile.titlebarAppearsTransparent = true
        tile.minSize = minimumFrame.size
        return tile
    }

    func focus() {
        guard let window else { return }
        manager?.navigateToHostedWindow(WindowToken(ownWindow: window))
    }

    @objc private func keyChanged(_ notification: Notification) {
        onKeyChange?(notification.name == NSWindow.didBecomeKeyNotification)
    }

    @objc private func willClose(_ notification: Notification) {
        guard let window else { return }
        NotificationCenter.default.removeObserver(self, name: nil, object: window)
        window.makeFirstResponder(nil)
        if let content = terminalContent {
            content.removeFromSuperview()
            content.translatesAutoresizingMaskIntoConstraints = true
            panel?.contentView = content
        }
        terminalContent = nil
        titleBarBackground = nil
        panel = nil
        self.window = nil
        onClose?()
    }
}
