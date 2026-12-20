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

    static func assignedRuleCount(_ config: WorkspaceConfiguration, in rules: [AppRule]) -> Int {
        rules.count { assignsRule($0, to: config) }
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
    static let footerText =
        "Workspace IDs use positive numeric slots. Display Name stays editable. Workspaces 10+ start with unassigned direct hotkeys; add them here or through IPC/CLI."
}

struct WorkspacesSettingsTab: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController

    @State private var editingConfig: WorkspaceConfiguration?
    @State private var isAddingNew = false
    @State private var pendingDeleteConfig: WorkspaceConfiguration?
    @State private var connectedMonitors: [Monitor] = []

    var body: some View {
        Form {
            Section("Default Layout") {
                Picker("Layout Algorithm", selection: Bindable(settings.workspaces).defaultLayoutType) {
                    ForEach(LayoutType.allCases.filter { $0 != .defaultLayout }) { layout in
                        Text(layout.localizedDisplayName).tag(layout)
                    }
                }
                .settingsField(.generalDefaultLayoutType)
                .id("Layout Algorithm")
                .onChange(of: settings.workspaces.defaultLayoutType) { _, _ in
                    controller.updateWorkspaceConfig()
                }
            }
            .id("Default Layout")

            Section("Workspace Switching") {
                Toggle("Wrap Around", isOn: Bindable(settings.workspaces).switchWrapAround)
                    .id("Wrap Around")
                    .settingsField(.generalWorkspaceSwitchWrapAround)

                Toggle(
                    "Go Back When Switching to the Current Workspace",
                    isOn: Bindable(settings.workspaces).autoBackAndForth
                )
                .settingsField(.generalWorkspaceAutoBackAndForth)
                SettingsCaption(
                    "A workspace shortcut or command palette entry for the workspace you are on returns to the previous workspace instead. omniwmctl is not affected."
                )
            }

            Section("Reopened Apps") {
                Toggle(
                    "Restore Windows of Reopened Apps",
                    isOn: Bindable(settings.workspaces).restoreReopenedAppWindows
                )
                .id("Restore Windows of Reopened Apps")
                .settingsField(.generalRestoreReopenedAppWindows)
                SettingsCaption(
                    "When an app quits and opens again within two minutes, its windows go back to their workspace and Niri column width, even when an app rule names another workspace. After OmniWM or your Mac restarts, an app’s only window also comes back when its title changed."
                )
            }

            Section("Scratchpads") {
                Toggle("Hide Scratchpad When I Focus Another Window", isOn: $settings.scratchpadAutoHide)
                    .id("Hide Scratchpad When I Focus Another Window")
                    .settingsField(.scratchpadsAutoHide)
                SettingsCaption(
                    "The revealed scratchpad is parked when a window outside it takes focus, and that window keeps focus. Moving between the scratchpad’s own windows, hovering, scrolling and switching workspaces leave it open. An app that brings its own window forward also hides it."
                )
            }

            Section {
                if settings.workspaces.configurations.isEmpty {
                    Text("No workspaces configured")
                        .foregroundColor(.secondary)
                        .italic()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                } else {
                    let labels = MonitorSettingsTabModel.displayLabels(for: connectedMonitors)
                    ForEach(sortedConfigurations) { config in
                        let home = WorkspaceHomeSelection(config.monitorAssignment, monitors: connectedMonitors)
                        WorkspaceConfigurationRow(
                            configuration: config,
                            homeMonitorName: home.displayName(labels: labels),
                            canDelete: canDeleteConfiguration(config),
                            deleteHelp: deleteConfigurationHelp(config),
                            onEdit: { editingConfig = config },
                            onDelete: { pendingDeleteConfig = config }
                        )
                        .settingsField(.workspaces, row: config.id.uuidString)
                    }
                }
            } header: {
                HStack {
                    Text("Workspace Configurations")
                    Spacer()
                    Button(action: { isAddingNew = true }, label: {
                        Label("Add workspace", systemImage: "plus.circle")
                    })
                    .buttonStyle(.plain)
                    .settingsField(.workspaces)
                    .help(addButtonHelp)
                    .accessibilityLabel("Add workspace")
                }
            } footer: {
                Text(WorkspaceConfigurationAddPolicy.footerText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshConnectedMonitors)
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            refreshConnectedMonitors()
        }
        .sheet(item: $editingConfig) { config in
            WorkspaceEditSheet(
                configuration: config,
                isNew: false,
                connectedMonitors: connectedMonitors,
                onSave: { updated in
                    updateConfiguration(updated)
                    editingConfig = nil
                },
                onCancel: { editingConfig = nil }
            )
        }
        .sheet(isPresented: $isAddingNew) {
            WorkspaceEditSheet(
                configuration: WorkspaceConfiguration(
                    name: WorkspaceConfigurationAddPolicy
                        .nextAvailableWorkspaceName(in: settings.workspaces.configurations),
                    monitorAssignment: .main
                ),
                isNew: true,
                connectedMonitors: connectedMonitors,
                onSave: { newConfig in
                    addConfiguration(newConfig)
                    isAddingNew = false
                },
                onCancel: { isAddingNew = false }
            )
        }
        .confirmationDialog(
            "Delete workspace?",
            isPresented: isConfirmingDelete,
            presenting: pendingDeleteConfig
        ) { config in
            Button("Delete Workspace", role: .destructive) {
                deleteConfiguration(config)
            }
            .id("Delete Workspace")
            Button("Cancel", role: .cancel) {}
                .id("Cancel")
        } message: { config in
            Text(deleteConfirmationMessage(for: config))
        }
    }

    private func refreshConnectedMonitors() {
        connectedMonitors = Monitor.sortedByPosition(Monitor.current())
    }

    private var sortedConfigurations: [WorkspaceConfiguration] {
        settings.workspaces.configurations.sorted { WorkspaceIDPolicy.sortsBefore($0.name, $1.name) }
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(
            get: { pendingDeleteConfig != nil },
            set: { isPresented in
                if !isPresented {
                    pendingDeleteConfig = nil
                }
            }
        )
    }

    private var addButtonHelp: String {
        WorkspaceConfigurationAddPolicy.addButtonHelp
    }

    private func deleteConfirmationMessage(for config: WorkspaceConfiguration) -> String {
        let matchingRuleCount = WorkspaceConfigurationDeletePolicy.assignedRuleCount(config, in: settings.appRules)
        guard matchingRuleCount > 0 else {
            return "Delete workspace \(config.effectiveDisplayName)?"
        }
        let ruleText = matchingRuleCount == 1
            ? "1 app rule"
            : "\(matchingRuleCount) app rules"
        return "Delete workspace \(config.effectiveDisplayName)? This also clears workspace assignments from \(ruleText)."
    }

    private func canDeleteConfiguration(_ config: WorkspaceConfiguration) -> Bool {
        WorkspaceConfigurationDeletePolicy.canDelete(
            config,
            settings: settings,
            workspaceManager: controller.workspaceManager
        )
    }

    private func deleteConfigurationHelp(_ config: WorkspaceConfiguration) -> String {
        WorkspaceConfigurationDeletePolicy.deleteHelp(
            config,
            settings: settings,
            workspaceManager: controller.workspaceManager
        )
    }

    private func addConfiguration(_ config: WorkspaceConfiguration) {
        settings.workspaces.configurations.append(config)
        settings.workspaces.configurations.sort { WorkspaceIDPolicy.sortsBefore($0.name, $1.name) }
        controller.updateWorkspaceConfig()
    }

    private func updateConfiguration(_ config: WorkspaceConfiguration) {
        if let index = settings.workspaces.configurations.firstIndex(where: { $0.id == config.id }) {
            settings.workspaces.configurations[index] = config
            settings.workspaces.configurations.sort { WorkspaceIDPolicy.sortsBefore($0.name, $1.name) }
            controller.updateWorkspaceConfig()
        }
    }

    private func deleteConfiguration(_ config: WorkspaceConfiguration) {
        guard canDeleteConfiguration(config) else { return }
        settings.workspaces.configurations.removeAll { $0.id == config.id }
        var rules = settings.appRules
        for index in rules.indices where WorkspaceConfigurationDeletePolicy.assignsRule(rules[index], to: config) {
            rules[index].assignToWorkspace = nil
            rules[index].assignToWorkspaceForAllWindows = nil
        }
        settings.appRules = rules
        controller.updateWorkspaceConfig()
        controller.updateAppRules()
    }
}

