// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum MonitorOverrideTarget: Identifiable {
    enum ID: Hashable {
        case output(OutputId)
        case row(UUID)
    }

    case connected(Monitor)
    case saved(OutputId, ID)

    var id: ID {
        switch self {
        case let .connected(monitor): .output(OutputId(from: monitor).selectionIdentity)
        case let .saved(_, id): id
        }
    }

    var monitor: Monitor? {
        if case let .connected(monitor) = self { return monitor }
        return nil
    }

    var name: String {
        switch self {
        case let .connected(monitor): monitor.name
        case let .saved(output, _): output.name
        }
    }

    var output: OutputId {
        switch self {
        case let .connected(monitor): OutputId(from: monitor)
        case let .saved(output, _): output
        }
    }

    var isIdentified: Bool {
        if case .saved(_, .row) = self { return false }
        return true
    }

    var savedIdentifier: String? {
        guard case let .saved(output, id) = self else { return nil }
        if case let .row(uuid) = id { return uuid.uuidString }
        return output.displayUUID ?? output.displayId.map(String.init)
    }

    static func choices<Row: MonitorSettingsType>(monitors: [Monitor], layers: [[Row]]) -> [Self] where Row.ID == UUID {
        var choices = monitors.map(Self.connected)
        var seen = Set(choices.map(\.id))
        for rows in layers {
            let connected = Set(monitors.compactMap { MonitorSettingsStore.get(for: $0, in: rows)?.id })
            let groups = Dictionary(grouping: rows) { OutputId(override: $0).selectionIdentity }
            for row in rows {
                guard !connected.contains(row.id) else { continue }
                let output = OutputId(override: row)
                let identity = output.selectionIdentity
                let id: ID = groups[identity]?.count == 1 && (output.displayUUID != nil || output.displayId != nil)
                    ? .output(identity) : .row(row.id)
                if seen.insert(id).inserted { choices.append(.saved(output, id)) }
            }
        }
        return choices
    }

    func settings<Row: MonitorSettingsType>(in rows: [Row]) -> Row? where Row.ID == UUID {
        switch self {
        case let .connected(monitor): return MonitorSettingsStore.get(for: monitor, in: rows)
        case let .saved(output, .row(id)): return rows.first { $0.id == id && OutputId(override: $0) == output }
        case let .saved(_, .output(identity)):
            let matches = rows.filter { OutputId(override: $0).selectionIdentity == identity }
            return matches.count == 1 ? matches[0] : nil
        }
    }

    func newRow<Row: MonitorSettingsType>(_ make: (String) -> Row) -> Row {
        var row = make(name)
        row.monitorDisplayUUID = output.displayUUID
        row.monitorDisplayId = output.displayId
        return row
    }

    func store<Row: MonitorSettingsType>(_ value: Row?, in rows: inout [Row]) where Row.ID == UUID {
        if let monitor {
            if let value { MonitorSettingsStore.update(value, for: monitor, in: &rows) }
            else { MonitorSettingsStore.remove(for: monitor, from: &rows) }
        } else if let existing = settings(in: rows), let index = rows.firstIndex(of: existing) {
            if let value { rows[index] = value }
            else { rows.remove(at: index) }
        }
    }

    func rows<Row: MonitorSettingsType>(in rows: [Row]) -> [Row] where Row.ID == UUID {
        rows.filter(owns)
    }

    func replaceRows<Row: MonitorSettingsType>(in rows: inout [Row], with values: [Row]) where Row.ID == UUID {
        let index = rows.firstIndex(where: owns) ?? rows.endIndex
        rows.removeAll(where: owns)
        rows.insert(contentsOf: values, at: index)
    }

    private func owns<Row: MonitorSettingsType>(_ row: Row) -> Bool where Row.ID == UUID {
        switch self {
        case let .connected(monitor): MonitorSettingsStore.belongs(row, to: monitor)
        case let .saved(output, .row(id)): row.id == id && OutputId(override: row) == output
        case let .saved(_, .output(identity)): OutputId(override: row).selectionIdentity == identity
        }
    }
}

extension OutputId {
    init(override: some MonitorSettingsType) {
        self.init(
            displayUUID: override.monitorDisplayUUID,
            displayId: override.monitorDisplayId,
            name: override.monitorName
        )
    }

    var selectionIdentity: Self {
        guard displayUUID == nil else { return self }
        return Self(displayId: displayId, name: name.folding(options: .caseInsensitive, locale: nil))
    }
}
