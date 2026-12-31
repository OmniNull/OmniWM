// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct OverviewArrangement: Equatable {
    struct Space: Equatable {
        let length: CGFloat
        let breadth: CGFloat
        let unitBreadth: CGFloat
        let occupiedPadding: CGFloat
        let linePadding: CGFloat
        let emptyLength: CGFloat
        let gap: CGFloat
        let smallestScale: CGFloat
        static let maximumEmptyRows = 3
        var emptyRows = maximumEmptyRows

        func emptyColumns(_ count: Int) -> Int {
            (count + emptyRows - 1) / emptyRows
        }

        func emptyGroupLength(_ count: Int) -> CGFloat {
            let columns = CGFloat(emptyColumns(count))
            return columns * emptyLength + (columns - 1) * gap
        }
    }

    static let largestScale: CGFloat = 0.46
    static let emptyLineScale: CGFloat = 0.1
    static let keptShareOfBest: CGFloat = 0.8
    static let maximumLineCount = 12
    static let meanWeight: CGFloat = 0.2

    let lines: [Range<Int>]
    let scales: [CGFloat]

    var starts: Set<Int> {
        Set(lines.lazy.map(\.lowerBound))
    }

    static func fitting(
        _ spans: [CGFloat],
        in space: Space,
        keeping starts: Set<Int> = [],
        whileOpen: Bool = false
    ) -> OverviewArrangement {
        guard !spans.isEmpty else { return OverviewArrangement(lines: [], scales: []) }
        let measure = Measure(spans: spans, space: space)
        let kept = starts.isEmpty ? nil : measure.fitted(lines(startingAt: starts, count: spans.count))
        if whileOpen, let kept { return kept.readable(measure) }
        let best = best(measure)
        if let kept,
           kept.smallest(measure) >= (best?.smallest(measure) ?? 0) * keptShareOfBest { return kept.readable(measure) }
        return (best ?? overflowing(measure)).readable(measure)
    }

    private func readable(_ measure: Measure) -> OverviewArrangement {
        var readable = scales
        for index in lines.indices
            where scales[index] < measure.space.smallestScale && measure.isOccupied(lines[index])
        {
            readable[index] = measure.space.smallestScale
        }
        return OverviewArrangement(lines: lines, scales: readable)
    }

    private func smallest(_ measure: Measure) -> CGFloat {
        var smallest = CGFloat.infinity
        for index in lines.indices where measure.isOccupied(lines[index]) {
            smallest = min(smallest, scales[index])
        }
        return smallest.isFinite ? smallest : 0
    }

    private static func lines(startingAt starts: Set<Int>, count: Int) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        lines.reserveCapacity(starts.count)
        var start = 0
        for index in 1 ..< count where starts.contains(index) {
            lines.append(start ..< index)
            start = index
        }
        lines.append(start ..< count)
        return lines
    }

    private static func overflowing(_ measure: Measure) -> OverviewArrangement {
        var lines: [Range<Int>] = []
        var start = 0
        for index in measure.spans.indices.dropFirst()
            where measure.length(of: start ..< index + 1, scale: measure.space.smallestScale) > measure.space.length
        {
            lines.append(start ..< index)
            start = index
        }
        lines.append(start ..< measure.spans.count)
        return OverviewArrangement(
            lines: lines,
            scales: lines.map { measure.isOccupied($0) ? measure.space.smallestScale : emptyLineScale }
        )
    }
}

extension OverviewArrangement {
    private struct Step {
        let end: Int
        let parent: Int
        let occupied: Int
        let smallest: CGFloat
        let total: CGFloat

        func dominates(_ other: Step) -> Bool {
            occupied == other.occupied && smallest >= other.smallest && total >= other.total
        }

        func value(in room: CGFloat) -> CGFloat {
            guard occupied > 0 else { return 0 }
            let count = CGFloat(occupied)
            return min(smallest, room / count) + min(total, room) / count * meanWeight
        }
    }

