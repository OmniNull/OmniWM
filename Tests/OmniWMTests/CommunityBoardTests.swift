// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class CommunityBoardTests: XCTestCase {
    func testBlocksKeepTheirShapesWithoutOverlapping() throws {
        let spans = CommunityLook.styles.map { key, look in
            SettingsGrid.Span(columns: key == "celestial" ? 1 : look.isWide ? 3 : 2, rows: key == "celestial" ? 2 : 1)
        } + [.init(columns: 2, rows: 1), .init(), .init(columns: 2, rows: 2), .init(columns: 2, rows: 1), .init()]
        for columns in 3 ... 9 {
            let slots = SettingsGrid.slots(spans: spans, columns: columns, step: 1)
            XCTAssertEqual(slots.map(\.span), spans, "\(columns) columns")
            var taken: Set<[Int]> = []
            for slot in slots {
                XCTAssertLessThanOrEqual(slot.column + slot.span.columns, columns)
                for row in slot.rows {
                    for column in slot.column ..< slot.column + slot.span.columns {
                        XCTAssertTrue(taken.insert([row, column]).inserted, "\(columns) columns, \(slot)")
                    }
                }
            }
        }
    }

    func testPetalsAndRainFillTheirBlockAndFallWhenAsked() throws {
        let narrow = CGSize(width: 300, height: CommunityBoard.rowHeight), wide = CGSize(
            width: 520,
            height: narrow.height
        )
        for kind in [CommunityDrift.Kind.petals, .rain] {
            let view = CommunityDriftView(kind: kind)
            func layers() throws -> [CALayer] {
                try XCTUnwrap(view.layer?.sublayers)
            }
            view.show(in: narrow, pulse: 0)
            XCTAssertEqual(view.fallingCount, 0)
            XCTAssertFalse(try layers().isEmpty)
            view.show(in: narrow, pulse: 1)
            XCTAssertEqual(view.fallingCount, try layers().count)
            view.show(in: narrow, pulse: 0)
            XCTAssertEqual(view.fallingCount, 0)
            let before = try XCTUnwrap(layers().map(\.position.x).max())
            view.show(in: wide, pulse: 0)
            XCTAssertGreaterThan(try XCTUnwrap(layers().map(\.position.x).max()), before)
            XCTAssertGreaterThan(try XCTUnwrap(layers().map(\.position.x).max()), narrow.width)
        }
    }

    func testTheBoardFillsItsWidth() throws {
        let slot = SettingsGrid.Slot(row: 1, column: 0, span: .init())
        for width: CGFloat in [812, 1052, 1400, 1900] {
            let columns = CommunityBoard.columnCount(in: width)
            let last = SettingsGrid.Slot(row: 0, column: columns - 1, span: .init(columns: 1, rows: 2))
            let frame = CommunityBoard.frame(of: last, in: width)
            XCTAssertEqual(frame.maxX, width, accuracy: width.ulp)
            XCTAssertEqual(frame.height, CommunityBoard.rowHeight * 2 + CommunityBoard.spacing)
            XCTAssertEqual(
                CommunityBoard.frame(of: slot, in: width).minY,
                CommunityBoard.rowHeight + CommunityBoard.spacing
            )
            XCTAssertEqual(CommunityBoard.height(of: [last, slot]), frame.height)
        }
        XCTAssertEqual(CommunityBoard.height(of: []), 0)
    }
}