struct WorkspaceConfigurationRow: View {
    let configuration: WorkspaceConfiguration
    let homeMonitorName: String
    let canDelete: Bool
    let deleteHelp: String
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("WS \(configuration.name)")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                    Text(configuration.effectiveDisplayName)
                        .font(.body.weight(.medium))
                }
            }
            .frame(minWidth: 60, alignment: .leading)

            Divider()
                .frame(height: 24)

            Text(homeMonitorName)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(minWidth: 70, alignment: .leading)

            Divider()
                .frame(height: 24)

            Text(configuration.layoutType.localizedDisplayName)
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.1))
                .cornerRadius(4)

            Spacer()

            Button(action: onEdit) {
                Label("Edit \(configuration.effectiveDisplayName)", systemImage: "pencil")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.plain)
            .help("Edit workspace configuration")
            .accessibilityLabel("Edit \(configuration.effectiveDisplayName)")

            Button(action: onDelete) {
                Label("Delete \(configuration.effectiveDisplayName)", systemImage: "trash.circle")
                    .labelStyle(.iconOnly)
                    .foregroundColor(.red)
            }
            .buttonStyle(.plain)
            .help(deleteHelp)
            .disabled(!canDelete)
        }
        .padding(.vertical, 4)
    }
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

struct WorkspaceEditSheet: View {
    @State private var configuration: WorkspaceConfiguration
    let isNew: Bool
    let connectedMonitors: [Monitor]
    let onSave: (WorkspaceConfiguration) -> Void
    let onCancel: () -> Void

