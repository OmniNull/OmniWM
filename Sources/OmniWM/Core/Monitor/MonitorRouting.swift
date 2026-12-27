// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

enum MonitorRouting {
    enum Adjacency: Equatable {
        case monitor(Monitor)
        case edge
        case fallBackToMacOS
    }

    static func arrangementIndex(for monitors: [Monitor], in arrangements: [MonitorArrangement]) -> Int? {
        guard !monitors.isEmpty else { return nil }
        var selectedIndex: Int?
        var selectedCount = Int.max

        for index in arrangements.indices {
            let layout = arrangements[index].monitors
            guard layout.count >= monitors.count,
                  layout.count < selectedCount,
                  monitors.allSatisfy({ MonitorSettingsStore.get(for: $0, in: layout) != nil })
            else { continue }
            if layout.count == monitors.count { return index }
            selectedIndex = index
            selectedCount = layout.count
        }

        return selectedIndex
    }

    static func exactArrangementIndex(for monitors: [Monitor], in arrangements: [MonitorArrangement]) -> Int? {
        guard let index = arrangementIndex(for: monitors, in: arrangements),
              arrangements[index].monitors.count == monitors.count
        else { return nil }
        return index
    }

    static func layout(for monitors: [Monitor], in arrangements: [MonitorArrangement]) -> [MonitorRoutingSettings] {
        guard let index = arrangementIndex(for: monitors, in: arrangements) else { return [] }
        return arrangements[index].monitors
    }

    static func store(
        _ layout: [MonitorRoutingSettings],
        for monitors: [Monitor],
        in arrangements: inout [MonitorArrangement]
    ) {
        guard !monitors.isEmpty else { return }
        if let index = exactArrangementIndex(for: monitors, in: arrangements) {
            arrangements[index].monitors = layout
        } else {
            arrangements.append(MonitorArrangement(monitors: layout))
        }
    }

    static func gridAdjacent(
        from source: Monitor,
        direction: Direction,
        layout: [MonitorRoutingSettings],
        monitors: [Monitor],
        wrapAround: Bool
    ) -> Adjacency {
        guard let grid = Grid(layout: layout, monitors: monitors) else { return .fallBackToMacOS }
        return grid.adjacent(from: source.id, direction: direction, wrapAround: wrapAround)
    }

    struct Grid {
        private let monitors: [Monitor]
        private let cells: [GridCell]

        init?(layout: [MonitorRoutingSettings], monitors: [Monitor]) {
            guard let completeLayout = MonitorRouting.completeLayout(layout, for: monitors) else { return nil }
            self.monitors = monitors
            cells = completeLayout.map { GridCell(column: $0.gridColumn, row: $0.gridRow) }
        }

        func adjacent(from source: Monitor.ID, direction: Direction, wrapAround: Bool) -> Adjacency {
            guard let originIndex = monitors.firstIndex(where: { $0.id == source }) else { return .fallBackToMacOS }
            let origin = cells[originIndex]
            var nearest: (index: Int, offset: Int)?
            var farthestBehind: (index: Int, offset: Int)?
            for index in cells.indices where index != originIndex && cells[index].sharesLine(
                with: origin,
                direction: direction
            ) {
                let offset = cells[index].offset(from: origin, direction: direction)
                if offset > 0, offset < nearest?.offset ?? .max { nearest = (index, offset) }
                if offset < farthestBehind?.offset ?? .max { farthestBehind = (index, offset) }
            }
            if let nearest { return .monitor(monitors[nearest.index]) }
            guard wrapAround, let farthestBehind else { return .edge }
            return .monitor(monitors[farthestBehind.index])
        }
    }

