// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMAutomation
import OmniWMIPC

@MainActor
private final class ShellDispatchState {
    var sourceUnavailable = false
}

extension WorkspaceBarManager {
    static func barClick(for request: ShellRequest, sessionToken: String) -> ShellBarClick? {
        switch request {
        case let .window(window) where window.name == .focus:
            guard case let .valid(pid, windowId) = IPCWindowOpaqueID.validate(
                window.windowId,
                expectingSessionToken: sessionToken
            ) else {
                return nil
            }
            return .focusWindow(WindowToken(pid: pid, windowId: windowId))
        case let .command(request):
            switch request.command {
            case let .workspace(.switchTo(workspaceNumber)):
                return .focusWorkspace(rawName: String(workspaceNumber))
            case let .scratchpad(.toggle(index)):
                return ScratchpadIndex(index).map { .toggleScratchpad($0) }
            default:
                return nil
            }
        default:
            return nil
        }
    }

    private func performBarClick(
        _ click: ShellBarClick, monitor: Monitor.ID, controller: WMController
    ) -> ExternalCommandResult? {
        switch click {
        case let .focusWindow(token):
            guard let handle = controller.workspaceManager.handle(for: token) else { return nil }
            controller.focusWindowFromBar(handle: handle)
        case let .focusWorkspace(rawName):
            guard let workspaceId = controller.workspaceManager.workspaceId(named: rawName) else { return nil }
            controller.focusWorkspaceFromBar(id: workspaceId)
        case let .toggleScratchpad(index):
            return controller.activateScratchpadFromBar(index: index, on: monitor)
        }
        return .executed
    }

    func performShellRequest(
        _ request: ShellRequest, origin: ShellCommandOrigin, useOriginMonitor: Bool = false
    ) {
        guard let controller else { return }
        let route: @MainActor @Sendable (IPCCommandRouter) -> ExternalCommandResult
        switch request {
        case .statusMenu:
            openStatusMenu(from: origin, controller: controller)
            return
        case let .menu(content):
            openApplicationMenu(content, from: origin, controller: controller)
            return
        case let .moveFocusedWindow(target):
            moveFocusedWindow(to: target, on: origin.monitor, controller: controller)
            return
        case let .hiddenBarActivate(item):
            guard let key = MenuBarItemKey(shellID: item) else { return }
            if origin.event.button == .right {
                shellHost?.closeHiddenBarMenu()
                controller.hiddenBarController.activate(key, button: .right)
            } else if controller.settings.hiddenBar.nativeMenuBundleIDs.contains(key.bundleID) {
                controller.hiddenBarController.dismissPanel()
                controller.hiddenBarController.activate(key)
            } else {
                showHiddenBarMenu(key, origin: origin)
            }
            return
        case let .statusItemActivate(target, mode, reanchor):
            activateStatusItem(target: target, mode: mode, reanchor: reanchor, origin: origin)
            return
        case let .command(command):
            let monitor = useOriginMonitor ? origin.monitor : nil
            route = { $0.handle(command, originatingMonitor: monitor) }
        case let .window(window): route = { $0.handle(window) }
        }
        if let click = Self.barClick(for: request, sessionToken: shellSessionToken) {
            if origin.isCurrent?() == false {
                if let command = origin.command {
                    origin.report?("\"\(command)\" failed: source_surface_unavailable")
                }
                return
            }
            if let result = performBarClick(click, monitor: origin.monitor, controller: controller) {
                if result != .executed, result != .noChange, let command = origin.command {
                    origin.report?("\"\(command)\" failed: \(result)")
                }
                return
            }
        }
        submitShellRequest(route, origin: origin, controller: controller)
    }

