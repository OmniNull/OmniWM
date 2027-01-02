// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMAutomation

@MainActor
final class CommandHandler {
    weak var controller: WMController?
    var openWelcome: (() -> Void)?
    private(set) lazy var scriptNotice = ShellTooltip(wrapping: true)
    var nativeFullscreenStateProvider: ((AXWindowRef) -> Bool)?
    var nativeFullscreenSetter: ((AXWindowRef, Bool) -> Bool)?
    var frontmostAppPidProvider: (() -> pid_t?)?
    var frontmostFocusedWindowTokenProvider: (() -> WindowToken?)?
    var requestWindowMarkName: () -> String? = { CommandPaletteMarkNamePrompt.requestName() }
    var chooseWindowMarkNameToRemove: ([String]) -> String? = {
        CommandPaletteMarkRemovalPrompt.requestName(from: $0)
    }

    var confirmEmptyTrash: () -> Bool = { SystemCommandPrompt.confirmEmptyTrash() }
    var emptyTrash: @Sendable () -> String? = { TrashEmptying.empty() }
    var isEmptyingTrash = false
    var runSessionCommand: (ShellSessionCommand) -> Void = { ShellSession.perform($0) }
    var reportSystemCommandFailure: ((String) -> Void)?

    init(controller: WMController) {
        self.controller = controller
    }

    @discardableResult
    func handleHotkeyInvocation(_ invocation: HotkeyInvocation) -> ExternalCommandResult {
        guard let controller else { return .notFound }
        return Self.handleHotkeyInvocation(invocation, controller: controller)
    }

    @discardableResult
    static func handleHotkeyInvocation(
        _ invocation: HotkeyInvocation,
        controller: WMController
    ) -> ExternalCommandResult {
        guard controller.commandsEnabled else { return .ignoredDisabled }
        controller.noteUserAction()
        if invocation.command == .presentation(.overview), invocation.trigger?.isRepeat == true {
            return .executed
        }
        switch controller.handleOverviewHotkey(invocation) {
        case .handled:
            return .executed
        case .blocked:
            return .ignoredOverview
        case .inactive:
            return performCommand(invocation.command, source: .shortcut, controller: controller)
        }
    }

    @discardableResult
    func performCommand(_ command: HotkeyCommand, source: Source = .shortcut) -> ExternalCommandResult {
        guard let controller else { return .notFound }
        return Self.performCommand(command, source: source, controller: controller)
    }

    private static func performCommand(
        _ command: HotkeyCommand, source: Source, controller: WMController
    ) -> ExternalCommandResult {
        guard controller.commandsEnabled else { return .ignoredDisabled }
        guard !Self.shouldIgnoreCommand(command, isOverviewOpen: controller.isOverviewOpen()) else {
            return .ignoredOverview
        }

        if case let .sizing(.resizeContainerPrimarySpan(grow)) = command,
           currentLayoutType(for: controller) == .dwindle
        {
            return performAllowedCommand(.dwindle(.resizeFocusedWindow(grow)), source: source, controller: controller)
        }

        let compatibility = command.layoutCompatibility
        guard compatibility == .shared || Self.isLayoutCompatible(
            compatibility,
            with: currentLayoutType(for: controller)
        ) else {
            return .ignoredLayoutMismatch
        }

        return performAllowedCommand(command, source: source, controller: controller)
    }

    static func isLayoutCompatible(_ compatibility: LayoutCompatibility, with layoutType: LayoutType) -> Bool {
        switch (compatibility, layoutType) {
        case (.niri, .dwindle),
             (.dwindle, .niri),
             (.dwindle, .defaultLayout):
            false
        default:
            true
        }
    }