    static func reachesEveryDisplay(_ monitors: [Monitor], neighbor: (Monitor, Direction) -> Monitor?) -> Bool {
        monitors.allSatisfy { start in
            var reached: Set<Monitor.ID> = [start.id]
            var pending = [start]
            while let source = pending.popLast() {
                for direction in [Direction.left, .right, .up, .down] {
                    guard let next = neighbor(source, direction), reached.insert(next.id).inserted else { continue }
                    pending.append(next)
                }
            }
            return reached.count == monitors.count
        }
    }

    static func completeLayout(
        _ layout: [MonitorRoutingSettings],
        for monitors: [Monitor]
    ) -> [MonitorRoutingSettings]? {
        var completeLayout: [MonitorRoutingSettings] = []
        completeLayout.reserveCapacity(monitors.count)
        var occupiedCells = Set<GridCell>()
        occupiedCells.reserveCapacity(monitors.count)

        for monitor in monitors {
            guard let settings = MonitorSettingsStore.get(for: monitor, in: layout) else {
                return nil
            }
            let cell = GridCell(column: settings.gridColumn, row: settings.gridRow)
            guard occupiedCells.insert(cell).inserted else { return nil }
            completeLayout.append(settings)
        }

        return completeLayout
    }

    static func seedLayout(from monitors: [Monitor]) -> [MonitorRoutingSettings] {
        func shareARow(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
            lhs.minY < rhs.maxY && rhs.minY < lhs.maxY
        }
        let frames = monitors.map(\.deskFrame)
        let rows = lines(of: frames, sortedBy: { $0.midY > $1.midY }, together: shareARow)
        let columns = lines(of: frames, sortedBy: { $0.midX < $1.midX }, together: { lhs, rhs in
            lhs.minX < rhs.maxX && rhs.minX < lhs.maxX && !shareARow(lhs, rhs)
        })
        let layout = self.layout(monitors, columns: columns, rows: rows)
        if reachesEveryDisplay(on: layout, monitors) { return layout }
        let inARow = lines(of: frames, sortedBy: { $0.midX < $1.midX }, together: { _, _ in false })
        return self.layout(monitors, columns: inARow, rows: monitors.map { _ in 0 })
    }

    private static func layout(_ monitors: [Monitor], columns: [Int], rows: [Int]) -> [MonitorRoutingSettings] {
        monitors.indices.map { index in
            MonitorRoutingSettings(
                monitorName: monitors[index].name,
                monitorDisplayUUID: monitors[index].displayUUID,
                monitorDisplayId: monitors[index].displayId,
                gridColumn: columns[index],
                gridRow: rows[index]
            )
        }
    }

    private static func reachesEveryDisplay(on layout: [MonitorRoutingSettings], _ monitors: [Monitor]) -> Bool {
        guard let grid = Grid(layout: layout, monitors: monitors) else { return true }
        return reachesEveryDisplay(monitors) { monitor, direction in
            guard case let .monitor(next) = grid.adjacent(from: monitor.id, direction: direction, wrapAround: false)
            else { return nil }
            return next
        }
    }

    private static func lines(
        of frames: [CGRect], sortedBy isBefore: (CGRect, CGRect) -> Bool, together: (CGRect, CGRect) -> Bool
    ) -> [Int] {
        var lines = [Int](repeating: 0, count: frames.count)
        var members: [Int] = []
        var line = 0
        for index in frames.indices.sorted(by: { isBefore(frames[$0], frames[$1]) }) {
            if !members.allSatisfy({ together(frames[$0], frames[index]) }) {
                members = []
                line += 1
            }
            members.append(index)
            lines[index] = line
        }
        return lines
    }
}

private struct GridCell: Hashable {
    let column: Int
    let row: Int

    func sharesLine(with origin: GridCell, direction: Direction) -> Bool {
        switch direction {
        case .left,
             .right: row == origin.row
        case .up,
             .down: column == origin.column
        }
    }

    func offset(from origin: GridCell, direction: Direction) -> Int {
        switch direction {
        case .right: column - origin.column
        case .left: origin.column - column
        case .down: row - origin.row
        case .up: origin.row - row
        }
    }
}
