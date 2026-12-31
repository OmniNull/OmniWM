// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMScriptHost
import OmniWMShellCore

@MainActor
enum WorkspaceBarMenuButton {
    static func contains(_ event: NSEvent?, in window: NSWindow) -> Bool {
        guard let event, event.window === window,
              let content = window.contentView
        else { return false }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var view = content.hitTest(point)
        while let candidate = view {
            if let shell = candidate as? ShellSurfaceView {
                return shell.command(at: event) == ShellRequest.statusMenuCommand
            }
            view = candidate.superview
        }
        return false
    }
}

extension WMController {
    func menuButtonFrame(on monitor: Monitor) -> CGRect? {
        if let frame = workspaceBarManager.menuButtonFrame(on: monitor.id) { return frame }
        guard let button = statusBarController?.statusButton, let window = button.window, window.isVisible,
              monitor.frame.intersects(window.frame)
        else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
}

extension WorkspaceBarManager {
    fileprivate func menuButtonFrame(on monitor: Monitor.ID) -> CGRect? {
        shellHost?.widgets.values.lazy.flatMap(\.instances).compactMap { key, instance in
            key.monitor == monitor && key.placement == .bar ? instance.surface?.menuButtonFrame : nil
        }.first
    }
}

extension ShellWidgetSurface {
    fileprivate var menuButtonFrame: CGRect? {
        guard let text, view.window != nil else { return nil }
        return layout.core.elements { content in
            let action = content.action
            return action != 0 && action & OMNI_ACTION_HANDLER == 0 && action != OMNI_ACTION_POPOUT
                && text.string(action) == ShellRequest.statusMenuCommand
        }.first.map { anchor(of: $0).frame }
    }
}