    private static func performAllowedCommand(
        _ command: HotkeyCommand,
        source: Source,
        controller: WMController
    ) -> ExternalCommandResult {
        var changeStart = layoutChangeStart(recording: command, controller: controller)
        let mixedTransferSource = mixedTransferSelection(for: command, controller: controller)
        defer {
            finishLayoutChange(changeStart, transfer: mixedTransferSource, controller: controller)
            controller.onTourCommand?()
        }
        return dispatch(command, source: source, controller: controller, changeStart: &changeStart)
    }

    private static func dispatch(
        _ command: HotkeyCommand, source: Source, controller: WMController,
        changeStart: inout NiriLayoutChangeStart?
    ) -> ExternalCommandResult {
        var handler: CommandHandler {
            controller.commandHandler
        }
        switch command {
        case let .configFunction(id): return controller.enqueueConfigFunction(id)
        case let .namedKeyMode(id): return controller.hotkeys.enterNamedKeyMode(id).result
        case let .focus(direction): handler.focusWindow(direction: direction)
        case let .focusNavigation(action): return handler.perform(action, controller: controller)
        case let .move(direction): return handler.performMove(direction, controller: controller, widening: &changeStart)
        case let .workspace(action): return handler.perform(action, source: source, controller: controller)
        case let .windowMovement(action): return handler.perform(action, controller: controller, widening: &changeStart)
        case let .column(action): return handler.perform(action, controller: controller)
        case let .monitorFocus(action): return handler.perform(action, source: source, controller: controller)
        case let .fullscreen(action): return handler.perform(action, controller: controller)
        case let .moveColumn(direction): handler.moveContainer(direction: direction)
        case let .sizing(action): return handler.perform(action, controller: controller)
        case let .dwindle(action): return handler.perform(action, controller: controller)
        case .paletteShortcut,
             .overviewShortcut: return .notFound
        case .openCommandPalette: controller.openCommandPalette()
        case let .openCommandPaletteMode(mode): controller.openCommandPalette(mode: CommandPaletteMode(ipc: mode))
        case let .windowSwitcher(direction, scope): return advanceWindowSwitcher(direction, scope, controller)
        case .raiseAllFloatingWindows: return controller.raiseAllFloatingWindows()
        case .toggleFloatingFocus: return controller.toggleFloatingFocus()
        case .rescueOffscreenWindows: return controller.rescueOffscreenWindows() > 0 ? .executed : .noChange
        case .windowState(.toggleFloating): return controller.toggleFocusedWindowFloating()
        case .windowState(.close): return controller.closeFocusedWindow()
        case let .scratchpad(action): return handler.perform(action, controller: controller)
        case .openMenuAnywhere: controller.openMenuAnywhere()
        case .openSettings: controller.openSettings()
        case .openCommunity: controller.openCommunityWindow()
        case .openWelcome: handler.openWelcome?()
        case .toggleDisplayArranging: controller.settings.monitors.arrangesAutomatically.toggle()
        case let .windowMark(action):
            return handler.performWindowMarkAction(action, for: controller.workspaceManager.nativeManagedFocusToken)
        case .renameWorkspace: return controller.renameActiveWorkspace(on: source.originatingMonitor)
        case let .presentation(action): return handler.perform(action, controller: controller)
        case let .inactiveDimming(command): return controller.performInactiveDimming(command)
        case let .media(action): handler.perform(action, controller: controller)
        case let .keyboardMode(command): return controller.performKeyboardModeCommand(command)
        case let .system(command): return handler.performSystemCommand(command)
        case let .shellToggle(name): return controller.workspaceBarManager.toggleShell(name) ? .executed : .notFound
        case let .shellAppOpen(appID): return controller.shellAppWindowManager.open(appID) ? .executed : .notFound
        case let .shellAppNewWindow(appID):
            return controller.shellAppWindowManager.newWindow(appID) ? .executed : .notFound
        case let .openApp(bundleID): return handler.openApp(bundleID, controller: controller)
        case let .runProgram(argv): handler.runProgram(argv)
        case let .showNotice(text): handler.scriptNotice.showTransient(text, at: controller.currentMouseLocation())
        }
        return .executed
    }

