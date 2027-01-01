// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsGridTests: XCTestCase {
    private static let spans = [
        SettingsPin.Size.wide, .small, .icon, .icon, .icon, .mini, .large, .small, .icon, .wide, .mini, .small
    ].map(\.span)

    private func width(_ blocks: Int) -> CGFloat {
        CGFloat(blocks) * SettingsGrid.narrowestColumn + CGFloat(blocks - 1) * SettingsGrid.spacing
    }

    func testBlocksFillTheBoardInOrderWithoutOverlapping() {
        for columns in stride(from: 2, through: 8, by: 2) {
            let slots = SettingsGrid.slots(spans: Self.spans, columns: columns)
            XCTAssertEqual(slots.map(\.span.rows), Self.spans.map(\.rows))
            XCTAssertEqual(slots.map(\.span.columns), Self.spans.map { min($0.columns, columns) })
            var taken: Set<[Int]> = []
            for (index, slot) in slots.enumerated() {
                XCTAssertLessThanOrEqual(slot.column + slot.span.columns, columns)
                if slot.span.columns > 1 { XCTAssertTrue(slot.column.isMultiple(of: SettingsGrid.blockColumns)) }
                for row in slot.row ..< slot.row + slot.span.rows {
                    for column in slot.column ..< slot.column + slot.span.columns {
                        XCTAssertTrue(taken.insert([row, column]).inserted, "\(index) in \(columns)")
                    }
                }
            }
        }
        let sizes = [SettingsPin.Size.icon, .small, .icon, .icon]
        let slots = SettingsGrid.slots(spans: sizes.map(\.span), columns: 2)
        XCTAssertEqual(slots.map(\.row), [0, 1, 0, 3])
        XCTAssertEqual(slots.map(\.column), [0, 0, 1, 0])
    }

    func testColumnsNeverGetNarrowerThanABlock() {
        func blocks(in width: CGFloat) -> Int {
            SettingsGrid.columnCount(in: width) / SettingsGrid.blockColumns
        }
        XCTAssertEqual(blocks(in: 0), 2)
        for count in 2 ... 4 {
            XCTAssertEqual(blocks(in: width(count)), count)
            XCTAssertEqual(blocks(in: width(count + 1) - 1), count)
            let size = SettingsGrid.size(of: SettingsPin.Size.mini.span, in: width(count), rowHeight: 1)
            XCTAssertEqual(size.width, SettingsGrid.narrowestColumn)
        }
        XCTAssertEqual(blocks(in: width(9)), 4)
    }

    func testABlockLandsWhereItIsDropped() {
        let rowHeight = SettingsPinnedView.rowHeight
        for blocks in 2 ... 4 {
            let width = width(blocks)
            let columns = SettingsGrid.columnCount(in: width)
            for item in Self.spans.indices {
                let others = Self.spans.indices.filter { $0 != item }
                func frame(at position: Int) -> CGRect {
                    var order = others
                    order.insert(item, at: position)
                    let slots = SettingsGrid.slots(spans: order.map { Self.spans[$0] }, columns: columns)
                    return SettingsGrid.frame(of: slots[position], in: width, rowHeight: rowHeight)
                }
                let targets = SettingsGrid.DropTargets(
                    for: item, spans: Self.spans, in: width, rowHeight: rowHeight
                )
                for position in 0 ... others.count {
                    let target = frame(at: position)
                    let center = CGPoint(x: target.midX, y: target.midY)
                    XCTAssertEqual(targets.position(at: center, from: position, home: nil), position)
                    XCTAssertEqual(
                        targets.position(at: center, from: others.count - position, home: position),
                        position
                    )
                    let found = targets.position(at: center, from: others.count - position, home: nil)
                    XCTAssertEqual(frame(at: found), target, "\(item) to \(position) in \(columns)")
                }
            }
        }
    }
}
