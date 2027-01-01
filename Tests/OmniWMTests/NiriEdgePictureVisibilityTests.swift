// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class NiriEdgePictureVisibilityTests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private let first = WindowToken(pid: 101, windowId: 201)
    private let second = WindowToken(pid: 101, windowId: 202)

    func testReadyNativeActiveNeverBecomesAPicture() {
        let result = layout(ready: [first], parked: [], position: display.height)
        XCTAssertNil(result.hiddenHandles[first])
        XCTAssertTrue(result.edgeHiddenFrames.isEmpty)
    }

    func testParkedActiveHoldsAfterTopClearsUntilSettled() throws {
        let position = display.height / 4
        let moving = layout(ready: [first], parked: [first], position: position)
        XCTAssertEqual(moving.hiddenHandles[first], .right)
        XCTAssertEqual(try XCTUnwrap(moving.edgeHiddenFrames[first]), CGRect(
            x: display.minX, y: position, width: display.width, height: display.height / 2
        ))
        let landed = layout(ready: [first], parked: [first], position: position, settled: true)
        XCTAssertNil(landed.hiddenHandles[first])
        XCTAssertTrue(landed.edgeHiddenFrames.isEmpty)
    }

    func testWhollyAboveStaysParkedWithoutAReadyImage() {
        let above = layout(ready: [], parked: [first], position: display.maxY)
        XCTAssertEqual(above.hiddenHandles[first], .right)
        XCTAssertTrue(above.edgeHiddenFrames.isEmpty)
        let intersecting = display.maxY - display.height / 4
        let missed = layout(ready: [], parked: [first], position: intersecting)
        XCTAssertNil(missed.hiddenHandles[first])
        let ready = layout(ready: [first], parked: [first], position: intersecting)
        XCTAssertEqual(ready.hiddenHandles[first], .right)
        XCTAssertNotNil(ready.edgeHiddenFrames[first])
    }

    func testWholeRowMustBeParkedAndReady() {
        let position = display.height / 4
        for (ready, parked): (Set<WindowToken>, Set<WindowToken>) in [
            ([first], [first, second]),
            ([first, second], [first])
        ] {
            let result = layout(ready: ready, parked: parked, position: position, tokens: [first, second])
            XCTAssertNil(result.hiddenHandles[first])
            XCTAssertNil(result.hiddenHandles[second])
        }
    }

    func testTabbedColumnNeedsAllTabsParkedButOnlySelectedImage() {
        let position = display.height / 4
        let nativeTabSwitch = layout(
            ready: [first], parked: [first], position: position, tokens: [first, second], tabbed: true
        )
        XCTAssertNil(nativeTabSwitch.hiddenHandles[first])
        let parked = layout(
            ready: [first], parked: [first, second], position: position, tokens: [first, second], tabbed: true
        )
        XCTAssertEqual(parked.hiddenHandles[first], .right)
        XCTAssertEqual(Set(parked.edgeHiddenFrames.keys), [first])
    }

    func testNonNormalAndOversizedActiveStayNative() {
        let position = display.height / 4
        let nonNormal = layout(ready: [first], parked: [first], position: position, maximized: true)
        XCTAssertNil(nonNormal.hiddenHandles[first])
        let oversized = layout(
            ready: [first], parked: [first], position: position, span: display.height + display.height / 2
        )
        XCTAssertNil(oversized.hiddenHandles[first])
    }

    func testSingleDisplayInactiveHideReadsCapabilityNotReadiness() {
        let position = display.maxY - display.height / 4
        let without = layout(ready: [], parked: [], position: position, active: false, available: false)
        XCTAssertNil(without.hiddenHandles[first])
        for ready: Set<WindowToken> in [[], [first]] {
            let capable = layout(ready: ready, parked: [], position: position, active: false)
            XCTAssertEqual(capable.hiddenHandles[first], .right)
            XCTAssertNotNil(capable.edgeHiddenFrames[first])
        }
    }

    func testAdjacentDisplayStillForcesPortraitParkingWhileACaptureIsPending() throws {
        let position = display.maxY - display.height / 4
        let above = display.offsetBy(dx: 0, dy: display.height)
        for samplesTarget in [true, false] {
            let pending = layout(
                ready: [], parked: [], position: position, active: false, adjacent: above, samplesTarget: samplesTarget
            )
            XCTAssertEqual(pending.hiddenHandles[first], AxisHideEdge.maximum.encodedHideSide)
            let picture = try XCTUnwrap(pending.edgeHiddenFrames[first])
            XCTAssertLessThan(picture.minY, display.maxY)
            XCTAssertGreaterThan(picture.maxY, above.minY)
        }
    }

    func testHorizontalParkShowsStackedWindowsAndOnlyTheActiveTab() throws {
        let neighbor = CGRect(x: display.maxX, y: display.minY, width: display.width / 3, height: display.height / 4)
        for tabbed in [false, true] {
            let result = layout(
                ready: [], parked: [], position: display.width * 0.8, tokens: [first, second], tabbed: tabbed,
                span: display.width / 2, active: false, orientation: .horizontal, adjacent: neighbor
            )
            XCTAssertEqual(result.hiddenHandles[first], .right)
            XCTAssertEqual(result.hiddenHandles[second], .right)
            XCTAssertEqual(Set(result.edgeHiddenFrames.keys), tabbed ? [first] : [first, second])
            if !tabbed {
                let firstTile = try XCTUnwrap(result.edgeHiddenFrames[first])
                let secondTile = try XCTUnwrap(result.edgeHiddenFrames[second])
                XCTAssertTrue(firstTile.intersection(secondTile).isEmpty)
                XCTAssertTrue([firstTile, secondTile].contains { $0.intersection(neighbor).isEmpty })
            }
        }
    }

    func testHorizontalTabbedPictureOfATallWindowStaysUnderTheTopBar() throws {
        let neighbor = CGRect(x: display.maxX, y: display.minY, width: display.width / 3, height: display.height / 4)
        let bar = TabBarMetrics.height
        let gap: CGFloat = 16
        let tallerThanRoomWithGaps = display.height - gap
        XCTAssertGreaterThan(tallerThanRoomWithGaps, display.height - 2 * gap)
        for edge in [TabRailPosition.left, .top] {
            let engine = NiriLayoutEngine()
            engine.renderStyle.tabIndicatorWidth = bar
            engine.renderStyle.tabIndicatorEdge = edge
            let result = layout(
                ready: [], parked: [], position: display.width * 0.8, tokens: [first, second], tabbed: true,
                span: display.width / 2, active: false, orientation: .horizontal, adjacent: neighbor,
                engine: engine, gap: gap, minimumHeight: tallerThanRoomWithGaps
            )
            let picture = try XCTUnwrap(result.edgeHiddenFrames[first], "\(edge)")
            XCTAssertEqual(picture.height, tallerThanRoomWithGaps, "\(edge)")
            switch edge {
            case .top:
                XCTAssertLessThanOrEqual(picture.maxY, display.maxY - bar, "\(edge)")
                XCTAssertEqual(picture.maxY, display.maxY - bar - gap, "\(edge)")
            case .left:
                XCTAssertEqual(picture.minY, display.minY + gap, "\(edge)")
            }
        }
    }

    func testEdgePictureOfAShrinkingTabStaysBelowTheTopBar() throws {
        let neighbor = display.offsetBy(dx: display.width, dy: 0)
        let engine = NiriLayoutEngine()
        engine.renderStyle.tabIndicatorEdge = .top
        engine.renderStyle.tabIndicatorWidth = TabBarMetrics.reservedHeight
        let span = display.width / 2
        let result = layout(
            ready: [], parked: [], position: display.width - span / 2, tokens: [first, second], tabbed: true,
            span: span, active: false, orientation: .horizontal, adjacent: neighbor,
            engine: engine, heightDelta: engine.renderStyle.tabIndicatorWidth
        )
        let picture = try XCTUnwrap(result.edgeHiddenFrames[first])
        XCTAssertEqual(picture.maxY, display.maxY - TabBarMetrics.reservedHeight)
        XCTAssertEqual(picture.minY, display.minY)
    }

    private func layout(
        ready: Set<WindowToken>,
        parked: Set<WindowToken>,
        position: CGFloat,
        settled: Bool = false,
        tokens: [WindowToken]? = nil,
        tabbed: Bool = false,
        maximized: Bool = false,
        span: CGFloat? = nil,
        active: Bool = true,
        available: Bool = true,
        orientation: Monitor.Orientation = .vertical, adjacent: CGRect? = nil, samplesTarget: Bool = true,
        engine: NiriLayoutEngine = NiriLayoutEngine(), gap: CGFloat = 0, minimumHeight: CGFloat? = nil,
        heightDelta: CGFloat = 0
    ) -> LayoutResult {
        let column = NiriContainer()
        for token in tokens ?? [first] {
            let window = NiriWindow(token: token)
            if let minimumHeight {
                window.constraints = WindowSizeConstraints(
                    minSize: CGSize(width: 1, height: minimumHeight), maxSize: .zero, isFixed: false
                )
            }
            column.appendChild(window)
        }
        if heightDelta != 0 {
            column.windowNodes.first?.animateHeightFrom(delta: heightDelta, clock: nil, animated: true)
        }
        if tabbed { column.displayMode = .tabbed }
        if maximized { column.windowNodes.first?.sizingMode = .maximized }
        let area = WorkingAreaContext(workingFrame: display, viewFrame: display, scale: 1)
        let monitor = HiddenPlacementMonitorContext(id: .init(displayId: 1), frame: display, visibleFrame: display)
        let monitors = [monitor] + (adjacent.map {
            [HiddenPlacementMonitorContext(id: .init(displayId: 2), frame: $0, visibleFrame: $0)]
        } ?? [])
        let context = NiriCalculationContext(
            geometry: NiriLayoutGeometry(
                workingArea: area, gaps: LayoutGaps(horizontal: gap, vertical: gap), orientation: orientation
            ),
            time: column.windowNodes.first?.heightAnimation?.animation.startTime ?? 0,
            hiddenPlacementMonitor: monitor, hiddenPlacementMonitors: monitors,
            edgePictures: NiriEdgePictureState(isAvailable: available, readyTokens: ready, parkedAboveTokens: parked)
        )
        let pass = NiriColumnLayoutPass(
            context: context,
            viewport: NiriLayoutViewport(
                area: area, orientation: orientation, workspaceOffset: 0,
                settledViewPosition: samplesTarget ? position : nil, revealMargin: 0
            ),
            activeIndex: active ? 0 : 1, viewPosition: 0, selectedNodeId: nil,
            isSettled: settled, tuckContentFrame: settled ? display : nil
        )
        var result = LayoutResult(frames: [:], hiddenHandles: [:])
        engine.layoutProjectedColumn(
            NiriProjectedColumn(column: column, windows: column.windowNodes, durableIndex: 0),
            prepared: NiriPreparedLayoutColumn(
                span: span ?? display.height / 2,
                renderOffset: .zero,
                position: position
            ),
            at: 0, pass: pass, result: &result
        )
        return result
    }
}