    private static func advanceWindowSwitcher(
        _ direction: IPCWindowSwitcherDirection, _ scope: WindowSwitcherScope?, _ controller: WMController
    ) -> ExternalCommandResult {
        controller.windowSwitcherController.advanceFromAutomation(reverse: direction == .previous, scope: scope)
    }

    static func shouldIgnoreCommand(_ command: HotkeyCommand, isOverviewOpen: Bool) -> Bool {
        guard isOverviewOpen else { return false }
        if case .keyboardMode = command { return false }
        return command != .presentation(.overview)
    }
}

extension CommandHandler {
    func layoutHandler<T>(as capability: T.Type) -> T? {
        guard let controller else { return nil }
        let layoutType = currentLayoutType()
        let handler: AnyObject = switch layoutType {
        case .dwindle:
            controller.layoutRefreshController.dwindleHandler
        case .niri,
             .defaultLayout:
            controller.layoutRefreshController.niriHandler
        }
        return handler as? T
    }

    private func moveWindow(direction: Direction) -> WindowMoveOutcome {
        switch currentLayoutType() {
        case .dwindle:
            controller?.dwindleLayoutHandler.moveWindow(direction: direction) ?? .blocked
        case .niri,
             .defaultLayout:
            moveWindowInNiri(direction: direction)
        }
    }

    private func focusWindow(direction: Direction) {
        guard let controller else { return }
        switch currentLayoutType() {
        case .dwindle:
            if controller.dwindleLayoutHandler.focusNeighbor(direction: direction) {
                return
            }
            if controller.settings.focus.crossesMonitorAtEdge,
               controller.workspaceNavigationHandler.focusMonitor(direction: direction)
            {
                return
            }
            _ = controller.dwindleLayoutHandler.wrapGroupFocus(direction: direction)
        case .niri,
             .defaultLayout:
            if controller.niriLayoutHandler.focusNeighbor(direction: direction) != true,
               controller.settings.focus.crossesMonitorAtEdge
            {
                _ = controller.workspaceNavigationHandler.focusMonitor(direction: direction)
            }
        }
    }

    func moveWindowWithinContainer(direction: Direction) {
        switch currentLayoutType() {
        case .dwindle:
            controller?.dwindleLayoutHandler.moveGroupMember(direction: direction)
        case .niri,
             .defaultLayout:
            controller?.niriLayoutHandler.moveWindowWithinContainer(direction: direction)
        }
    }

    private func moveContainer(direction: Direction) {
        switch currentLayoutType() {
        case .dwindle:
            _ = controller?.dwindleLayoutHandler.swapWindow(direction: direction)
        case .niri,
             .defaultLayout:
            controller?.niriLayoutHandler.moveColumn(direction: direction)
        }
    }

    func focusWindowWrapping(direction: Direction) {
        switch currentLayoutType() {
        case .dwindle:
            _ = controller?.dwindleLayoutHandler.wrapGroupFocus(direction: direction)
        case .niri,
             .defaultLayout:
            if direction == .down {
                controller?.niriLayoutHandler.focusWindowDownOrTopInNiri()
            } else if direction == .up {
                controller?.niriLayoutHandler.focusWindowUpOrBottomInNiri()
            }
        }
    }

    func toggleFullscreen() {
        switch currentLayoutType() {
        case .dwindle:
            controller?.dwindleLayoutHandler.toggleFullscreen()
        case .niri,
             .defaultLayout:
            controller?.niriLayoutHandler.toggleFullscreen()
        }
    }

    private func moveWindowInNiri(direction: Direction) -> WindowMoveOutcome {
        controller?.niriLayoutHandler.moveWindow(direction: direction) ?? .blocked
    }