    private static func best(_ measure: Measure) -> OverviewArrangement? {
        let count = measure.spans.count
        var steps = [Step(end: 0, parent: 0, occupied: 0, smallest: .infinity, total: 0)]
        var prefixes = Array(repeating: 0 ..< 0, count: count + 1)
        prefixes[0] = 0 ..< 1
        var bestValue = -CGFloat.infinity
        var winner = 0
        for lineCount in 1 ... min(count, maximumLineCount) {
            for end in stride(from: count, through: lineCount, by: -1) {
                let first = steps.count
                for start in lineCount - 1 ..< end {
                    guard !prefixes[start].isEmpty, let scale = measure.scale(of: start ..< end) else { continue }
                    for parent in prefixes[start] {
                        let previous = steps[parent]
                        let next = Step(
                            end: end, parent: parent, occupied: previous.occupied + (scale.isFinite ? 1 : 0),
                            smallest: min(previous.smallest, scale),
                            total: previous.total + (scale.isFinite ? scale : 0)
                        )
                        insert(next, into: &steps, from: first)
                    }
                }
                prefixes[end] = first ..< steps.count
            }
            for index in prefixes[count] {
                let room = measure.room(lines: lineCount, occupied: steps[index].occupied)
                guard room > 0 else { continue }
                let value = steps[index].value(in: room)
                if value > bestValue {
                    bestValue = value
                    winner = index
                }
            }
        }
        guard winner > 0 else { return nil }
        var lines: [Range<Int>] = []
        while winner > 0 {
            let step = steps[winner]
            winner = step.parent
            lines.append(steps[winner].end ..< step.end)
        }
        return measure.fitted(lines.reversed())
    }

    private static func insert(_ next: Step, into steps: inout [Step], from first: Int) {
        var index = first
        while index < steps.count {
            if steps[index].dominates(next) { return }
            if next.dominates(steps[index]) {
                steps.swapAt(index, steps.count - 1)
                steps.removeLast()
            } else {
                index += 1
            }
        }
        steps.append(next)
    }
}

private struct Measure {
    let spans: [CGFloat]
    let space: OverviewArrangement.Space
    private struct Prefix {
        var span: CGFloat = 0
        var fixed: CGFloat = 0
        var groupEnd = 0
    }

    private var prefixes: [Prefix]

    init(spans: [CGFloat], space: OverviewArrangement.Space) {
        self.spans = spans
        self.space = space
        prefixes = Array(repeating: Prefix(), count: spans.count + 1)
        var start = 0
        for (index, span) in spans.enumerated() {
            prefixes[index + 1].span = prefixes[index].span + span
            if span > 0 {
                prefixes[index + 1].fixed = prefixes[index].fixed + space.occupiedPadding + space.gap
                start = index + 1
            } else {
                prefixes[index + 1].fixed = prefixes[start].fixed + space.emptyGroupLength(index + 1 - start) + space
                    .gap
            }
        }
        var end = spans.count
        for index in spans.indices.reversed() {
            if spans[index] > 0 { end = index }
            prefixes[index].groupEnd = end
        }
    }

    private func fixedLength(of line: Range<Int>) -> CGFloat {
        let end = min(prefixes[line.lowerBound].groupEnd, line.upperBound)
        let leading = end > line.lowerBound ? space.emptyGroupLength(end - line.lowerBound) + space.gap : 0
        return leading + prefixes[line.upperBound].fixed - prefixes[end].fixed - space.gap
    }

    func isOccupied(_ line: Range<Int>) -> Bool {
        prefixes[line.upperBound].span > prefixes[line.lowerBound].span
    }

    func length(of line: Range<Int>, scale: CGFloat) -> CGFloat {
        fixedLength(of: line) + (prefixes[line.upperBound].span - prefixes[line.lowerBound].span) * scale
    }

    func scale(of line: Range<Int>) -> CGFloat? {
        let available = space.length - fixedLength(of: line)
        let span = prefixes[line.upperBound].span - prefixes[line.lowerBound].span
        guard span > 0 else { return available >= 0 ? .infinity : nil }
        guard available > 0 else { return nil }
        return min(OverviewArrangement.largestScale, available / span)
    }

    func room(lines: Int, occupied: Int) -> CGFloat {
        let paddings = CGFloat(lines) * space.linePadding + CGFloat(lines - 1) * space.gap
        let empties = CGFloat(lines - occupied) * OverviewArrangement.emptyLineScale
        return (space.breadth - paddings) / space.unitBreadth - empties
    }

    func fitted(_ lines: [Range<Int>]) -> OverviewArrangement? {
        var wanted: [CGFloat] = []
        wanted.reserveCapacity(lines.count)
        for line in lines {
            guard let scale = scale(of: line) else { return nil }
            wanted.append(scale)
        }
        var occupied = wanted.filter(\.isFinite)
        let room = room(lines: lines.count, occupied: occupied.count)
        guard room > 0 else { return nil }
        occupied.sort()
        let limit = Self.sharedLimit(occupied, room: room)
        for index in wanted.indices {
            wanted[index] = wanted[index].isFinite ? min(wanted[index], limit) : OverviewArrangement.emptyLineScale
        }
        return OverviewArrangement(lines: lines, scales: wanted)
    }

    private static func sharedLimit(_ ascending: [CGFloat], room: CGFloat) -> CGFloat {
        var left = room
        for (index, scale) in ascending.enumerated() {
            let share = left / CGFloat(ascending.count - index)
            guard scale <= share else { return share }
            left -= scale
        }
        return .infinity
    }
}
