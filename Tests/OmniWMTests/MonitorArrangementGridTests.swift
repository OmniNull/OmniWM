// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class MonitorArrangementGridTests: XCTestCase {
    func testNearestCellRoundTripsCellFrameCenters() {
        let canvas = CGSize(width: 400, height: 300)
        let spacing: CGFloat = 8
        let fit = MonitorArrangementGeometry.gridFit(columns: 3, rows: 2, in: canvas, padding: 12, spacing: spacing)
        for column in 0 ..< 3 {
            for row in 0 ..< 2 {
                let frame = MonitorArrangementGeometry.cellFrame(column: column, row: row, fit: fit, spacing: spacing)
                let center = CGPoint(x: frame.midX, y: frame.midY)
                let nearest = MonitorArrangementGeometry.nearestCell(toPoint: center, fit: fit, spacing: spacing)
                XCTAssertEqual(nearest.column, column)
                XCTAssertEqual(nearest.row, row)
            }
        }
    }

    func testGridFitProducesSquareCellsWithinCanvas() {
        let canvas = CGSize(width: 400, height: 300)
        let fit = MonitorArrangementGeometry.gridFit(columns: 2, rows: 2, in: canvas, padding: 10, spacing: 6)
        XCTAssertEqual(fit.cellSize.width, fit.cellSize.height)
        XCTAssertGreaterThan(fit.cellSize.width, 0)
        let last = MonitorArrangementGeometry.cellFrame(column: 1, row: 1, fit: fit, spacing: 6)
        XCTAssertLessThanOrEqual(last.maxX, canvas.width - 10)
        XCTAssertLessThanOrEqual(last.maxY, canvas.height - 10)
    }

    func testRoutingTilesShareAPhysicalScaleAcrossRotationAndPixelDensities() {
        let panel = CGSize(width: 600, height: 337.5)
        let landscape = CGSize(width: 1920, height: 1080)
        let portrait = CGSize(width: 1080, height: 1920)
        let sizes = [
            MonitorArrangementGeometry.displaySizeInMillimeters(reported: panel, logical: landscape),
            MonitorArrangementGeometry.displaySizeInMillimeters(reported: panel, logical: portrait),
            MonitorArrangementGeometry.displaySizeInMillimeters(
                reported: CGSize(width: 300, height: 168.75), logical: landscape
            )
        ]
        XCTAssertEqual(MonitorArrangementGeometry.routingTileSizes(for: sizes, cellSide: 120), [
            CGSize(width: 120, height: 67.5), CGSize(width: 67.5, height: 120), CGSize(width: 60, height: 33.75)
        ])
        let upright = CGSize(width: panel.height, height: panel.width)
        XCTAssertEqual(
            MonitorArrangementGeometry.displaySizeInMillimeters(reported: upright, logical: portrait),
            upright
        )
    }

    func testMissingPhysicalSizeFallsBackToLogicalDimensionsAt72DPI() {
        let size = MonitorArrangementGeometry.displaySizeInMillimeters(
            reported: .zero, logical: CGSize(width: 720, height: 360)
        )
        XCTAssertEqual(size.width, 254, accuracy: 0.001)
        XCTAssertEqual(size.height, 127, accuracy: 0.001)
    }

    func testNearestCellHandlesDegenerateFit() {
        let fit = MonitorArrangementGeometry.gridFit(columns: 1, rows: 1, in: .zero, padding: 0, spacing: 0)
        let nearest = MonitorArrangementGeometry.nearestCell(toPoint: .zero, fit: fit, spacing: 0)
        XCTAssertEqual(nearest.column, 0)
        XCTAssertEqual(nearest.row, 0)
    }
}
