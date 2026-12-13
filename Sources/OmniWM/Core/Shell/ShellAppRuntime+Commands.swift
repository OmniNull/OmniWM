// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension ShellAppRuntime {
    func deliverCommands(
        _ requests: borrowing [ShellWidgetScriptRequest],
        mailbox: borrowing AsyncStream<ShellWidgetMessage>.Continuation?
    ) {
        guard let commandManager else { return }
        commandManager.deliverSurfaceCommands(
            requests, widget: definition.id, mailbox: mailbox,
            resources: commandManager.shellAppResources(), resolve: { [self] source, forWindowManager in
                guard !closed else { return nil }
                guard let source else {
                    var origin = ShellCommandOrigin(monitor: commandManager.shellCommandFallbackMonitor)
                    if forWindowManager { origin.isCurrent = { [weak self] in self?.closed == false } }
                    return origin
                }
                return commandOrigin(source, forWindowManager: forWindowManager)
            }
        )
    }

    private func commandOrigin(_ source: ShellWidgetCommandSource, forWindowManager: Bool) -> ShellCommandOrigin? {
        guard !closed, case let .window(rootID) = source.instance,
              let slot = slots[rootID], let window = slot.surface.view.window, let displayID = window.screen?.displayId,
              source.surfaceID == 0 || source.surfaceID == slot.surface.sourceID else { return nil }
        var origin = ShellCommandOrigin(monitor: Monitor.ID(displayId: displayID))
        if forWindowManager {
            origin.anchor = slot.surface.screenAnchor
            origin.isCurrent = { [weak self, weak slot, weak window] in
                guard let self, let slot, let window else { return false }
                return !closed && slots[rootID] === slot && slot.surface.view.window === window
            }
        }
        return origin
    }
}
