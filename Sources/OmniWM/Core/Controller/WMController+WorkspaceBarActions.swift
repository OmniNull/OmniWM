// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMIPC

extension WMController {
    func renameActiveWorkspace(on monitorId: Monitor.ID? = nil) -> ExternalCommandResult {
        let workspace = if let monitorId { workspaceManager.activeWorkspaceOrFirst(on: monitorId) }
        else { activeWorkspace() }
        guard let workspace,
              let configuration = settings.workspaces.configurations.first(where: { $0.name == workspace.name })
        else { return .notFound }
        if let monitorId = workspaceManager.monitorId(for: workspace.id),
           workspaceBarManager.beginRename(workspaceId: workspace.id, monitorId: monitorId)
        {
            return .executed
        }
        guard let name = WorkspaceRenamePrompt.requestName(
            currentName: configuration.displayName, rawName: workspace.name
        ) else {
            return .noChange
        }
        return setWorkspaceDisplayName(
            name.trimmingCharacters(in: .whitespacesAndNewlines),
            forWorkspaceNamed: workspace.name
        )
    }

    func setWorkspaceDisplayName(
        _ displayName: String,
        forWorkspaceNamed rawWorkspaceID: String
    ) -> ExternalCommandResult {
        var configs = settings.workspaces.configurations
        guard let index = configs.firstIndex(where: { $0.name == rawWorkspaceID }) else { return .notFound }
        let normalized: String? = displayName.isEmpty || displayName == rawWorkspaceID ? nil : displayName
        guard configs[index].displayName != normalized else { return .noChange }

        configs[index].displayName = normalized
        settings.workspaces.configurations = configs
        requestWorkspaceBarRefresh()
        return .executed
    }

    func summonAnchorToken(in workspaceId: WorkspaceDescriptor.ID) -> WindowToken? {
        let token = if let focusedToken = workspaceManager.selectedManagedToken,
                       workspaceManager.entry(for: focusedToken)?.workspaceId == workspaceId
        {
            focusedToken
        } else {
            workspaceManager.lastFocusedToken(in: workspaceId)
        }
        guard let token, workspaceManager.entry(for: token)?.workspaceId == workspaceId else { return nil }
        return token
    }

    func workspaceBarMenuFacts() -> WorkspaceBarMenuFacts {
        WorkspaceBarMenuFacts(
            displays: workspaceManager.sortedMonitors().map { monitor in
                WorkspaceBarMenuFacts.Display(
                    id: monitor.id,
                    name: monitor.name,
                    workspaces: workspaceManager.workspaces(on: monitor.id).map {
                        .init(id: $0.id, name: settings.workspaces.displayName(for: $0.name))
                    }
                )
            },
            focusedWindowWorkspaceId: workspaceManager.selectedManagedToken
                .flatMap { workspaceManager.workspace(for: $0) },
            scratchpadSlots: ScratchpadIndex.range.compactMap { rawValue in
                ScratchpadIndex(rawValue).map { index in
                    .init(
                        index: index,
                        name: settings.scratchpadLabel(for: rawValue)
                            .map { "Scratchpad \(rawValue) — \($0)" }
                            ?? "Scratchpad \(rawValue)"
                    )
                }
            }
        )
    }

    func workspaceBarWorkspaceMenuTarget(for workspaceId: WorkspaceDescriptor.ID) -> WorkspaceBarWorkspaceMenuTarget? {
        guard let descriptor = workspaceManager.descriptor(for: workspaceId),
              let monitorId = workspaceManager.monitorId(for: workspaceId)
        else {
            return nil
        }
        return WorkspaceBarWorkspaceMenuTarget(
            id: workspaceId,
            monitorId: monitorId,
            isConfigured: settings.workspaces.configurations.contains { $0.name == descriptor.name },
            hasWindows: workspaceManager.windowQueries.tokens(in: workspaceId).contains {
                !workspaceManager.isScratchpadToken($0)
            },
            layout: workspaceManager.activeLayoutKind(for: workspaceId)
        )
    }

    func workspaceBarWindowMenuTarget(for token: WindowToken, title: String) -> WorkspaceBarWindowMenuTarget? {
        guard let entry = workspaceManager.entry(for: token),
              let monitorId = workspaceManager.monitorId(for: entry.workspaceId)
        else {
            return nil
        }
        let canMove = entry.layoutReason == .standard
            && !workspaceManager.isWindowSuppressedByMacOS(token)
            && !isManagedWindowSuspendedForNativeFullscreen(token)
        let anchor = workspaceManager.activeWorkspace(on: monitorId).flatMap { summonAnchorToken(in: $0.id) }
        return WorkspaceBarWindowMenuTarget(
            token: token,
            title: title,
            workspaceId: entry.workspaceId,
            monitorId: monitorId,
            isFloating: entry.mode == .floating,
            canMove: canMove,
            canSummon: canMove && entry.mode == .tiling && anchor != nil && anchor != token,
            canMark: entry.layoutReason == .standard,
            hasMarks: !windowMarkRegistry.names(for: token).isEmpty
        )
    }

