// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

enum MonitorRoutingGridEditor {
    struct Cell: Hashable {
        var column: Int
        var row: Int
    }

    static func place(
        _ monitorID: Monitor.ID,
        at destination: Cell,
        cells: inout [Monitor.ID: Cell]
    ) {
        guard let source = cells[monitorID] else { return }
        if let occupant = cells.first(where: {
            $0.key != monitorID && $0.value == destination
        })?.key {
            cells[occupant] = source
        }
        cells[monitorID] = destination
        normalizeAndCompact(&cells)
    }

    static func normalizeAndCompact(_ cells: inout [Monitor.ID: Cell]) {
        let columns = Array(Set(cells.values.map(\.column))).sorted()
        let rows = Array(Set(cells.values.map(\.row))).sorted()
        let normalizedColumns = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1, $0) })
        let normalizedRows = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1, $0) })

        cells = cells.mapValues { cell in
            Cell(
                column: normalizedColumns[cell.column] ?? 0,
                row: normalizedRows[cell.row] ?? 0
            )
        }
    }
}
