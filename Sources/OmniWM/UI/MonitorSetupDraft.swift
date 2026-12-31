// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation

@MainActor
struct MonitorSetupDraft {
    var arrangesAutomatically: Bool
    private(set) var workspaceConfigurations: [WorkspaceConfiguration]
    private let monitorIDs: Set<Monitor.ID>
    private let monitorIdentities: Set<OutputId>
    private let monitorRanking: [OutputId]
    private var draftCreatedWorkspaceIDs: Set<WorkspaceConfiguration.ID> = []

    init(monitors: [Monitor], settings: SettingsStore) {
        self.init(
            monitors: monitors,
            arrangesAutomatically: settings.monitorSetupStatus != .completed
                || settings.monitors.arrangesAutomatically,
            workspaceConfigurations: settings.workspaces.configurations,
            monitorRanking: settings.monitors.ranking
        )
    }

    init(
        monitors: [Monitor],
        arrangesAutomatically: Bool = true,
        workspaceConfigurations: [WorkspaceConfiguration],
        monitorRanking: [OutputId] = []
    ) {
        monitorIDs = Set(monitors.map(\.id))
        monitorIdentities = Set(monitors.map(OutputId.init(from:)))
        self.monitorRanking = monitorRanking
        self.arrangesAutomatically = arrangesAutomatically
        self.workspaceConfigurations = workspaceConfigurations.sorted {
            WorkspaceIDPolicy.sortsBefore($0.name, $1.name)
        }
    }

    static func touchOnlyAtCorners(_ monitors: [Monitor]) -> Bool {
        let frames = monitors.map(\.deskFrame)
        return frames.count > 1 && frames.enumerated().allSatisfy { index, frame in
            frames[(index + 1)...].allSatisfy { other in
                (frame.minY >= other.maxY || other.minY >= frame.maxY)
                    && (frame.minX >= other.maxX || other.minX >= frame.maxX)
            }
        }
    }

    func isMade(for monitors: [Monitor]) -> Bool {
        Set(monitors.map(\.id)) == monitorIDs && Set(monitors.map(OutputId.init(from:))) == monitorIdentities
    }

    func uncoveredMonitors(in monitors: [Monitor]) -> [Monitor] {
        let sortedMonitors = Monitor.sortedByPosition(monitors)
        let coveredMonitorIDs = Set(workspaceConfigurations.compactMap { configuration in
            configuration.monitorAssignment
                .toMonitorDescription()
                .resolveMonitor(sortedMonitors: sortedMonitors, ranking: monitorRanking)?
                .id
        })
        return sortedMonitors.filter { !coveredMonitorIDs.contains($0.id) }
    }

    func hasWorkspaceCoverage(in monitors: [Monitor]) -> Bool {
        !monitors.isEmpty && uncoveredMonitors(in: monitors).isEmpty
    }

    mutating func addWorkspace(for monitor: Monitor) {
        let configuration = WorkspaceConfiguration(
            name: WorkspaceConfigurationAddPolicy.nextAvailableWorkspaceName(
                in: workspaceConfigurations
            ),
            monitorAssignment: .specificDisplay(OutputId(from: monitor)),
            layoutType: .defaultLayout
        )
        workspaceConfigurations.append(configuration)
        workspaceConfigurations.sort { WorkspaceIDPolicy.sortsBefore($0.name, $1.name) }
        draftCreatedWorkspaceIDs.insert(configuration.id)
    }

    mutating func removeDraftCreatedWorkspace(_ workspaceID: WorkspaceConfiguration.ID) {
        guard draftCreatedWorkspaceIDs.remove(workspaceID) != nil else { return }
        workspaceConfigurations.removeAll { $0.id == workspaceID }
    }

    func isDraftCreatedWorkspace(_ workspaceID: WorkspaceConfiguration.ID) -> Bool {
        draftCreatedWorkspaceIDs.contains(workspaceID)
    }

    func monitorAssignment(for workspaceID: WorkspaceConfiguration.ID) -> MonitorAssignment? {
        workspaceConfigurations.first(where: { $0.id == workspaceID })?.monitorAssignment
    }

    mutating func setMonitorAssignment(
        _ assignment: MonitorAssignment,
        for workspaceID: WorkspaceConfiguration.ID
    ) {
        guard let index = workspaceConfigurations.firstIndex(where: { $0.id == workspaceID }) else {
            return
        }
        workspaceConfigurations[index].monitorAssignment = assignment
    }
}
