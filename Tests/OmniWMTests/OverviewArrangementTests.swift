// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class OverviewArrangementTests: XCTestCase {
    private let metrics = OverviewMetrics(displaySize: CGSize(width: 2_560, height: 1_440))
    private var space: OverviewArrangement.Space {
        metrics.space(
            in: metrics.area(in: CGRect(x: 0, y: 0, width: 2_560, height: 1_440), topInset: 0),
            orientation: .horizontal, unitBreadth: 1_440
        )
    }

    func testEveryWorkspaceFitsInItsNumberOrder() {
        for spans in Self.samples {
            let arrangement = OverviewArrangement.fitting(spans, in: space)

            XCTAssertEqual(arrangement.lines.flatMap(Array.init), Array(spans.indices))
            XCTAssertEqual(arrangement.scales.count, arrangement.lines.count)
            XCTAssertLessThanOrEqual(breadth(of: arrangement), space.breadth + rounding)
            for (line, scale) in zip(arrangement.lines, arrangement.scales) {
                XCTAssertLessThanOrEqual(length(of: line, scale: scale, spans: spans), space.length + rounding)
            }
        }
    }

    func testNoOtherLinesWouldShowTheWindowsLarger() throws {
        for spans in Self.samples where spans.count <= 9 {
            let chosen = value(OverviewArrangement.fitting(spans, in: space), spans: spans)
            for pattern in 0 ..< 1 << (spans.count - 1) {
                let starts = Set([0] + (1 ..< spans.count).filter { pattern & 1 << ($0 - 1) != 0 })
                let other = OverviewArrangement.fitting(spans, in: space, keeping: starts, whileOpen: true)
                guard breadth(of: other) <= space.breadth, zip(other.lines, other.scales).allSatisfy({
                    length(of: $0, scale: $1, spans: spans) <= space.length
                }) else { continue }
                XCTAssertGreaterThanOrEqual(chosen, value(other, spans: spans) - rounding, "\(spans)")
            }
        }
    }

    func testAWorkspaceWithManyWindowsGetsItsOwnLineWhenAllOthersAreEmpty() {
        let spans: [CGFloat] = [9_000, 0, 0, 0, 0, 0, 0]
        let arrangement = OverviewArrangement.fitting(spans, in: space)

        XCTAssertEqual(arrangement.lines, [0 ..< 1, 1 ..< spans.count])
        XCTAssertEqual(
            length(of: 0 ..< 1, scale: arrangement.scales[0], spans: spans),
            space.length,
            accuracy: rounding
        )
    }

    func testEmptyWorkspacesNextToEachOtherShareColumns() {
        for count in 1 ... 9 {
            let columns = (count + space.emptyRows - 1) / space.emptyRows
            XCTAssertEqual(space.emptyColumns(count), columns)
            XCTAssertEqual(
                space.emptyGroupLength(count), CGFloat(columns) * (space.emptyLength + space.gap) - space.gap,
                accuracy: rounding
            )
        }
    }

    func testLinesStayWhileZoomingAndSearching() {
        let before = OverviewArrangement.fitting([2_560, 2_560, 2_560, 2_560], in: space)
        for spans: [CGFloat] in [[12_000, 2_560, 2_560, 2_560], [0, 0, 0, 2_560], [2_560, 9_000, 9_000, 9_000]] {
            let kept = OverviewArrangement.fitting(spans, in: space, keeping: before.starts, whileOpen: true)
            XCTAssertEqual(kept.lines, before.lines)
        }
    }

    func testLinesStayBetweenOpeningsUntilTheSmallestPictureLosesAFifth() throws {
        let spans: [CGFloat] = [5_000, 2_560, 2_560, 7_000]
        let best = OverviewArrangement.fitting(spans, in: space)
        let smallest = try XCTUnwrap(best.scales.min())
        for pattern in 0 ..< 1 << (spans.count - 1) {
            let starts = Set([0] + (1 ..< spans.count).filter { pattern & 1 << ($0 - 1) != 0 })
            let known = OverviewArrangement.fitting(spans, in: space, keeping: starts, whileOpen: true)
            let reopened = OverviewArrangement.fitting(spans, in: space, keeping: starts)
            let stays = try XCTUnwrap(known.scales.min()) >= smallest * OverviewArrangement.keptShareOfBest
            XCTAssertEqual(reopened.lines, stays ? known.lines : best.lines)
        }
    }

    func testOneWindowAloneIsNotDrawnLargerThanTheLargestScale() {
        let arrangement = OverviewArrangement.fitting([2_560], in: space)

        XCTAssertEqual(arrangement.scales, [OverviewArrangement.largestScale])
    }

    func testEmptyWorkspacesTakeAThinLineInsteadOfAWholeOne() throws {
        let arrangement = OverviewArrangement.fitting([2_560, 0], in: space, keeping: [0, 1], whileOpen: true)

        XCTAssertEqual(arrangement.lines, [0 ..< 1, 1 ..< 2])
        XCTAssertEqual(arrangement.scales.last, OverviewArrangement.emptyLineScale)
        XCTAssertEqual(arrangement.scales.first, OverviewArrangement.largestScale)
    }

    func testMoreWorkspacesThanFitKeepTheirSmallestReadableScale() {
        let arrangement = OverviewArrangement.fitting(Array(repeating: 40_000, count: 60), in: space)

        XCTAssertEqual(arrangement.lines.flatMap(Array.init), Array(0 ..< 60))
        XCTAssertTrue(arrangement.scales.allSatisfy { $0 == space.smallestScale })
        XCTAssertGreaterThan(breadth(of: arrangement), space.breadth)
    }

    func testNothingToArrange() {
        XCTAssertEqual(OverviewArrangement.fitting([], in: space), OverviewArrangement(lines: [], scales: []))
    }

    private static let samples: [[CGFloat]] = {
        var generator = SeededGenerator(state: 35)
        let windowCounts = [16, 6, 8, 5, 0]
        let real = windowCounts.map { CGFloat($0) * 800 }
        return [
            real,
            [2_560, 2_560, 0],
            [0, 2_560, 5_120, 2_560, 3_840, 0, 0],
            [2_560],
            [0],
            [0, 0, 0],
            Array(repeating: 2_560, count: 9)
        ] + (0 ..< 60).map { _ in
            (0 ..< Int.random(in: 1 ... 12, using: &generator)).map { _ in
                Bool.random(using: &generator) ? 2_560 : CGFloat(Int.random(in: 0 ... 9, using: &generator)) * 1_280
            }
        }
    }()

    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ state >> 31
        }
    }

    private var rounding: CGFloat {
        .rounding(operations: 64, at: space.length)
    }

    private func length(of line: Range<Int>, scale: CGFloat, spans: [CGFloat]) -> CGFloat {
        let occupied = spans[line].filter { $0 > 0 }.map { $0 * scale + space.occupiedPadding }
        let empties = spans[line].split { $0 > 0 }.map { space.emptyGroupLength($0.count) }
        return (occupied + empties).reduce(-space.gap) { $0 + space.gap + $1 }
    }

    private func breadth(of arrangement: OverviewArrangement) -> CGFloat {
        arrangement.scales.reduce(-space.gap) { $0 + space.gap + space.linePadding + $1 * space.unitBreadth }
    }

    private func value(_ arrangement: OverviewArrangement, spans: [CGFloat]) -> CGFloat {
        let scales = zip(arrangement.lines, arrangement.scales).filter { line, _ in spans[line].contains { $0 > 0 } }
            .map(\.1)
        return (scales.min() ?? 0)
            + scales.reduce(0, +) / CGFloat(max(1, scales.count)) * OverviewArrangement.meanWeight
    }
}
