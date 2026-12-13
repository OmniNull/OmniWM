// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension CommandPaletteShellPresenter {
    func deliverCommands(
        _ requests: borrowing [ShellWidgetScriptRequest],
        mailbox: borrowing AsyncStream<ShellWidgetMessage>.Continuation?
    ) {
        guard let commandManager else { return }
        commandManager.deliverSurfaceCommands(
            requests, widget: ShellWidgetHost.commandPaletteWidget, mailbox: mailbox,
            resources: surface.resources, resolve: commandOrigin
        )
    }

    private func commandOrigin(_ source: ShellWidgetCommandSource?, forWindowManager: Bool) -> ShellCommandOrigin? {
        guard let window = desktopWindow, let displayID = window.screen?.displayId,
              source == nil || source?.instance == .bar(key),
              source?.surfaceID ?? 0 == 0 || source?.surfaceID == desktopSourceID else { return nil }
        var origin = ShellCommandOrigin(monitor: Monitor.ID(displayId: displayID))
        if forWindowManager {
            let sourceID = desktopSourceID
            origin.anchor = surface.screenAnchor
            origin.isCurrent = { [weak self, weak window] in
                guard let self, let window else { return false }
                return desktopSourceID == sourceID && desktopWindow === window
            }
        }
        return origin
    }
}
