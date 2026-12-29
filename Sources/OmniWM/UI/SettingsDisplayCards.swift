// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsDisplayCard: View {
    let monitor: Monitor
    let displays: SettingsDisplays
    let context: SettingsControlContext
    @State private var rejected: TrackpadGestureConflict?

    private var settings: SettingsStore {
        context.settings
    }

    private var conflict: TrackpadGestureConflict? {
        rejected ?? GestureSettingsValidation.conflict(
            gestures: settings.gestures.export(), orientationOverrides: settings.monitors.orientationOverrides,
            monitors: context.controller.workspaceManager.monitors
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "display")
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.tint, in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(displays.name(of: monitor)).font(.title3.bold())
                    Text(details).font(.callout).foregroundStyle(.secondary)
                }
            }
            management
            direction
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsPanel(cornerRadius: 20, tint: .blue)
    }

    private var details: String {
        let size = "\(Int(monitor.frame.width)) × \(Int(monitor.frame.height))"
        return [displays.role(of: monitor), size].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var management: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Manage this display")
                Spacer(minLength: 12)
                Toggle("Manage this display", isOn: Binding(
                    get: { displays.isManaged(monitor) }, set: { displays.setManaged($0, monitor, in: context) }
                ))
                .settingsSwitch()
                .disabled(monitor.isMain)
            }
            .settingsField(.monitorsUnmanaged)
            Text(
                monitor.isMain
                    ? "Always, on the display with the menu bar."
                    : "When off: no workspaces, no bar and no tiling here. Its windows move to your other displays."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var direction: some View {
        let named = context.withUndoName("Direction")
        let field = displays.direction(of: monitor, in: named) { rejected = $0 }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Columns go")
            SettingsPictureChoicesControl(field: field, context: named, choices: [
                SettingsChoice(value: nil, label: "By shape"),
                SettingsChoice(value: .horizontal, label: "Sideways"),
                SettingsChoice(value: .vertical, label: "Up and down")
            ]) { orientation, _ in
                SettingsDirectionGlyph(orientation: orientation ?? monitor.autoOrientation)
                    .opacity(orientation == nil ? 0.6 : 1)
            }
            .settingsField(field.mark)
            Text("By shape means up and down on a display that stands upright.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let conflict {
                Label(conflict.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct SettingsDirectionGlyph: View {
    let orientation: Monitor.Orientation

    var body: some View {
        let isUpright = orientation == .vertical
        let layout = isUpright ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 3))
        layout {
            ForEach([1, 0.6, 0.35], id: \.self) { strength in
                RoundedRectangle(cornerRadius: 2.5)
                    .frame(width: isUpright ? 26 : 11, height: isUpright ? 7 : 26)
                    .opacity(strength)
            }
        }
        .frame(height: 28)
    }
}

struct SettingsDisplayOrder: View {
    let displays: SettingsDisplays
    let context: SettingsControlContext

    var body: some View {
        let named = context.withUndoName("Order")
        let field = displays.order(in: named)
        let ranking = field.value
        VStack(alignment: .leading, spacing: 10) {
            if ranking.isEmpty {
                caption("The one with the menu bar, then the others from left to right.")
                Button("Choose the Order Yourself") {
                    let order = MonitorRanking.roleOrder(ranking: [], sortedMonitors: displays.managed)
                    named.choose(order.map(OutputId.init(from:)), in: field)
                }
            } else {
                let ranks = MonitorRanking.effectiveRanks(ranking: ranking, monitors: displays.managed)
                ForEach(Array(zip(ranking, ranks).enumerated()), id: \.element.0) { index, entry in
                    row(entry.0, rank: entry.1, at: index, of: ranking.count) { next in named.choose(next, in: field) }
                }
                HStack {
                    let addable = MonitorRanking.addable(connected: displays.managed, ranking: ranking)
                    if !addable.isEmpty {
                        Menu("Add a Display") {
                            ForEach(addable, id: \.self) { entry in
                                Button(name(of: entry)) { named.choose(ranking + [entry], in: field) }
                            }
                        }
                        .fixedSize()
                    }
                    Button("Back to Automatic") { named.choose([], in: field) }
                }
                caption("Displays that aren’t connected are skipped.")
            }
        }
        .settingsField(.monitorsRanking)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func name(of entry: OutputId) -> String {
        MonitorRanking.resolve(entry, in: displays.monitors).map(displays.name(of:)) ?? entry.name
    }

    private func row(
        _ entry: OutputId, rank: Int?, at index: Int, of count: Int, change: @escaping ([OutputId]) -> Void
    ) -> some View {
        let ranking = context.settings.monitors.ranking
        return HStack(spacing: 8) {
            Text(rank.map { ($0 + 1).formatted() } ?? "–")
                .font(.callout.bold())
                .frame(width: 26, height: 26)
                .background(.primary.opacity(0.08), in: .circle)
            Text(name(of: entry)).lineLimit(1)
            if rank == nil {
                let connected = MonitorRanking.resolve(entry, in: displays.monitors)
                let reason = connected.map { displays.isManaged($0) ? "Already listed" : "Left alone" }
                Text(reason ?? "Not connected").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Group {
                Button { change(MonitorRanking.moving(ranking, from: index, by: -1)) } label: {
                    Label("Earlier", systemImage: "chevron.up")
                }
                .disabled(index == 0)
                Button { change(MonitorRanking.moving(ranking, from: index, by: 1)) } label: {
                    Label("Later", systemImage: "chevron.down")
                }
                .disabled(index == count - 1)
                Button { change(MonitorRanking.removing(ranking, at: index)) } label: {
                    Label("Remove", systemImage: "minus.circle")
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }
}

struct SettingsDisplayMap: View {
    let displays: SettingsDisplays
    let context: SettingsControlContext
    let select: (Monitor.ID) -> Void

    var body: some View {
        let layout = displays.map(in: context.settings.monitors)
        let row = layout.arrangementID?.uuidString
        if layout.settings.isEmpty {
            Text("This map doesn’t match the displays that are connected.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                RoutingArrangementCanvas(
                    tiles: zip(displays.managed, layout.settings).map { monitor, entry in
                        RoutingArrangementCanvas.Tile(
                            monitor: monitor, column: entry.gridColumn, row: entry.gridRow,
                            displayLabel: displays.label(of: monitor)
                        )
                    },
                    selected: displays.selected?.id, onSelect: select,
                    onPlace: { id, column, row in
                        displays.place(id, in: context) { _ in .init(column: column, row: row) }
                    },
                    alignment: context.settings.pointer.crossingAlignment, height: 160
                )
                if let selected = displays.selected, displays.isManaged(selected) { arrows(selected) }
                Text("Focus, windows and the pointer cross between displays in the same row or column.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Back to How They Stand") { displays.resetMap(in: context) }
            }
            .settingsField(.routingArrangements, row: row, leaf: "monitors")
        }
    }

    private func arrows(_ monitor: Monitor) -> some View {
        HStack(spacing: 6) {
            Text("Move \(displays.name(of: monitor))").lineLimit(1)
            Spacer()
            ForEach(
                [(Direction.left, "arrow.left"), (.up, "arrow.up"), (.down, "arrow.down"), (.right, "arrow.right")],
                id: \.1
            ) { direction, icon in
                Button { displays.move(monitor.id, direction, in: context) } label: {
                    Image(systemName: icon).frame(width: 18)
                }
            }
        }
    }
}