    private func submitShellRequest(
        _ route: @escaping @MainActor @Sendable (IPCCommandRouter) -> ExternalCommandResult,
        origin: ShellCommandOrigin, controller: WMController
    ) {
        let isCurrent = origin.isCurrent
        let dispatchState = isCurrent == nil ? nil : ShellDispatchState()
        let sessionToken = shellSessionToken
        let perform: @MainActor @Sendable (WMController) -> ExternalCommandResult = { controller in
            guard isCurrent?() != false else {
                dispatchState?.sourceUnavailable = true
                return .notFound
            }
            return route(IPCCommandRouter(controller: controller, sessionToken: sessionToken))
        }
        let widget = origin.widget
        let command = origin.command
        let reportFailure = origin.report
        let report: @MainActor @Sendable (ExternalCommandResult) -> Void = { [weak self] result in
            guard let command, result != .executed, result != .noChange else { return }
            let reason = dispatchState?.sourceUnavailable == true
                ? "source_surface_unavailable" : String(describing: result)
            let message = "\"\(command)\" failed: \(reason)"
            if let reportFailure { reportFailure(message) }
            else if let widget { self?.shellHost?.logCommandFailure(message, widget: widget) }
        }
        let intake = IPCCommandIntake(perform: perform, completion: report)
        if !EventIntake.post(.ipcCommand(intake)) {
            intake.run(on: controller)
        }
    }

    private func moveFocusedWindow(to target: String, on monitor: Monitor.ID, controller: WMController) {
        guard let snapshot = barsByMonitor[monitor]?.model.snapshot else { return }
        switch Self.shellTarget(
            target,
            sessionToken: shellSessionToken,
            snapshot: snapshot,
            workspaceId: controller.workspaceManager.workspaceId(named:)
        ) {
        case let .workspace(workspaceId)?,
             let .window(workspaceId, _)?:
            _ = controller.workspaceNavigationHandler.moveFocusedWindowFromBar(toWorkspaceId: workspaceId)
        case let .scratchpad(slot)?:
            if let index = ScratchpadIndex(slot) {
                _ = controller.activateScratchpadFromBar(index: index, on: monitor)
            }
        case nil:
            break
        }
    }

    private func openApplicationMenu(
        _ content: MenuContent,
        from origin: ShellCommandOrigin,
        controller: WMController
    ) {
        guard let anchor = origin.anchor,
              let monitor = controller.workspaceManager.monitor(byId: origin.monitor)
        else { return }
        let app: NSRunningApplication? = switch content {
        case .apple,
             .all: NSWorkspace.shared.frontmostApplication
        case .application: controller.shellMenuApp().flatMap { NSRunningApplication(processIdentifier: $0.pid) }
        }
        guard let app, !app.isTerminated else { return }
        menuMonitorId = origin.monitor
        refreshAutoHide()
        defer {
            menuMonitorId = nil
            refreshAutoHide()
        }
        MenuAnywhereController.shared.showNativeMenu(
            for: app,
            content: content,
            anchor: anchor.frame,
            edge: popupEdge(for: origin, frame: anchor.frame, monitor: monitor, controller: controller),
            visibleFrame: monitor.visibleFrame
        )
    }

    func popupEdge(
        for origin: ShellCommandOrigin,
        frame: CGRect,
        monitor: Monitor,
        controller: WMController
    ) -> PopupAttachment.Edge {
        origin.island ? .away(from: frame, in: monitor.frame)
            : controller.settings.workspaceBar.resolved(for: monitor).position.popupEdge
    }