    init(
        configuration: WorkspaceConfiguration,
        isNew: Bool,
        connectedMonitors: [Monitor],
        onSave: @escaping (WorkspaceConfiguration) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _configuration = State(initialValue: configuration)
        self.isNew = isNew
        self.connectedMonitors = connectedMonitors
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var row: String? {
        isNew ? nil : configuration.id.uuidString
    }

    var body: some View {
        VStack(spacing: 16) {
            Text(isNew ? "Add Workspace" : "Edit Workspace")
                .font(.headline)

            Form {
                LabeledContent("Workspace ID") {
                    Text(configuration.name)
                        .font(.system(.body, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                TextField("Display Name (optional)", text: Binding(
                    get: { configuration.displayName ?? "" },
                    set: { configuration.displayName = $0.isEmpty ? nil : $0 }
                ))
                .settingsField(.workspaces, row: row, leaf: "displayName")
                .id("Display Name (optional)")
                .textFieldStyle(.roundedBorder)

                WorkspaceHomeMonitorPicker(
                    selection: $configuration.monitorAssignment,
                    connectedMonitors: connectedMonitors
                )
                .settingsField(.workspaces, row: row, leaf: "monitorAssignment")

                Text(
                    "Main, Secondary, and Tertiary follow the Monitor Roles order in Settings > Monitors; without a ranking, Main is the macOS main display and the others follow arrangement order. Specific Display pins this workspace to the selected monitor when available."
                )
                .font(.caption)
                .foregroundColor(.secondary)

                Picker("Layout", selection: $configuration.layoutType) {
                    ForEach(LayoutType.allCases) { layout in
                        Text(layout.localizedDisplayName).tag(layout)
                    }
                }
                .settingsField(.workspaces, row: row, leaf: "layoutType")
                .id("Layout")
            }

            HStack {
                Button("Cancel", action: onCancel)
                    .id("Cancel")
                    .keyboardShortcut(.cancelAction)

                Spacer()

                Button(isNew ? "Add" : "Save") {
                    onSave(configuration)
                }
                .keyboardShortcut(.defaultAction)
                .settingsField(.workspaces, row: row)
            }
        }
        .padding()
        .frame(minWidth: 420)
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
