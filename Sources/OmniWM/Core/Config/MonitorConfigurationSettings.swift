// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import Foundation
import OmniWMIPC

@MainActor @Observable
final class MonitorConfigurationSettings {
    private nonisolated static let defaults = SettingsExport.Routing.defaults()
    @ObservationIgnored var onChange: (() -> Void)?

    var routingMode = MonitorConfigurationSettings.defaults.mode {
        didSet { onChange?() }
    }

    var arrangements = MonitorConfigurationSettings.defaults.arrangements {
        didSet { onChange?() }
    }

    var ranking: [OutputId] = [] {
        didSet {
            let normalized = MonitorRanking.normalized(ranking)
            if normalized != ranking {
                ranking = normalized
                return
            }
            onChange?()
        }
    }

    var unmanaged: [OutputId] = [] {
        didSet {
            let normalized = MonitorRanking.normalized(unmanaged)
            if normalized != unmanaged {
                unmanaged = normalized
                return
            }
            onChange?()
        }
    }

    var arrangesAutomatically = false {
        didSet { onChange?() }
    }

    var orientationOverrides: [MonitorOrientationSettings] = [] {
        didSet { onChange?() }
    }

    func export() -> SettingsExport.Routing {
        SettingsExport.Routing(
            mode: routingMode,
            arrangements: arrangements
        )
    }

    func exportDisplays(into export: inout SettingsExport) {
        export.monitorRanking = ranking
        export.unmanagedMonitors = unmanaged
        export.arrangesMonitorsAutomatically = arrangesAutomatically
    }

    func managedDisplays(in connected: [Monitor]) -> [Monitor] {
        guard !unmanaged.isEmpty else { return connected }
        let excluded = Set(unmanaged.flatMap { $0.displays(in: connected) }.map(\.id))
        return connected.filter { $0.isMain || !excluded.contains($0.id) }
    }

    func setManaged(_ managed: Bool, for monitor: Monitor, among connected: [Monitor]) {
        guard managed else {
            unmanaged.append(OutputId(from: monitor))
            return
        }
        unmanaged = unmanaged.flatMap { entry in
            let covered = entry.displays(in: connected)
            guard covered.contains(where: { $0.id == monitor.id }) else { return [entry] }
            return covered.filter { $0.id != monitor.id }.map(OutputId.init(from:))
        }
    }

    func orientationSettings(for monitor: Monitor) -> MonitorOrientationSettings? {
        MonitorSettingsStore.get(for: monitor, in: orientationOverrides)
    }

    func effectiveOrientation(for monitor: Monitor) -> Monitor.Orientation {
        if let override = orientationSettings(for: monitor),
           let orientation = override.orientation
        {
            return orientation
        }
        return monitor.autoOrientation
    }

    func updateOrientationSettings(_ settings: MonitorOrientationSettings, for monitor: Monitor) {
        MonitorSettingsStore.update(settings, for: monitor, in: &orientationOverrides)
    }

    func removeOrientationSettings(for monitor: Monitor) {
        MonitorSettingsStore.remove(for: monitor, from: &orientationOverrides)
    }

    func storeRoutingLayout(_ layout: [MonitorRoutingSettings], for monitors: [Monitor]) {
        MonitorRouting.store(layout, for: monitors, in: &arrangements)
    }
}

extension SettingsStore {
    func applyMonitorSetup(
        routingSettings: [MonitorRoutingSettings],
        monitors: [Monitor],
        mouseWarpEnabled: Bool,
        workspaceConfigurations: [WorkspaceConfiguration]
    ) {
        self.monitors.storeRoutingLayout(routingSettings, for: monitors)
        self.monitors.routingMode = .custom
        self.pointer.enabled = mouseWarpEnabled
        if workspaces.configurations != workspaceConfigurations {
            workspaces.configurations = workspaceConfigurations
        }
    }
}
