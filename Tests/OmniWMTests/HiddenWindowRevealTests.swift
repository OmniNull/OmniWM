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

    func testClaimedDisplayBlocksTheRequestedEdgeWithoutBecomingAnOuterParkingHost() {
        let row = makeHorizontalRow()
        let size = CGSize(width: row.middle.frame.width / 2, height: row.middle.frame.height)
        let obstacle = ExternalDisplayBounds(
            appKit: row.right.frame, windowServer: row.right.frame.offsetBy(dx: 0, dy: row.right.frame.height * 2)
        )
        let parked = HiddenWindowPlacementResolver(
            monitor: row.middle, monitors: [row.left, row.middle], obstacles: [obstacle]
        ).placement(
            for: size, requestedEdge: .maximum, orthogonalOrigin: row.middle.frame.minY,
            baseReveal: baseReveal, orientation: .horizontal
        ).frame(for: size)
        XCTAssertEqual(parked.maxX, row.left.visibleFrame.minX + reveal)
        XCTAssertFalse(parked.intersects(row.middle.frame))
        XCTAssertFalse(parked.intersects(row.right.frame))
    }

    func testMiddleMonitorParksAgainstRequestedOuterEdgeWhenBothEdgesBorderDisplays() {
        let row = makeHorizontalRow()
        let size = CGSize(width: 743, height: 940)

        let placement = HiddenWindowPlacementResolver(monitor: row.middle, monitors: row.all).placement(
            for: size,
            requestedEdge: .maximum,
            orthogonalOrigin: 5,
            baseReveal: baseReveal,
            orientation: .horizontal
        )
        let frame = placement.frame(for: size)

        XCTAssertEqual(placement.resolvedEdge, .maximum)
        XCTAssertEqual(placement.origin.x, row.right.visibleFrame.maxX - reveal)
        XCTAssertEqual(placement.origin.y, 5)
        XCTAssertTrue(frame.intersection(row.left.frame).isEmpty, "\(frame)")
        XCTAssertTrue(frame.intersection(row.middle.frame).isEmpty, "\(frame)")
        XCTAssertGreaterThanOrEqual(row.right.frame.maxX - frame.minX, 1)
    }

    func testMiddleMonitorRequestedLeftParksAgainstLeftOuterEdge() {
        let row = makeHorizontalRow()
        let size = CGSize(width: 743, height: 940)

        let placement = HiddenWindowPlacementResolver(monitor: row.middle, monitors: row.all).placement(
            for: size,
            requestedEdge: .minimum,
            orthogonalOrigin: 5,
            baseReveal: baseReveal,
            orientation: .horizontal
        )
        let frame = placement.frame(for: size)

        XCTAssertEqual(placement.resolvedEdge, .minimum)
        XCTAssertEqual(placement.origin.x, row.left.visibleFrame.minX - size.width + reveal)
        XCTAssertTrue(frame.intersection(row.middle.frame).isEmpty, "\(frame)")
        XCTAssertTrue(frame.intersection(row.right.frame).isEmpty, "\(frame)")
    }

    func testMiddleMonitorPrefersNearestOuterEdge() {
        let row = makeHorizontalRow()
        let farRight = makeMonitor(displayId: 900_204, frame: CGRect(x: 3432, y: -98, width: 1920, height: 1080))
        let size = CGSize(width: 743, height: 940)

        let placement = HiddenWindowPlacementResolver(
            monitor: row.middle,
            monitors: row.all + [farRight]
        ).placement(
            for: size,
            requestedEdge: .maximum,
            orthogonalOrigin: 5,
            baseReveal: baseReveal,
            orientation: .horizontal
        )

        XCTAssertEqual(placement.resolvedEdge, .minimum)
        XCTAssertEqual(placement.origin.x, row.left.visibleFrame.minX - size.width + reveal)
    }

    func testEdgeMonitorKeepsParkingAgainstItsOwnFreeEdge() {
        let row = makeHorizontalRow()
        let size = CGSize(width: 1920, height: 1048)

        let placement = HiddenWindowPlacementResolver(monitor: row.left, monitors: row.all).placement(
            for: size,
            requestedEdge: .maximum,
            orthogonalOrigin: -98,
            baseReveal: baseReveal,
            orientation: .horizontal
        )

        XCTAssertEqual(placement.resolvedEdge, .minimum)
        XCTAssertEqual(placement.origin.x, row.left.visibleFrame.minX - size.width + reveal)
    }

    func testVerticalMiddleMonitorParksAgainstNearestOuterEdge() {
        let row = makeHorizontalRow()
        let bottom = makeMonitor(displayId: 900_205, frame: transposed(row.left.frame))
        let middle = makeMonitor(displayId: 900_206, frame: transposed(row.middle.frame))
        let top = makeMonitor(displayId: 900_207, frame: transposed(row.right.frame))
        let size = CGSize(width: 940, height: 743)

        let placement = HiddenWindowPlacementResolver(monitor: middle, monitors: [bottom, middle, top]).placement(
            for: size,
            requestedEdge: .maximum,
            orthogonalOrigin: 5,
            baseReveal: baseReveal,
            orientation: .vertical
        )
        let frame = placement.frame(for: size)

        XCTAssertEqual(placement.resolvedEdge, .maximum)
        XCTAssertEqual(placement.origin.y, top.visibleFrame.maxY - reveal)
        XCTAssertTrue(frame.intersection(bottom.frame).isEmpty, "\(frame)")
        XCTAssertTrue(frame.intersection(middle.frame).isEmpty, "\(frame)")
    }

    func testMiddleMonitorWithOutOfBandWindowParksAgainstOuterEdgeWithinBand() {
        let row = makeHorizontalRow()
        let above = makeMonitor(displayId: 900_208, frame: CGRect(x: 276, y: 982, width: 960, height: 768))
        let size = CGSize(width: 743, height: 700)

        let frame = parkedFrame(size: size, from: above.frame.minY + 40, on: row.middle, among: row.all + [above])

        XCTAssertEqual(frame.minX, row.right.visibleFrame.maxX - reveal)
        XCTAssertGreaterThanOrEqual(frame.minY, row.middle.frame.minY)
        XCTAssertLessThanOrEqual(frame.maxY, row.middle.frame.maxY)
        XCTAssertTrue(frame.intersection(row.left.frame).isEmpty, "\(frame)")
        XCTAssertTrue(frame.intersection(row.middle.frame).isEmpty, "\(frame)")
        XCTAssertTrue(frame.intersection(above.frame).isEmpty, "\(frame)")
    }

    private struct MonitorRow {
        let left: HiddenPlacementMonitorContext
        let middle: HiddenPlacementMonitorContext
        let right: HiddenPlacementMonitorContext
        var all: [HiddenPlacementMonitorContext] {
            [left, middle, right]
        }
    }

    private func makeHorizontalRow() -> MonitorRow {
        MonitorRow(
            left: makeMonitor(displayId: 900_201, frame: CGRect(x: -1920, y: -98, width: 1920, height: 1080)),
            middle: makeMonitor(displayId: 900_202, frame: CGRect(x: 0, y: 0, width: 1512, height: 982)),
            right: makeMonitor(displayId: 900_203, frame: CGRect(x: 1512, y: -98, width: 1920, height: 1080))
        )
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