    private func openStatusMenu(from origin: ShellCommandOrigin, controller: WMController) {
        guard let monitor = controller.workspaceManager.monitors.first(where: { $0.id == origin.monitor })
        else { return }
        let frame = origin.anchor?.frame
            ?? CGRect(x: monitor.frame.midX, y: monitor.visibleFrame.maxY, width: 0, height: 0)
        controller.statusBarController?.routeClick(
            route: StatusBarController.clickRoute(
                isRightClick: origin.event.button == .right,
                optionHeld: origin.event.option
            ),
            anchorFrame: frame,
            screen: NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) },
            edge: popupEdge(for: origin, frame: frame, monitor: monitor, controller: controller),
            monitorId: origin.monitor
        )
    }

    func applyShellRequest(_ request: IPCShellRequest) -> ExternalCommandResult {
        guard let action = request.runtimeRequest, action.isValid else { return .invalidArguments }
        return applyShellRuntimeRequest(action)
    }

    var shellDirectory: URL? {
        controller.map { ShellWidgetHost.shellDirectory(in: $0.settings.settingsFileURL.deletingLastPathComponent()) }
    }

    func applyShellFileRequest(_ request: IPCShellRequest) async -> ExternalCommandResult {
        guard request.isValid, shellDirectory != nil else { return .invalidArguments }
        do {
            let changed: Bool
            switch request {
            case let .profile(name): changed = try await shellConfiguration.selectProfile(name)
            case let .theme(name, nil): changed = try await shellConfiguration.selectTheme(name)
            case let .theme(name, scheme?):
                guard name == ShellWallpaperPalette.themeName,
                      let scheme = ShellWallpaperScheme(rawValue: scheme)
                else {
                    return .invalidArguments
                }
                changed = try await shellConfiguration.editFile { directory in
                    try ShellProfiles.selectTheme(name, scheme: scheme, in: directory)
                }
            case let .eject(widget):
                changed = try await shellConfiguration.editFile { directory in
                    try ShellProfiles.eject(
                        widget,
                        config: ShellConfig.resolve(shellDirectory: directory),
                        shellDirectory: directory
                    ) != nil
                }
            case let .initialize(widget):
                changed = try await shellConfiguration.editFile { try ShellProfiles.create(widget, in: $0) }
            default: return applyShellRequest(request)
            }
            return changed ? .executed : .noChange
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return .notFound
        } catch {
            Log.shell.error("Shell request failed: \(error.localizedDescription)")
            return .invalidArguments
        }
    }

    func refreshShellAppearance() {
        shellHost?.appearanceDidChange()
        refreshCommandPaletteAppearance()
    }

    func refreshShellIcons() {
        shellHost?.iconsDidChange()
        controller?.commandPaletteController.presentation.shell?.redraw()
    }

    func updateAppearance() {
        guard let settings = controller?.settings else { return }
        refreshShellBarColors(settings)
    }

    func refreshShellBarColors(_ settings: SettingsStore) {
        if let shellHost {
            shellHost.setBarColors(
                accent: settings.workspaceBar.accentColor,
                foreground: settings.workspaceBar.textColor
            )
        } else {
            controller?.appThemeShellIsOff(
                theme: { [weak self] in self?.appThemeFallbackTheme() ?? .native },
                refresh: true
            )
        }
        refreshCommandPaletteAppearance()
    }

    func refreshShellShaders() {
        shellHost?.refreshShaders()
    }

    func shellSurfaceView(_ widget: String, key: ShellBarKey) -> NSView? {
        guard let instance = barsByMonitor[key.monitor] else { return nil }
        if let barEditLayer, barEditLayer.monitor == key.monitor, key.placement == .bar,
           let idle = barEditLayer.idle.view(widget, on: key.island) { return idle }
        let view = shellHost?.surfaceView(
            widget: widget,
            key: key,
            scale: screenProvider(instance.monitor.displayId)?.backingScaleFactor ?? 2
        )
        connectWorkspaceScroll(to: view, widget: widget, key: key)
        return view
    }

    func connectWorkspaceScroll(to view: NSView?, widget: String, key: ShellBarKey) {
        guard key.placement == .bar, widget == "omniwm" || widget == "workspaces",
              let surface = (view as? ShellSurfaceView)?.surface, surface.onWorkspaceScroll == nil
        else { return }
        surface.onWorkspaceScroll = { [weak controller, monitor = key.monitor] delta, precise in
            guard let controller, let statusBar = controller.statusBarControllerUntracked else { return false }
            return statusBar.scrollWorkspace(by: delta, precise: precise, on: monitor, using: controller)
        }
    }
}
