// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct MonitorSettingsTab: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    let navigation: SettingsNavigationModel

    @State private var selectedMonitor: Monitor.ID?
    @State private var connectedMonitors: [Monitor] = []
    @State private var isMonitorSetupPresented = false

    private var arrangesDisplays: Bool {
        settings.monitors.arrangesAutomatically
    }

    private var sortedMonitors: [Monitor] {
        MonitorSettingsTabModel.sortedMonitors(connectedMonitors)
    }

    private var managedMonitors: [Monitor] {
        settings.monitors.managedDisplays(in: sortedMonitors)
    }

    private var displayLabels: [Monitor.ID: MonitorDisplayLabel] {
        MonitorSettingsTabModel.displayLabels(for: sortedMonitors)
    }

    private var effectiveSelectedMonitorID: Monitor.ID? {
        MonitorSettingsTabModel.normalizedSelection(selectedMonitor, monitors: sortedMonitors)
    }

    private var selectedConnectedMonitor: Monitor? {
        guard let monitorID = effectiveSelectedMonitorID else { return nil }
        return sortedMonitors.first(where: { $0.id == monitorID })
    }

    private var routingEditorLayout: MonitorSettingsTabModel.RoutingEditorLayout {
        MonitorSettingsTabModel.routingEditorLayout(
            arrangements: settings.monitors.arrangements,
            monitors: managedMonitors
        )
    }

    private func routingTiles(
        layout: [MonitorRoutingSettings],
        labels: [Monitor.ID: MonitorDisplayLabel]
    ) -> [RoutingArrangementCanvas.Tile] {
        zip(managedMonitors, layout).map { monitor, entry in
            RoutingArrangementCanvas.Tile(
                monitor: monitor,
                column: entry.gridColumn,
                row: entry.gridRow,
                displayLabel: labels[monitor.id]
            )
        }
    }

    private func routingRows(labels: [Monitor.ID: MonitorDisplayLabel]) -> [RoutingAccessibleEditor.Row] {
        managedMonitors.map { monitor in
            RoutingAccessibleEditor.Row(
                id: monitor.id,
                name: labels[monitor.id]?.accessibilityName ?? monitor.name
            )
        }
    }

    private var usesCustomMap: Binding<Bool> {
        Binding(
            get: { settings.monitors.routingMode == .custom },
            set: { isOn in
                settings.monitors.routingMode = isOn ? .custom : .macOS
                ensureRoutingSeeded()
            }
        )
    }

    var body: some View {
        SettingsTabs(
            selection: Binding(get: { navigation.route.tab ?? "arrangement" }, set: { navigation.selectTab($0) }),
            tabs: [("Arrangement", "arrangement"), ("Behavior", "behavior")]
        ) { tab in
            if tab != "behavior" {
                Form { arrangementSections }
                    .formStyle(.grouped)
            } else {
                Form {
                    Section("Display") {
                        let labels = displayLabels
                        Picker("Configure Display", selection: $selectedMonitor) {
                            ForEach(sortedMonitors, id: \.id) { monitor in
                                Text(labels[monitor.id]?.numberedName ?? monitor.name).tag(Optional(monitor.id))
                            }
                        }
                        .id("Configure Display")
                        if let monitor = selectedConnectedMonitor {
                            MonitorManagementToggle(
                                settings: settings.monitors, monitor: monitor, connectedMonitors: connectedMonitors,
                                onChange: controller.updateWorkspaceConfig
                            )
                        }
                    }
                    .id("Display")
                    behaviorSections
                }
                .formStyle(.grouped)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .onAppear {
            refreshConnectedMonitors()
            presentRequestedMonitorSetupIfNeeded()
        }
        .onChange(of: navigation.hasPendingMonitorSetupPresentation) { _, pending in
            guard pending else { return }
            presentRequestedMonitorSetupIfNeeded()
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            refreshConnectedMonitors()
        }
        .sheet(isPresented: $isMonitorSetupPresented) {
            MonitorSetupGuide(
                settings: settings,
                controller: controller,
                monitors: sortedMonitors,
                onFinish: { isMonitorSetupPresented = false },
                onSkip: { isMonitorSetupPresented = false }
            )
        }
    }

    @ViewBuilder
    private var arrangementSections: some View {
        let labels = displayLabels
        DisplayArrangementSection(
            settings: settings,
            arranger: controller.serviceLifecycleManager.displayArranger,
            monitors: sortedMonitors,
            labels: labels,
            selected: effectiveSelectedMonitorID,
            onSelect: { selectedMonitor = $0 },
            onRunSetup: { isMonitorSetupPresented = true }
        )

        MonitorRolesSection(
            settings: settings.monitors,
            connectedMonitors: connectedMonitors,
            managedMonitors: managedMonitors,
            displayLabels: labels,
            onRankingChanged: controller.updateWorkspaceConfig
        )

        Section("Custom Map") { customMap(labels: labels) }
            .id("Custom Map")
    }

    @ViewBuilder
    private func customMap(labels: [Monitor.ID: MonitorDisplayLabel]) -> some View {
        Toggle("Use a Custom Map", isOn: usesCustomMap)
            .settingsField(.routingMode)

        SettingsCaption(
            "For directions that differ from your desk. Displays in the same row or column can exchange focus, windows, and the pointer. OmniWM remembers a map for each set of connected displays."
        )

        if settings.monitors.routingMode == .custom {
            let layout = routingEditorLayout
            let row = layout.arrangementID?.uuidString
            let tiles = routingTiles(layout: layout.settings, labels: labels)
            if tiles.isEmpty {
                Text(
                    connectedMonitors
                        .isEmpty ? "No monitors detected." : "This map does not match the connected monitors."
                )
                .foregroundStyle(.secondary)
            } else {
                RoutingArrangementCanvas(
                    tiles: tiles,
                    selected: effectiveSelectedMonitorID,
                    onSelect: { selectedMonitor = $0 },
                    onPlace: { placeRouting($0, column: $1, row: $2) },
                    alignment: settings.pointer.crossingAlignment
                )
                .settingsField(.routingArrangements, row: row, leaf: "monitors")

                let neighbors = layout.neighborPreview(
                    from: effectiveSelectedMonitorID, monitors: managedMonitors, labels: labels
                )
                ForEach(neighbors, id: \.direction) { entry in
                    LabeledContent(entry.direction) {
                        Text(entry.name).foregroundStyle(.secondary)
                    }
                }

                RoutingAccessibleEditor(rows: routingRows(labels: labels), onMove: { moveRouting($0, $1) })
                    .settingsField(.routingArrangements, row: row, leaf: "monitors")
            }

            if !sortedMonitors.isEmpty { SettingsCaption(layout.source.explanation) }

            Button("Reset to Your Desk") { seedFromDesk() }
                .settingsField(.routingArrangements, row: row, leaf: "monitors")
        }
    }

    @ViewBuilder
    private var behaviorSections: some View {
        Section("Cross-Monitor Behavior") {
            Toggle("Focus Across Monitor at Edge", isOn: Bindable(settings.focus).crossesMonitorAtEdge)
                .id("Focus Across Monitor at Edge")
                .settingsField(.focusCrossesMonitorAtEdge)
            Toggle("Move Window Across Monitor at Edge", isOn: Bindable(settings.focus).moveCrossesMonitorAtEdge)
                .id("Move Window Across Monitor at Edge")
                .settingsField(.focusMoveCrossesMonitorAtEdge)
            Toggle("Follow Window to Monitor", isOn: Bindable(settings.focus).followsWindowToMonitor)
                .id("Follow Window to Monitor")
                .settingsField(.focusFollowsWindowToMonitor)
            Toggle(isOn: arrangesDisplays ? .constant(true) : Bindable(settings.pointer).enabled) {
                HStack(spacing: 8) {
                    Text("Mouse Warp")
                    MonitorBadge(text: "Recommended")
                }
            }
            .settingsField(.mouseWarpEnabled)
            .disabled(arrangesDisplays)
            Toggle("Constrain Cursor to Arrangement", isOn: Bindable(settings.pointer).constrainToArrangement)
                .id("Constrain Cursor to Arrangement")
                .settingsField(.mouseWarpConstrainToArrangement)
                .disabled(!settings.warpsPointer || settings.monitors.routingMode != .custom)
            Picker("Line Up Displays", selection: Bindable(settings.pointer).crossingAlignment) {
                ForEach(MouseWarpAlignment.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .id("Line Up Displays")
            .settingsField(.mouseWarpCrossingAlignment)
            .disabled(!settings.warpsPointer)

            LabeledContent("Mouse Warp Margin") {
                Stepper(value: Bindable(settings.pointer).margin, in: 1 ... 10) {
                    Text("\(settings.pointer.margin) px")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .disabled(!settings.warpsPointer)
            .settingsField(.mouseWarpMargin)

            SettingsCaption(
                arrangesDisplays
                    ? "Mouse Warp moves the pointer between displays the way they stand on your desk or your Custom Map. It stays on while OmniWM arranges your displays."
                    : "Mouse Warp moves the pointer between displays the way they stand on your desk or your Custom Map, also where macOS has them touch only at a corner."
            )
        }
        .id("Cross-Monitor Behavior")

        Section("Monitor Orientation") {
            if let monitor = selectedConnectedMonitor,
               let displayLabel = displayLabels[monitor.id]
            {
                SelectedMonitorDetails(
                    settings: settings,
                    controller: controller,
                    monitor: monitor,
                    displayLabel: displayLabel
                )
                .id(OutputId(from: monitor))
            } else {
                Text("No monitors detected.")
                    .foregroundStyle(.secondary)
            }
        }
        .id("Monitor Orientation")
    }

    private func presentRequestedMonitorSetupIfNeeded() {
        guard navigation.consumeMonitorSetupPresentationRequest() else { return }
        isMonitorSetupPresented = true
    }

    private func refreshConnectedMonitors() {
        let monitors = Monitor.current()
        selectedMonitor = MonitorSettingsTabModel.refreshedSelection(selectedConnectedMonitor, monitors: monitors)
        connectedMonitors = monitors
    }
}

extension MonitorSettingsTab {
    private func ensureRoutingSeeded() {
        guard settings.monitors.routingMode == .custom else { return }
        guard MonitorSettingsTabModel.shouldSeedRouting(
            arrangements: settings.monitors.arrangements,
            monitors: managedMonitors
        ) else { return }
        seedFromDesk()
    }

    private func seedFromDesk() {
        settings.monitors.storeRoutingLayout(MonitorRouting.seedLayout(from: managedMonitors), for: managedMonitors)
    }

    private func placeRouting(_ monitorID: Monitor.ID, column: Int, row: Int) {
        let monitors = managedMonitors
        let layout = routingEditorLayout.settings
        var cells: [Monitor.ID: MonitorRoutingGridEditor.Cell] = [:]
        for (monitor, entry) in zip(monitors, layout) {
            cells[monitor.id] = .init(column: entry.gridColumn, row: entry.gridRow)
        }
        MonitorRoutingGridEditor.place(
            monitorID,
            at: .init(column: column, row: row),
            cells: &cells
        )
        let updated = MonitorSettingsTabModel.routingSettingsAfterEdit(
            monitors: monitors,
            cells: cells.mapValues { (column: $0.column, row: $0.row) }
        )
        settings.monitors.storeRoutingLayout(updated, for: monitors)
    }

    private func moveRouting(_ monitorID: Monitor.ID, _ direction: Direction) {
        let monitors = managedMonitors
        let layout = routingEditorLayout.settings
        guard let index = monitors.firstIndex(where: { $0.id == monitorID }),
              layout.indices.contains(index)
        else { return }
        let entry = layout[index]
        var column = entry.gridColumn
        var row = entry.gridRow
        switch direction {
        case .left: column -= 1
        case .right: column += 1
        case .up: row -= 1
        case .down: row += 1
        }
        placeRouting(monitorID, column: column, row: row)
    }
}

private struct MonitorBadgeRow: View {
    let displayLabel: MonitorDisplayLabel
    let isMain: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let duplicateBadge = displayLabel.badgeText {
                MonitorBadge(text: duplicateBadge)
            }

            if isMain {
                MonitorBadge(text: "Main")
            }
        }
    }
}

private struct MonitorBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

private struct SelectedMonitorDetails: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    let monitor: Monitor
    let displayLabel: MonitorDisplayLabel
    @State private var rejectedGestureConflict: TrackpadGestureConflict?

    private var orientationOverride: Monitor.Orientation? {
        settings.monitors.orientationSettings(for: monitor)?.orientation
    }

    private var gestureConflict: TrackpadGestureConflict? {
        rejectedGestureConflict ?? GestureSettingsValidation.conflict(
            gestures: settings.gestures.export(),
            orientationOverrides: settings.monitors.orientationOverrides,
            monitors: controller.workspaceManager.monitors
        )
    }

    var body: some View {
        let stored = settings.monitors.orientationSettings(for: monitor)
        let rowIndex = stored.flatMap { settings.monitors.orientationOverrides.firstIndex(of: $0) }
        LabeledContent("Monitor") {
            HStack(spacing: 8) {
                Text(displayLabel.name)
                    .fontWeight(.medium)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)

                MonitorBadgeRow(displayLabel: displayLabel, isMain: monitor.isMain)
            }
        }

        LabeledContent("Auto-detected") {
            Text(monitor.autoOrientation.displayName)
                .foregroundStyle(.secondary)
        }

        LabeledContent("Current") {
            Text((stored?.orientation ?? monitor.autoOrientation).displayName)
                .fontWeight(.medium)
        }

        Picker("Orientation Override", selection: Binding(
            get: { orientationOverride },
            set: { newValue in
                updateOrientation(newValue)
            }
        )) {
            Text("Auto").tag(nil as Monitor.Orientation?)
            Text("Horizontal").tag(Monitor.Orientation.horizontal as Monitor.Orientation?)
            Text("Vertical").tag(Monitor.Orientation.vertical as Monitor.Orientation?)
        }
        .id("Orientation Override")
        .settingsField(.monitorOrientationOverrides, index: rowIndex, leaf: "orientation")
        .pickerStyle(.segmented)

        if stored?.orientation != nil {
            Button("Reset to Auto") {
                updateOrientation(nil)
            }
            .id("Reset to Auto")
            .settingsField(.monitorOrientationOverrides, index: rowIndex, leaf: "orientation")
        }

        SettingsCaption("Vertical monitors scroll windows top-to-bottom instead of left-to-right.")

        if let conflict = gestureConflict {
            Label(conflict.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    private func updateOrientation(_ orientation: Monitor.Orientation?) {
        rejectedGestureConflict = settings.updateMonitorOrientation(
            orientation,
            for: monitor,
            monitors: controller.workspaceManager.monitors
        )
        guard rejectedGestureConflict == nil else { return }
        controller.updateMonitorOrientations()
    }
}