    func toggleNativeFullscreenForFocused() {
        guard let controller else { return }
        let setFullscreen = nativeFullscreenSetter ?? { axRef, fullscreen in
            AXWindowService.setNativeFullscreen(axRef, fullscreen: fullscreen)
        }
        let isFullscreen = nativeFullscreenStateProvider ?? { axRef in
            AXWindowService.isFullscreen(axRef)
        }

        if let token = controller.workspaceManager.selectedManagedToken,
           let entry = controller.workspaceManager.entry(for: token),
           !controller.workspaceManager.isWindowSuppressedByMacOS(entry.token)
        {
            guard let axRef = entry.axRef else { return }
            if isFullscreen(axRef) {
                applyNativeFullscreenExit(token, axRef: axRef, controller: controller, setter: setFullscreen)
                return
            }

            guard controller.workspaceManager.requestNativeFullscreenEnter(token, in: entry.workspaceId) else {
                return
            }
            guard setFullscreen(axRef, true) else {
                controller.workspaceManager.restoreNativeFullscreenRecord(for: token)
                return
            }
            return
        }

        guard controller.workspaceManager.isAppFullscreenActive
            || controller.workspaceManager.hasPendingNativeFullscreenTransition
        else {
            return
        }

        let frontmostPid = frontmostAppPidProvider?() ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        let frontmostToken = frontmostFocusedWindowTokenProvider?()
            ?? frontmostPid.flatMap { controller.axEventHandler.focusedWindowToken(for: $0) }
        guard let token = controller.workspaceManager.nativeFullscreenCommandTarget(frontmostToken: frontmostToken),
              let entry = controller.workspaceManager.entry(for: token),
              let axRef = entry.axRef,
              !controller.workspaceManager.isWindowSuppressedByMacOS(entry.token)
        else {
            return
        }

        applyNativeFullscreenExit(
            token,
            axRef: axRef,
            controller: controller,
            setter: setFullscreen
        )
    }

    private func applyNativeFullscreenExit(
        _ token: WindowToken,
        axRef: AXWindowRef,
        controller: WMController,
        setter: (AXWindowRef, Bool) -> Bool
    ) {
        guard controller.workspaceManager.requestNativeFullscreenExit(token) else { return }
        if !setter(axRef, false) {
            _ = controller.workspaceManager.markNativeFullscreenSuspended(token)
        }
    }

    private func currentLayoutType() -> LayoutType {
        guard let controller else { return .niri }
        return Self.currentLayoutType(for: controller)
    }

    private static func currentLayoutType(for controller: WMController) -> LayoutType {
        guard let ws = controller.activeWorkspace() else { return .niri }
        return controller.settings.workspaces.layoutType(for: ws.name)
    }

    func activeWorkspaceForCommand(controller: WMController, on monitorId: Monitor.ID?) -> WorkspaceDescriptor? {
        if let monitorId { return controller.workspaceManager.activeWorkspaceOrFirst(on: monitorId) }
        return controller.activeWorkspace()
    }

    func toggleWorkspaceLayout(on monitorId: Monitor.ID? = nil) -> ExternalCommandResult {
        guard let controller,
              let workspace = activeWorkspaceForCommand(controller: controller, on: monitorId)
        else { return .noChange }
        let workspaceName = workspace.name

        let currentLayout = controller.settings.workspaces.layoutType(for: workspaceName)

        let newLayout: LayoutType = switch currentLayout {
        case .niri,
             .defaultLayout: .dwindle
        case .dwindle: .niri
        }

        return setWorkspaceLayout(newLayout, forWorkspaceNamed: workspaceName)
    }

