// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation
import OmniWMIPC
import SwiftUI

@MainActor
enum WorkspaceConfigurationDeletePolicy {
    static func canDelete(
        _ config: WorkspaceConfiguration,
        settings: SettingsStore,
        workspaceManager: WorkspaceManager
    ) -> Bool {
        if settings.workspaces.configurations.count <= 1 {
            return false
        }
        guard let workspaceId = workspaceManager.workspaceId(named: config.name) else { return true }
        return workspaceManager.entries(in: workspaceId).isEmpty
    }

    static func deleteHelp(
        _ config: WorkspaceConfiguration,
        settings: SettingsStore,
        workspaceManager: WorkspaceManager
    ) -> String {
        if settings.workspaces.configurations.count <= 1 {
            return "OmniWM requires at least one configured workspace"
        }
        guard let workspaceId = workspaceManager.workspaceId(named: config.name) else {
            return "Delete workspace"
        }
        return workspaceManager.entries(in: workspaceId).isEmpty
            ? "Delete workspace"
            : "Move or close all windows in this workspace before deleting it"
    }

    static func assignsRule(_ rule: AppRule, to config: WorkspaceConfiguration) -> Bool {
        rule.assignedWorkspaceName == config.name
    }
}

enum WorkspaceConfigurationAddPolicy {
    static func nextAvailableWorkspaceName(in configurations: [WorkspaceConfiguration]) -> String {
        WorkspaceIDPolicy.lowestUnusedRawID(in: configurations.map(\.name))
    }

    static let addButtonHelp = "Add the lowest unused workspace ID"
}

struct WorkspaceHomeSelection {
    let assignment: MonitorAssignment
    let monitor: Monitor?

    init(_ assignment: MonitorAssignment, monitors: [Monitor]) {
        self.assignment = assignment
        if case let .specificDisplay(output) = assignment {
            monitor = output.resolveMonitor(in: monitors)
        } else {
            monitor = nil
        }
    }

    func displayName(labels: [Monitor.ID: MonitorDisplayLabel]) -> String {
        guard case let .specificDisplay(output) = assignment else { return assignment.displayName }
        guard let monitor else { return "\(output.name) (Disconnected)" }
        return labels[monitor.id]?.numberedName ?? monitor.name
    }

    func tag(for choice: Monitor) -> MonitorAssignment {
        choice.id == monitor?.id ? assignment : .specificDisplay(OutputId(from: choice))
    }
}

struct WorkspaceHomeMonitorPicker: View {
    @Binding var selection: MonitorAssignment
    let connectedMonitors: [Monitor]

    var body: some View {
        let home = WorkspaceHomeSelection(selection, monitors: connectedMonitors)
        let labels = MonitorSettingsTabModel.displayLabels(for: connectedMonitors)
        Picker("Home Monitor", selection: $selection) {
            Text("Main").tag(MonitorAssignment.main)
            Text("Secondary").tag(MonitorAssignment.secondary)
            Text("Tertiary").tag(MonitorAssignment.tertiary)
            Divider()
            if case .specificDisplay = selection, home.monitor == nil {
                Text(home.displayName(labels: labels))
                    .tag(selection)
                Divider()
            }
            ForEach(connectedMonitors, id: \.id) { monitor in
                HStack {
                    Text(labels[monitor.id]?.numberedName ?? monitor.name)
                    if monitor.isMain {
                        Text("(Main)")
                            .foregroundStyle(.secondary)
                    }
                    if monitor.displayUUID == nil {
                        Text("(Session only)")
                            .foregroundStyle(.secondary)
                    }
                }
                .tag(home.tag(for: monitor))
            }
        }
        .id("Home Monitor")
    }
}
