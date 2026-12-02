// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class MouseWarpGeometryTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 1000, height: 1000)

    func testRightEdgeCrossingMapsToRightDirectionAndLeftEntry() {
        let crossing = MouseWarpGeometry.crossing(location: CGPoint(x: 999, y: 700), frame: frame, margin: 2)
        XCTAssertEqual(crossing?.direction, .right)
        XCTAssertEqual(crossing?.entryEdge, .left)
        XCTAssertEqual(crossing?.ratio ?? -1, 0.3)
    }

    func testLeftEdgeCrossingMapsToLeftDirectionAndRightEntry() {
        let crossing = MouseWarpGeometry.crossing(location: CGPoint(x: 1, y: 250), frame: frame, margin: 2)
        XCTAssertEqual(crossing?.direction, .left)
        XCTAssertEqual(crossing?.entryEdge, .right)
    }

    func testTopAndBottomEdgesMapToUpAndDown() {
        let top = MouseWarpGeometry.crossing(location: CGPoint(x: 400, y: 999), frame: frame, margin: 2)
        XCTAssertEqual(top?.direction, .up)
        XCTAssertEqual(top?.entryEdge, .bottom)

        let bottom = MouseWarpGeometry.crossing(location: CGPoint(x: 400, y: 1), frame: frame, margin: 2)
        XCTAssertEqual(bottom?.direction, .down)
        XCTAssertEqual(bottom?.entryEdge, .top)
    }

    func testInteriorLocationDoesNotCross() {
        XCTAssertNil(MouseWarpGeometry.crossing(location: CGPoint(x: 500, y: 500), frame: frame, margin: 2))
    }

    func testRealSizeAlignmentKeepsThePhysicalDistanceFromTheChosenAnchor() throws {
        let source = monitor(
            1,
            CGRect(x: 0, y: 0, width: 2048, height: 1024),
            physical: CGSize(width: 512, height: 256)
        )
        let target = monitor(
            2, CGRect(x: 2048, y: -512, width: 1024, height: 2048), physical: CGSize(width: 512, height: 1024)
        )
        let sourceSize = try XCTUnwrap(source.physicalSize)
        let targetSize = try XCTUnwrap(target.physicalSize)
        let scale = (sourceSize.height / source.frame.height) / (targetSize.height / target.frame.height)
        let location = CGPoint(x: source.frame.maxX - 1, y: source.frame.minY + source.frame.height * 3 / 4)
        let crossing = try XCTUnwrap(MouseWarpGeometry.crossing(location: location, frame: source.frame, margin: 2))
        let expected: [(MouseWarpAlignment, CGFloat)] = [
            (.start, target.frame.maxY - (source.frame.maxY - location.y) * scale),
            (.center, target.frame.midY + (location.y - source.frame.midY) * scale),
            (.end, target.frame.minY + (location.y - source.frame.minY) * scale),
            (.proportional, target.frame.maxY - crossing.ratio * target.frame.height)
        ]
        for (alignment, y) in expected {
            let destination = MouseWarpGeometry.destinationPoint(
                from: source, to: target, crossing: crossing, alignment: alignment, margin: 2
            )
            XCTAssertEqual(destination.y, y, "\(alignment)")
        }
    }

    func testRealSizeAlignmentUsesPointsWhenADisplayReportsNoSize() throws {
        let source = monitor(
            1,
            CGRect(x: 0, y: 0, width: 2048, height: 1024),
            physical: CGSize(width: 512, height: 256)
        )
        let target = monitor(2, CGRect(x: 2048, y: -512, width: 1024, height: 2048), physical: nil)
        let location = CGPoint(x: source.frame.maxX - 1, y: source.frame.minY + source.frame.height * 3 / 4)
        let crossing = try XCTUnwrap(MouseWarpGeometry.crossing(location: location, frame: source.frame, margin: 2))
        let destination = MouseWarpGeometry.destinationPoint(
            from: source, to: target, crossing: crossing, alignment: .start, margin: 2
        )
        XCTAssertEqual(destination.y, target.frame.maxY - (source.frame.maxY - location.y))
    }

    func testRealSizeAlignmentLinesUpLeftEdgesForAVerticalCrossing() throws {
        let source = monitor(1, CGRect(x: 0, y: 0, width: 1024, height: 512), physical: CGSize(width: 256, height: 128))
        let target = monitor(
            2, CGRect(x: -512, y: -1024, width: 2048, height: 1024), physical: CGSize(width: 1024, height: 512)
        )
        let sourceSize = try XCTUnwrap(source.physicalSize)
        let targetSize = try XCTUnwrap(target.physicalSize)
        let scale = (sourceSize.width / source.frame.width) / (targetSize.width / target.frame.width)
        let location = CGPoint(x: source.frame.minX + source.frame.width / 4, y: source.frame.minY + 1)
        let crossing = try XCTUnwrap(MouseWarpGeometry.crossing(location: location, frame: source.frame, margin: 2))
        let destination = MouseWarpGeometry.destinationPoint(
            from: source, to: target, crossing: crossing, alignment: .start, margin: 2
        )
        XCTAssertEqual(crossing.direction, .down)
        XCTAssertEqual(destination.x, target.frame.minX + (location.x - source.frame.minX) * scale)
    }

    func testProportionalPlacementPreservedOnSideBySideNeighbor() {
        let crossing = MouseWarpGeometry.crossing(location: CGPoint(x: 999, y: 700), frame: frame, margin: 2)
        let target = CGRect(x: 5000, y: 0, width: 1000, height: 1000)
        let destination = MouseWarpGeometry.destinationPoint(
            on: target,
            entryEdge: crossing?.entryEdge ?? .left,
            ratio: crossing?.ratio ?? 0,
            margin: 2
        )
        XCTAssertEqual(destination.x, 5003)
        XCTAssertEqual(destination.y, 700)
    }

    func testProportionalPlacementPreservedWhenNeighborIsPhysicallyBelow() {
        let target = CGRect(x: 0, y: -1000, width: 1000, height: 1000)
        let destination = MouseWarpGeometry.destinationPoint(on: target, entryEdge: .left, ratio: 0.3, margin: 2)
        XCTAssertEqual(destination.x, 3)
        XCTAssertEqual(destination.y, -300)
    }

    func testEndpointAndOutOfRangeRatiosStayClearOfEveryCrossingBand() {
        let target = CGRect(x: -500, y: -300, width: 1000, height: 800)
        let cases: [(MouseWarpGeometry.Edge, CGPoint, CGPoint)] = [
            (.left, CGPoint(x: -497, y: 484), CGPoint(x: -497, y: -284)),
            (.right, CGPoint(x: 497, y: 484), CGPoint(x: 497, y: -284)),
            (.top, CGPoint(x: -484, y: 497), CGPoint(x: 484, y: 497)),
            (.bottom, CGPoint(x: -484, y: -297), CGPoint(x: 484, y: -297))
        ]

        for (entryEdge, lowExpected, highExpected) in cases {
            for ratio in [CGFloat(-0.5), 0] {
                let destination = MouseWarpGeometry.destinationPoint(
                    on: target,
                    entryEdge: entryEdge,
                    ratio: ratio,
                    margin: 2
                )
                XCTAssertEqual(destination, lowExpected, "\(entryEdge) ratio \(ratio)")
                XCTAssertNil(MouseWarpGeometry.crossing(location: destination, frame: target, margin: 2))
            }
            for ratio in [CGFloat(1), 1.5] {
                let destination = MouseWarpGeometry.destinationPoint(
                    on: target,
                    entryEdge: entryEdge,
                    ratio: ratio,
                    margin: 2
                )
                XCTAssertEqual(destination, highExpected, "\(entryEdge) ratio \(ratio)")
                XCTAssertNil(MouseWarpGeometry.crossing(location: destination, frame: target, margin: 2))
            }
        }
    }

    func testIssue541DestinationIsCornerSafeAndDoesNotRearm() {
        let target = CGRect(x: 3360, y: 1418, width: 1080, height: 1920)
        let destination = MouseWarpGeometry.destinationPoint(
            on: target,
            entryEdge: .right,
            ratio: 1,
            margin: 1
        )

        XCTAssertEqual(destination, CGPoint(x: 4438, y: 1434))
        XCTAssertTrue(target.contains(destination))
        XCTAssertNil(MouseWarpGeometry.crossing(location: destination, frame: target, margin: 1))
    }

    func testTinyNegativeOriginFramesUseMidpointOnTheTangentAxis() {
        let target = CGRect(x: -20, y: -10, width: 20, height: 20)

        XCTAssertEqual(
            MouseWarpGeometry.destinationPoint(on: target, entryEdge: .left, ratio: 0, margin: 1),
            CGPoint(x: -18, y: 0)
        )
        XCTAssertEqual(
            MouseWarpGeometry.destinationPoint(on: target, entryEdge: .top, ratio: 0, margin: 1),
            CGPoint(x: -10, y: 8)
        )
    }

    func testZeroSizedFramesUseMidpointOnBothAxes() {
        let target = CGRect(x: -40, y: -30, width: 0, height: 0)

        for entryEdge in [
            MouseWarpGeometry.Edge.left,
            .right,
            .top,
            .bottom
        ] {
            for ratio in [CGFloat(-1), 0, 1, 2] {
                XCTAssertEqual(
                    MouseWarpGeometry.destinationPoint(
                        on: target,
                        entryEdge: entryEdge,
                        ratio: ratio,
                        margin: 1
                    ),
                    target.origin
                )
            }
        }
    }

    func testNegativeMarginKeepsEntryAxisInsideFrame() {
        let destination = MouseWarpGeometry.destinationPoint(
            on: frame,
            entryEdge: .left,
            ratio: 0.5,
            margin: -10
        )

        XCTAssertEqual(destination, CGPoint(x: 1, y: 500))
    }

    private func monitor(_ id: CGDirectDisplayID, _ frame: CGRect, physical: CGSize?) -> Monitor {
        Monitor(
            id: .init(displayId: id),
            displayId: id,
            frame: frame,
            visibleFrame: frame,
            hasNotch: false,
            physicalSize: physical,
            name: "Display \(id)"
        )
    }
}
