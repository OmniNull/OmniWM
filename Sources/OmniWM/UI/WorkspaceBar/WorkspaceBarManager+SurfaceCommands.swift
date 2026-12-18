// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    var shellCommandFallbackMonitor: Monitor.ID {
        controller?.workspaceManager.interactionMonitorId ?? Monitor
            .ID(displayId: NSScreen.main?.displayId ?? CGMainDisplayID())
    }

    func deliverSurfaceCommands(
        _ requests: borrowing [ShellWidgetScriptRequest],
        widget: String,
        mailbox: borrowing AsyncStream<ShellWidgetMessage>.Continuation?,
        resources: @autoclosure () -> ShellResources,
        resolve: (ShellWidgetCommandSource?, _ forWindowManager: Bool) -> ShellCommandOrigin?
    ) {
        func report(_ message: String) {
            Self.reportSurfaceCommand(message, widget: widget, mailbox: mailbox)
        }

        for index in requests.indices {
            let request = requests[index]
            let action = request.kind == .run ? ShellAction(request.text) : nil
            let forWindowManager = if case .wm? = action { true } else { false }
            guard var origin = resolve(request.source, forWindowManager) else {
                report("\(request.text) failed: source_surface_unavailable")
                continue
            }
            if request.kind == .flexCommand {
                let admission = if shellHost?.isPaused == true {
                    ConfigScriptWidgetCommandAdmission.paused
                } else {
                    controller?.enqueueSurfaceWidgetFlexCommand(request.text) ?? .unavailable
                }
                if let reason = admission.refusalReason { report("Flex command '\(request.text)': \(reason)") }
                continue
            }
            guard let action else {
                report("Unknown omniwm.run command: \"\(request.text)\"")
                continue
            }
            switch action {
            case let .wm(command):
                origin.command = request.text
                origin.report = { [mailbox = copy mailbox] in
                    Self.reportSurfaceCommand($0, widget: widget, mailbox: mailbox)
                }
                performShellRequest(command, origin: origin, useOriginMonitor: true)
            case let .toggle(target):
                if shellHost?.toggle(target, on: origin.monitor) != true {
                    report("shell toggle: no available drawer, island or popout named \"\(target)\"")
                }
            case let .trigger(target, name, value):
                if shellHost?.trigger(target, name: name, value: value) != true {
                    report("shell trigger: no widget named \"\(target)\" with a trigger hook")
                }
            default: resources().perform(action)
            }
        }
    }

    private static func reportSurfaceCommand(
        _ message: String, widget: String, mailbox: borrowing AsyncStream<ShellWidgetMessage>.Continuation?
    ) {
        switch mailbox?.yield(.log(message)) {
        case nil,
             .terminated?: Log.shell.error("Widget \(widget): \(message)")
        default: break
        }
    }
}
