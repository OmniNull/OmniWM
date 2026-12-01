// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

final class HiddenWindowRevealTests: XCTestCase {
    private let monitor = HiddenPlacementMonitorContext(
        id: Monitor.ID(displayId: 900_100),
        frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
        visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1130)
    )
    private let baseReveal: CGFloat = 1
    private var reveal: CGFloat {
        HiddenWindowPlacementResolver.effectiveReveal(baseReveal: baseReveal)
    }

    func testEffectiveRevealIsOnePointOrZero() {
        XCTAssertEqual(HiddenWindowPlacementResolver.effectiveReveal(baseReveal: 1.0), 1.0)
        XCTAssertEqual(HiddenWindowPlacementResolver.effectiveReveal(baseReveal: 0), 0)
    }

    func testHiddenWindowKeepsAtLeastOnePointOnScreen() {
        let size = CGSize(width: 230, height: 408)
        let origin = HiddenWindowPlacementResolver(
            monitor: monitor,
            monitors: [monitor]
        ).placement(
            for: size,
            requestedEdge: .minimum,
            orthogonalOrigin: 268,
            baseReveal: 1.0,
            orientation: .horizontal
        ).origin

        let onScreenWidth = (origin.x + size.width) - monitor.visibleFrame.minX
        XCTAssertGreaterThanOrEqual(onScreenWidth, 1.0)
        XCTAssertEqual(origin.x.rounded(), origin.x)
    }

    func testTransientPlacementKeepsAtLeastOnePointOnScreen() {
        let size = CGSize(width: 893, height: 1130)
        let placement = HiddenWindowPlacementResolver(
            monitor: monitor,
            monitors: [monitor]
        ).placement(
            for: size,
            requestedEdge: .minimum,
            orthogonalOrigin: 0,
            baseReveal: 1.0,
            orientation: .horizontal
        )

        let onScreenWidth = (placement.origin.x + size.width) - monitor.visibleFrame.minX
        XCTAssertGreaterThanOrEqual(onScreenWidth, 1.0)
    }

    func testMaximumEdgeKeepsAtLeastOnePointOnScreen() {
        let size = CGSize(width: 893, height: 1130)
        let placement = HiddenWindowPlacementResolver(
            monitor: monitor,
            monitors: [monitor]
        ).placement(
            for: size,
            requestedEdge: .maximum,
            orthogonalOrigin: 0,
            baseReveal: 1.0,
            orientation: .horizontal
        )

        let onScreenWidth = monitor.visibleFrame.maxX - placement.origin.x
        XCTAssertGreaterThanOrEqual(onScreenWidth, 1.0)
    }

    func testWindowTallerThanItsDisplayIsNotParkedOnTheDisplayBelow() {
        let laptop = makeMonitor(displayId: 900_101, frame: CGRect(x: 0, y: 0, width: 1710, height: 1112))
        let below = makeMonitor(displayId: 900_102, frame: CGRect(x: -1069, y: 1112, width: 3840, height: 2160))
        let size = CGSize(width: 1916, height: below.frame.height - 88)

        let frame = parkedFrame(size: size, from: below.frame.minY + 58, on: laptop, among: [laptop, below])

        XCTAssertTrue(frame.intersection(below.frame).isEmpty, "\(frame)")
        XCTAssertEqual(frame.minX, laptop.visibleFrame.maxX - reveal)
    }

    func testWindowTallerThanItsDisplayIsNotParkedOnTheDisplayAbove() {
        let above = makeMonitor(displayId: 900_103, frame: CGRect(x: -1069, y: 0, width: 3840, height: 2160))
        let laptop = makeMonitor(
            displayId: 900_104,
            frame: CGRect(x: 0, y: above.frame.maxY, width: 1710, height: 1112)
        )
        let size = CGSize(width: 1916, height: above.frame.height - 88)

        let frame = parkedFrame(size: size, from: above.frame.minY + 58, on: laptop, among: [above, laptop])

        XCTAssertTrue(frame.intersection(above.frame).isEmpty, "\(frame)")
        XCTAssertEqual(frame.minX, laptop.visibleFrame.maxX - reveal)
    }

    func testWindowFromAnotherDisplayIsParkedWithinItsOwnDisplaysBand() {
        let laptop = makeMonitor(displayId: 900_105, frame: CGRect(x: 0, y: 0, width: 1710, height: 1112))
        let below = makeMonitor(displayId: 900_106, frame: CGRect(x: -1069, y: 1112, width: 3840, height: 2160))
        let size = CGSize(width: 843, height: 1000)

        let frame = parkedFrame(size: size, from: below.frame.minY + 58, on: laptop, among: [laptop, below])

        XCTAssertTrue(frame.intersection(below.frame).isEmpty, "\(frame)")
        XCTAssertGreaterThanOrEqual(frame.minY, laptop.frame.minY)
        XCTAssertEqual(frame.maxY, laptop.frame.maxY)
    }

    func testVerticalParkingKeepsAWindowFromAnotherDisplayWithinItsOwnDisplaysBand() {
        let laptop = makeMonitor(
            displayId: 900_112,
            frame: transposed(CGRect(x: 0, y: 0, width: 1710, height: 1112))
        )
        let beside = makeMonitor(
            displayId: 900_113,
            frame: transposed(CGRect(x: -1069, y: 1112, width: 3840, height: 2160))
        )
        let size = CGSize(width: 1000, height: 843)

        let frame = parkedFrame(
            size: size,
            from: beside.frame.minX + 58,
            on: laptop,
            among: [laptop, beside],
            orientation: .vertical
        )

        XCTAssertTrue(frame.intersection(beside.frame).isEmpty, "\(frame)")
        XCTAssertGreaterThanOrEqual(frame.minX, laptop.frame.minX)
        XCTAssertEqual(frame.maxX, laptop.frame.maxX)
        XCTAssertEqual(frame.minY, laptop.visibleFrame.maxY - reveal)
    }

    func testWindowCarryingAnotherDisplaysPositionStillTouchesItsOwnDisplay() {
        let laptop = makeMonitor(displayId: 900_107, frame: CGRect(x: 0, y: 0, width: 1710, height: 1112))
        let below = makeMonitor(displayId: 900_108, frame: CGRect(x: -1069, y: 1112, width: 3840, height: 2160))
        let size = CGSize(width: 843, height: 1000)

        let frame = parkedFrame(
            size: size,
            from: laptop.frame.minY + 66,
            on: below,
            among: [laptop, below],
            edge: .minimum
        )

        XCTAssertFalse(frame.intersection(below.frame).isEmpty, "\(frame)")
        XCTAssertTrue(frame.intersection(laptop.frame).isEmpty, "\(frame)")
        XCTAssertEqual(frame.maxX, below.visibleFrame.minX + reveal)
    }

    func testFittingWindowTriesItsOwnDisplaysTopWhenTheClampedPositionOverlaps() {
        let own = makeMonitor(displayId: 900_109, frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        let lowerNeighbours = CGRect(x: -1000, y: own.frame.midY, width: 1000, height: 1000)
        let left = makeMonitor(displayId: 900_110, frame: lowerNeighbours)
        let right = makeMonitor(displayId: 900_111, frame: lowerNeighbours.offsetBy(dx: 2 * own.frame.width, dy: 0))
        let size = CGSize(width: 200, height: own.frame.height - left.frame.minY - 100)

        let frame = parkedFrame(size: size, from: right.frame.minY + 600, on: own, among: [own, left, right])

        XCTAssertTrue(frame.intersection(left.frame).isEmpty, "\(frame)")
        XCTAssertTrue(frame.intersection(right.frame).isEmpty, "\(frame)")
        XCTAssertFalse(frame.intersection(own.frame).isEmpty, "\(frame)")
    }

    private func makeMonitor(displayId: UInt32, frame: CGRect) -> HiddenPlacementMonitorContext {
        HiddenPlacementMonitorContext(id: Monitor.ID(displayId: displayId), frame: frame, visibleFrame: frame)
    }

    private func transposed(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minY, y: rect.minX, width: rect.height, height: rect.width)
    }

    private func parkedFrame(
        size: CGSize,
        from orthogonalOrigin: CGFloat,
        on monitor: HiddenPlacementMonitorContext,
        among monitors: [HiddenPlacementMonitorContext],
        edge: AxisHideEdge = .maximum,
        orientation: Monitor.Orientation = .horizontal
    ) -> CGRect {
        HiddenWindowPlacementResolver(monitor: monitor, monitors: monitors).placement(
            for: size,
            requestedEdge: edge,
            orthogonalOrigin: orthogonalOrigin,
            baseReveal: baseReveal,
            orientation: orientation
        ).frame(for: size)
    }
}