    @discardableResult
    func setWorkspaceLayout(
        _ newLayout: LayoutType,
        forWorkspaceNamed workspaceName: String? = nil,
        on monitorId: Monitor.ID? = nil
    ) -> ExternalCommandResult {
        guard let controller else { return .noChange }
        let resolvedWorkspaceName = workspaceName ?? activeWorkspaceForCommand(controller: controller, on: monitorId)?
            .name
        guard let resolvedWorkspaceName else { return .noChange }

        var configs = controller.settings.workspaces.configurations
        guard let index = configs.firstIndex(where: { $0.name == resolvedWorkspaceName }) else { return .noChange }

        guard configs[index].layoutType != newLayout else { return .noChange }

        guard controller.settings.permitsWorkspaceLayoutEdit(for: configs[index].id)
        else { return .workspaceStateConflict }
        configs[index] = configs[index].with(layoutType: newLayout)
        controller.settings.workspaces.configurations = configs
        guard controller.settings.workspaces.configurations == configs else { return .noChange }
        controller.refreshStatusBar()
        controller.layoutRefreshController.requestRelayout(reason: .workspaceLayoutToggled)
        if let ipcApplicationBridge = controller.ipcApplicationBridge {
            Task {
                await ipcApplicationBridge.publishEvent(.layoutChanged)
            }
        }
        return .executed
    }
}

extension CommandHandler {
    enum Source: Equatable {
        case shortcut
        case ipc
        case shell(Monitor.ID)

        var originatingMonitor: Monitor.ID? {
            if case let .shell(monitor) = self { return monitor }
            return nil
        }
    }

    private func performMove(
        _ direction: Direction,
        controller: WMController,
        widening changeStart: inout NiriLayoutChangeStart?
    ) -> ExternalCommandResult {
        switch moveWindow(direction: direction) {
        case .movedWithinWorkspace:
            return .executed
        case .atWorkspaceEdge where controller.settings.focus.moveCrossesMonitorAtEdge:
            changeStart = controller.niriLayoutHandler.coveringEveryNiriWorkspace(changeStart)
            return controller.workspaceNavigationHandler.moveWindowAcrossMonitorAtEdge(direction: direction)
        case .atWorkspaceEdge,
             .blocked:
            return .noChange
        }
    }

    func performWindowMarkAction(_ action: WindowMarkHotkeyAction, for token: WindowToken?) -> ExternalCommandResult {
        guard let controller else { return .notFound }
        let expectedHandle = token.flatMap { controller.workspaceManager.handle(for: $0) }
        let interaction = CommandPaletteMarkInteraction(
            selectedWindowToken: token,
            isEligibleWindow: { token in
                guard let expectedHandle,
                      let entry = controller.workspaceManager.entry(for: token),
                      entry.layoutReason == .standard,
                      controller.workspaceManager.handle(for: token) === expectedHandle
                else {
                    return false
                }
                return true
            },
            requestName: requestWindowMarkName,
            chooseRemovalName: chooseWindowMarkNameToRemove,
            namesForWindow: { controller.windowMarkRegistry.names(for: $0) },
            lookupMark: { controller.windowMarkRegistry.lookup($0) },
            setMark: { token, name in controller.windowMarkRegistry.set(name, for: token) },
            removeMark: { controller.windowMarkRegistry.remove($0) }
        )
        let outcome = switch action {
        case .set:
            interaction.setSelectedWindowMark()
        case .remove:
            interaction.removeMarkFromSelectedWindow(token)
        }
        return switch outcome {
        case .marked,
             .alreadyMarked,
             .removed:
            .executed
        case .cancelled,
             .noMarks:
            .noChange
        case .duplicateName,
             .invalidName,
             .staleWindow,
             .noSelectedWindow,
             .staleMark:
            .windowActionFailed
        }
    }

    private func openApp(_ bundleID: String, controller: WMController) -> ExternalCommandResult {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return .notFound
        }
        controller.commandPaletteController.actionExecutor.perform(.openApplication(
            controller,
            LauncherApplicationResult(
                bundleURL: url,
                bundleIdentifier: bundleID,
                displayName: FileManager.default.displayName(atPath: url.path)
            ),
            ""
        ))
        return .executed
    }

    private func runProgram(_ argv: [String]) {
        Task { @concurrent in
            do {
                try await LauncherProcess.start(argv)
            } catch {
                Log.config.error("omniwm.run: \(error.localizedDescription)")
            }
        }
    }
}