    func performWorkspaceBarMenuAction(_ action: WorkspaceBarMenuAction, barMonitorId: Monitor.ID) {
        switch action {
        case let .focusWorkspace(workspaceId):
            focusWorkspaceFromBar(id: workspaceId)
        case let .moveFocusedWindow(workspaceId):
            workspaceNavigationHandler.moveFocusedWindowFromBar(toWorkspaceId: workspaceId)
        case let .moveAllWindows(source, target):
            moveAllWindowsFromBar(from: source, to: target)
        case .renameWorkspace,
             .editShellWidget,
             .editBar,
             .openBarWidgetSettings,
             .openNetworkPermissions:
            return
        case let .setLayout(workspaceId, layout):
            guard let name = workspaceManager.descriptor(for: workspaceId)?.name else { return }
            _ = commandHandler.setWorkspaceLayout(layout, forWorkspaceNamed: name)
        case let .moveWorkspaceToMonitor(workspaceId, monitorId):
            _ = workspaceNavigationHandler.moveWorkspaceToMonitor(workspaceId, to: monitorId, force: true)
        case let .moveWindowsToWorkspace(tokens, workspaceId):
            workspaceNavigationHandler.moveWindowsFromBar(tokens, toWorkspaceId: workspaceId)
        case let .moveWindowsToMonitor(tokens, monitorId):
            guard let workspaceId = workspaceManager.activeWorkspaceOrFirst(on: monitorId)?.id else { return }
            workspaceNavigationHandler.moveWindowsFromBar(tokens, toWorkspaceId: workspaceId)
        case let .toggleFloating(token):
            toggleWindowFloating(
                token, preferredMonitor: monitorOfWindow(token),
                arrivesQuietly: token != focusedManagedTokenForCommand()
            )
        case let .summonRight(token):
            summonWindowRightFromBar(token, barMonitorId: barMonitorId)
        case let .windowMark(token, action):
            _ = commandHandler.performWindowMarkAction(action, for: token)
        case let .assignToScratchpad(token, index):
            assignWindowToScratchpadFromBar(token, to: index)
        case let .createAppRule(token):
            AppRulesWindowController.shared.show(
                settings: settings, controller: self,
                draft: windowDecisionDebugSnapshot(for: token).flatMap(AppRuleDraft.guided(from:))
            )
        case let .closeWindow(token):
            guard let handle = workspaceManager.handle(for: token) else { return }
            _ = windowActionHandler.closeWindow(handle: handle)
        case let .toggleScratchpad(index):
            activateScratchpadFromBar(index: index, on: barMonitorId)
        case let .focusScratchpadWindow(token, index):
            guard let handle = workspaceManager.handle(for: token) else { return }
            windowActionHandler.revealScratchpadWindowFromBar(handle: handle, index: index, monitorId: barMonitorId)
        case let .unassignScratchpadWindows(tokens):
            unassignScratchpadWindowsFromBar(tokens, barMonitorId: barMonitorId)
        }
    }

    private func moveAllWindowsFromBar(from source: WorkspaceDescriptor.ID, to target: WorkspaceDescriptor.ID) {
        let result = workspaceNavigationHandler.moveAllWindows(
            from: source, to: target, focusOrigin: .pointerSelection
        )
        if result == .workspaceStateConflict {
            commandHandler.scriptNotice.showTransient(
                "No windows moved. Check for hidden, minimized or full-screen windows and finish any drag.",
                at: currentMouseLocation()
            )
        }
    }

    func workspaceBarScratchpadMenuTarget(
        for item: WorkspaceBarScratchpadItem,
        barMonitorId: Monitor.ID
    ) -> WorkspaceBarScratchpadMenuTarget? {
        guard let index = ScratchpadIndex(item.index) else { return nil }
        let members = item.windows.flatMap { window in
            window.allWindows.map { info in
                WorkspaceBarScratchpadMenuTarget.Member(
                    token: info.id,
                    title: info.title.isEmpty ? window.appName : info.title,
                    canUnassign: canUnassignScratchpadWindow(info.id)
                )
            }
        }
        var togglesOff = false
        if workspaceManager.revealedScratchpadIndex() == index {
            let targetWorkspaceId = scratchpadTarget(on: barMonitorId)?.workspaceId
            let entries = scratchpadEntries(in: index)
            togglesOff = entries.allSatisfy { $0.workspaceId == targetWorkspaceId }
                && !scratchpadToggleBringsForward(entries)
        }
        return WorkspaceBarScratchpadMenuTarget(index: index, isVisible: togglesOff, members: members)
    }

    private func monitorOfWindow(_ token: WindowToken) -> Monitor? {
        workspaceManager.workspace(for: token).flatMap { workspaceManager.monitor(for: $0) }
    }

    private func summonWindowRightFromBar(_ token: WindowToken, barMonitorId: Monitor.ID) {
        guard let handle = workspaceManager.handle(for: token),
              let workspaceId = workspaceManager.activeWorkspace(on: barMonitorId)?.id,
              let anchor = summonAnchorToken(in: workspaceId)
        else {
            return
        }
        windowActionHandler.summonWindowRight(
            handle: handle,
            anchorToken: anchor,
            anchorWorkspaceId: workspaceId,
            focusOrigin: .pointerSelection
        )
    }

    private func assignWindowToScratchpadFromBar(_ token: WindowToken, to index: ScratchpadIndex) {
        assignWindowToScratchpad(
            token,
            to: index,
            preferredMonitor: monitorOfWindow(token),
            focusOrigin: .pointerSelection,
            arrivesQuietly: token != focusedManagedTokenForCommand()
        )
    }

    private func unassignScratchpadWindowsFromBar(_ tokens: [WindowToken], barMonitorId: Monitor.ID) {
        let focusedToken = focusedManagedTokenForCommand()
        let focused = tokens.filter { $0 == focusedToken }
        let background = tokens.filter { $0 != focusedToken }
        if !focused.isEmpty {
            unassignScratchpadWindows(focused, on: barMonitorId, arrivesQuietly: false)
        }
        if !background.isEmpty {
            unassignScratchpadWindows(background, on: barMonitorId, arrivesQuietly: true)
        }
    }
}
