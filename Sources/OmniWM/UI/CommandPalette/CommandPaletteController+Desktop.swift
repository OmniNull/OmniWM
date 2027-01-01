// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension CommandPaletteController {
    func beginShellDesktopFocus(_ window: NSWindow, child: NSWindow?) throws -> ShellDesktopSource.FocusEnd {
        guard isVisible, presentation.panel === window else {
            throw ShellResourceFailure("source_surface_unavailable")
        }
        guard launcherQuickLook == nil, shellDesktopFocus == nil else { throw ShellResourceFailure("picker_busy") }
        let token = ShellInvocation.next()
        shellDesktopFocus = token
        let presentation = presentation
        if let child { presentation.registerOwnedChild(child) }
        return { [weak self, weak presentation, weak window, weak child] resume in
            if let child { presentation?.unregisterOwnedChild(child) }
            guard let self, shellDesktopFocus == token else { return }
            shellDesktopFocus = nil
            if resume, isVisible, let window, presentation?.panel === window,
               ShellWidgetHost.shouldResumePickerFocus(
                   sourceCurrent: window.isVisible, current: NSApp.keyWindow,
                   parent: window, child: child, appActive: NSApp.isActive
               )
            {
                takeKeyboard(window)
            }
        }
    }
}
