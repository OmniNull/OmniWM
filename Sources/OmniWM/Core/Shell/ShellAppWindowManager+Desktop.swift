// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension ShellAppWindowManager {
    func configureDesktop(for runtime: ShellAppRuntime) {
        let bar = controller.workspaceBarManager
        runtime.desktopPresentations = bar.shellDesktopPresentations
        runtime.desktopPrompts = bar.shellPermissionPrompts
        runtime.beginDesktopFocus = { [weak self] window, child, slot in
            guard let self else { throw ShellResourceFailure("source_surface_unavailable") }
            return try beginDesktopFocus(window, child: child, slot: slot)
        }
    }

    private func beginDesktopFocus(
        _ window: NSWindow, child: NSWindow?, slot: ShellAppRuntime.Slot
    ) throws -> ShellDesktopSource.FocusEnd {
        let token = WindowToken(pid: getpid(), windowId: window.windowNumber)
        guard windows[token] === window, self.slot(for: token) === slot,
              activeSheet(for: token).map({ $0 == token }) != false, window.attachedSheet == nil
        else { throw ShellResourceFailure("source_surface_unavailable") }
        guard slot.desktopFocus == nil else { throw ShellResourceFailure("picker_busy") }
        let presentation = ShellInvocation.next()
        slot.desktopFocus = presentation
        let registry = controller.ownedWindowRegistry
        if let child { registry.register(child) }
        activateApplication()
        window.makeKey()
        focusWithoutRaising(token)
        return { [weak self, weak slot, weak window, weak child] resume in
            guard let slot, slot.desktopFocus == presentation else {
                if let child { registry.unregister(child) }
                return
            }
            slot.desktopFocus = nil
            if let child { registry.unregister(child) }
            guard let self, let window, resume, windows[token] === window,
                  activeSheet(for: token).map({ $0 == token }) != false,
                  ShellWidgetHost.shouldResumePickerFocus(
                      sourceCurrent: window.isVisible, current: NSApp.keyWindow,
                      parent: window, child: child, appActive: NSApp.isActive
                  )
            else { return }
            window.makeKey()
            focusWithoutRaising(token)
        }
    }
}
