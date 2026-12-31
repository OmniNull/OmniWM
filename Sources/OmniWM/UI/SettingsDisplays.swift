// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

@MainActor
struct SettingsDisplays {
    let monitors: [Monitor]
    let managed: [Monitor]
    let selected: Monitor?
    private let labels: [Monitor.ID: MonitorDisplayLabel]
    private let roles: [Monitor.ID: String]

    init(monitors: [Monitor], settings: SettingsStore, selection: OutputId? = nil) {
        self.monitors = monitors
        managed = settings.monitors.managedDisplays(in: monitors)
        selected = selection?.resolveMonitor(in: monitors) ?? monitors.first(where: \.isMain) ?? monitors.first
        labels = MonitorSettingsTabModel.displayLabels(for: monitors)
        roles = MonitorRanking.roleNames(ranking: settings.monitors.ranking, monitors: managed)
    }

    func isManaged(_ monitor: Monitor) -> Bool {
        managed.contains { $0.id == monitor.id }
    }

    func name(of monitor: Monitor) -> String {
        labels[monitor.id]?.numberedName ?? monitor.name
    }

    func label(of monitor: Monitor) -> MonitorDisplayLabel? {
        labels[monitor.id]
    }

    func role(of monitor: Monitor) -> String {
        isManaged(monitor) ? roles[monitor.id] ?? "" : "Left alone"
    }
}

extension SettingsDisplays {
    func setManaged(_ isManaged: Bool, _ monitor: Monitor, in context: SettingsControlContext) {
        let displays = context.settings.monitors
        let named = context.withUndoName("Display")
        named.change(named.everywhere(displays, \.unmanaged, field: .init(.monitorsUnmanaged)) {
            context.controller.updateWorkspaceConfig()
        }) {
            displays.setManaged(isManaged, for: monitor, among: monitors)
            context.controller.updateWorkspaceConfig()
        }
    }

    func direction(
        of monitor: Monitor, in context: SettingsControlContext,
        onConflict: @escaping (TrackpadGestureConflict?) -> Void = { _ in }
    ) -> SettingsField<Monitor.Orientation?> {
        let settings = context.settings
        let controller = context.controller
        let index = settings.monitors.orientationSettings(for: monitor)
            .flatMap { settings.monitors.orientationOverrides.firstIndex(of: $0) }
        return SettingsField(
            read: { settings.monitors.orientationSettings(for: monitor)?.orientation },
            mark: .init(.monitorOrientationOverrides, index: index, leaf: "orientation"),
            write: { value in
                let conflict = settings.updateMonitorOrientation(
                    value, for: monitor, monitors: controller.workspaceManager.monitors
                )
                onConflict(conflict)
                if conflict == nil { controller.updateMonitorOrientations() }
            },
            capture: {
                .capture({ settings.monitors.orientationOverrides }, restore: { rows in
                    let conflict = GestureSettingsValidation.conflict(
                        gestures: settings.gestures.export(), orientationOverrides: rows,
                        monitors: controller.workspaceManager.monitors
                    )
                    onConflict(conflict)
                    guard conflict == nil else { return }
                    settings.monitors.orientationOverrides = rows
                    controller.updateMonitorOrientations()
                })
            }
        )
    }

    func order(in context: SettingsControlContext) -> SettingsField<[OutputId]> {
        context.everywhere(context.settings.monitors, \.ranking, field: .init(.monitorsRanking)) {
            context.controller.updateWorkspaceConfig()
        }
    }

    func map(in settings: MonitorConfigurationSettings) -> MonitorSettingsTabModel.RoutingEditorLayout {
        MonitorSettingsTabModel.routingEditorLayout(arrangements: settings.arrangements, monitors: managed)
    }

    func resetMap(in context: SettingsControlContext) {
        store(MonitorRouting.seedLayout(from: managed), in: context)
    }

    func place(
        _ id: Monitor.ID, in context: SettingsControlContext,
        at target: (MonitorRoutingGridEditor.Cell) -> MonitorRoutingGridEditor.Cell
    ) {
        var cells: [Monitor.ID: MonitorRoutingGridEditor.Cell] = [:]
        for (monitor, entry) in zip(managed, map(in: context.settings.monitors).settings) {
            cells[monitor.id] = .init(column: entry.gridColumn, row: entry.gridRow)
        }
        guard let cell = cells[id] else { return }
        MonitorRoutingGridEditor.place(id, at: target(cell), cells: &cells)
        store(MonitorSettingsTabModel.routingSettingsAfterEdit(
            monitors: managed, cells: cells.mapValues { (column: $0.column, row: $0.row) }
        ), in: context)
    }

    func move(_ id: Monitor.ID, _ direction: Direction, in context: SettingsControlContext) {
        place(id, in: context) { cell in
            var cell = cell
            switch direction {
            case .left: cell.column -= 1
            case .right: cell.column += 1
            case .up: cell.row -= 1
            case .down: cell.row += 1
            }
            return cell
        }
    }

    private func store(_ layout: [MonitorRoutingSettings], in context: SettingsControlContext) {
        let settings = context.settings.monitors
        let named = context.withUndoName("Map")
        named.change(named.everywhere(settings, \.arrangements, field: .init(.routingArrangements))) {
            settings.storeRoutingLayout(layout, for: managed)
        }
    }
}
