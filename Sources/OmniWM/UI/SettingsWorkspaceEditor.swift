// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation
import SwiftUI

@MainActor
struct SettingsWorkspaceEditor {
    private struct State: Equatable {
        var workspaces: [WorkspaceConfiguration]
        var rules: [AppRule]
        let bindings: [HotkeyBinding]?
        let occupied: Bool
    }

    let context: SettingsControlContext

    private var settings: SettingsStore {
        context.settings
    }

    var workspaces: [WorkspaceConfiguration] {
        settings.workspaces.configurations.sorted { WorkspaceIDPolicy.sortsBefore($0.name, $1.name) }
    }

    func home(of workspace: WorkspaceConfiguration, among monitors: [Monitor]) -> Monitor.ID? {
        if let home = workspace.monitorAssignment.toMonitorDescription().resolveMonitor(
            sortedMonitors: monitors, ranking: settings.monitors.ranking
        ) { return home.id }
        let manager = context.controller.workspaceManager
        if let id = manager.workspaceId(named: workspace.name),
           let temporary = manager.effectiveMonitor(for: id), monitors.contains(where: { $0.id == temporary.id })
        { return temporary.id }
        return monitors.first(where: \.isMain)?.id ?? monitors.first?.id
    }

    private func mark(_ workspace: WorkspaceConfiguration, _ leaf: String) -> SettingsFieldMark {
        SettingsFieldMark(.workspaces, row: workspace.id.uuidString, leaf: leaf)
    }

    private func field(_ mark: SettingsFieldMark, membership: String? = nil) -> SettingsField<State> {
        let settings = context.settings
        let controller = context.controller
        return context.everywhere(
            read: {
                let manager = controller.workspaceManager
                let workspace = membership.flatMap { manager.workspaceId(named: $0) }
                return State(
                    workspaces: settings.workspaces.configurations, rules: settings.appRules,
                    bindings: membership == nil ? nil : settings.hotkeyBindings,
                    occupied: workspace.map { manager.windowCount(in: $0) > 0 } ?? false
                )
            },
            write: { state in
                let changesRules = state.rules != settings.appRules
                let restoring = state.workspaces.count > settings.workspaces.configurations.count
                let restoresKeys = restoring && state.bindings != settings.hotkeyBindings
                settings.edit {
                    if restoresKeys, let bindings = state.bindings { settings.hotkeyBindings = bindings }
                    settings.workspaces.configurations = state.workspaces
                    if changesRules { settings.appRules = state.rules }
                }
                if restoresKeys { settings.onDynamicHotkeysChanged?() }
                controller.updateWorkspaceConfig()
                if changesRules { controller.updateAppRules() }
            },
            field: mark
        )
    }

    func layout(of workspace: WorkspaceConfiguration) -> SettingsField<LayoutType> {
        field(mark(workspace, "layoutType")).map(
            get: { state in state.workspaces.first { $0.id == workspace.id }?.layoutType ?? .defaultLayout },
            set: { state, layout in
                for index in state.workspaces.indices where state.workspaces[index].id == workspace.id {
                    state.workspaces[index].layoutType = layout
                }
            }
        )
    }

    private func change(
        _ name: String, mark: SettingsFieldMark, membership: String? = nil,
        _ edit: (inout State) -> Void
    ) {
        let field = field(mark, membership: membership)
        var state = field.read()
        edit(&state)
        withAnimation(.snappy) { context.withUndoName(name).choose(state, in: field) }
    }

    func rename(_ workspace: WorkspaceConfiguration, to name: String) {
        change("Name", mark: mark(workspace, "displayName")) { state in
            guard let index = state.workspaces.firstIndex(where: { $0.id == workspace.id }),
                  state.workspaces[index].displayName == workspace.displayName else { return }
            state.workspaces[index].displayName = name.isEmpty ? nil : name
        }
    }

    func move(_ workspace: WorkspaceConfiguration, to assignment: MonitorAssignment) {
        change("Moving a Workspace", mark: mark(workspace, "monitorAssignment")) { state in
            guard let index = state.workspaces.firstIndex(where: { $0.id == workspace.id }) else { return }
            state.workspaces[index].monitorAssignment = assignment
        }
    }

    func add(on monitor: Monitor?) -> WorkspaceConfiguration {
        let assignment: MonitorAssignment = monitor.map {
            $0.isMain ? .main : .specificDisplay(OutputId(from: $0))
        } ?? .main
        let workspace = WorkspaceConfiguration(
            name: WorkspaceConfigurationAddPolicy.nextAvailableWorkspaceName(in: settings.workspaces.configurations),
            monitorAssignment: assignment
        )
        change("Adding a Workspace", mark: .init(.workspaces, row: nil), membership: workspace.name) { state in
            state.workspaces.append(workspace)
            state.workspaces.sort { WorkspaceIDPolicy.sortsBefore($0.name, $1.name) }
        }
        return workspace
    }

    func canDelete(_ workspace: WorkspaceConfiguration) -> Bool {
        WorkspaceConfigurationDeletePolicy.canDelete(
            workspace, settings: settings, workspaceManager: context.controller.workspaceManager
        )
    }

    func delete(_ workspace: WorkspaceConfiguration) {
        guard canDelete(workspace) else { return }
        change(
            "Deleting a Workspace", mark: .init(.workspaces, row: workspace.id.uuidString), membership: workspace.name
        ) { state in
            state.workspaces.removeAll { $0.id == workspace.id }
            for index in state.rules.indices
                where WorkspaceConfigurationDeletePolicy.assignsRule(state.rules[index], to: workspace)
            {
                state.rules[index].assignToWorkspace = nil
                state.rules[index].assignToWorkspaceForAllWindows = nil
            }
        }
    }

    func move(_ id: WorkspaceConfiguration.ID, to monitor: Monitor, among monitors: [Monitor]) {
        guard let workspace = settings.workspaces.configurations.first(where: { $0.id == id }),
              home(of: workspace, among: monitors) != monitor.id
        else { return }
        move(workspace, to: .specificDisplay(OutputId(from: monitor)))
    }
}
