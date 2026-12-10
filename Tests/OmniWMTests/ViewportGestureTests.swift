// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class ViewportGestureTests: XCTestCase {
    private func columns(_ widths: [CGFloat]) -> [NiriContainer] {
        widths.map { width in
            let column = NiriContainer()
            column.cachedWidth = width
            return column
        }
    }

    private func portraitColumns(_ heights: [CGFloat]) -> [NiriContainer] {
        heights.map { height in
            let column = NiriContainer()
            column.cachedWidth = 700
            column.cachedHeight = height
            return column
        }
    }

    private func restingOffsetAGapPastTheEnd(widths: [CGFloat], gap: CGFloat, viewportSpan: CGFloat) -> CGFloat {
        let contentSpan = widths.reduce(0, +) + gap * CGFloat(widths.count - 1)
        let lastColumnStart = contentSpan - widths[widths.count - 1]
        return contentSpan + gap - viewportSpan - lastColumnStart
    }

    private func makeState(activeColumnIndex: Int = 0, viewOffset: CGFloat = 0) -> ViewportState {
        var state = ViewportState()
        state.activeColumnIndex = activeColumnIndex
        state.viewOffset = viewOffset
        return state
    }

    func testMomentumWithoutVelocityStaysAtCurrentColumn() {
        var state = makeState()
        state.endGesture(
            currentOffset: 0,
            projectedOffset: 0,
            columns: columns([100, 100, 100]),
            geometry: NiriViewportGeometry(
                gap: 10,
                viewportSpan: 150,
                orientation: .horizontal
            ),
            motion: .enabled,
            snapToColumn: false
        )

        XCTAssertEqual(state.activeColumnIndex, 0)
        XCTAssertEqual(state.viewOffset, 0)
        XCTAssertEqual(state.offsetTransition.kind, .deceleration)
    }

    func testMomentumFlingRestsAtProjectedOffsetWithoutSnapping() {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            var state = makeState()
            state.endGesture(
                currentOffset: 20,
                projectedOffset: 65,
                columns: orientation == .horizontal ? columns([100, 100, 100]) : portraitColumns([100, 100, 100]),
                geometry: NiriViewportGeometry(
                    gap: 10,
                    viewportSpan: 150,
                    orientation: orientation
                ),
                motion: .enabled,
                snapToColumn: false
            )

            XCTAssertEqual(state.activeColumnIndex, 1)
            XCTAssertEqual(state.viewOffset, -45)
            XCTAssertEqual(state.offsetTransition.rebaseDelta, -110)
            XCTAssertEqual(state.offsetTransition.kind, .deceleration)

            let viewStart = 110 + state.viewOffset
            XCTAssertEqual(viewStart, 65)
        }
    }

    func testMomentumSpringsBackToAGapPastTheContentEdge() {
        let widths: [CGFloat] = [100, 100, 100]
        let gap: CGFloat = 10
        let viewportSpan: CGFloat = 150
        var state = makeState()
        state.endGesture(
            currentOffset: 30,
            projectedOffset: 500,
            columns: columns(widths),
            geometry: NiriViewportGeometry(
                gap: gap,
                viewportSpan: viewportSpan,
                orientation: .horizontal
            ),
            motion: .enabled,
            snapToColumn: false
        )

        XCTAssertEqual(state.activeColumnIndex, widths.count - 1)
        XCTAssertEqual(
            state.viewOffset,
            restingOffsetAGapPastTheEnd(widths: widths, gap: gap, viewportSpan: viewportSpan)
        )
        XCTAssertEqual(state.offsetTransition.kind, .spring(.niriHorizontalViewMovement))
    }

    func testAFlingPastTheEndRestsAGapBeyondTheLastColumn() {
        var state = makeState()
        state.endGesture(
            currentOffset: 30,
            projectedOffset: 500,
            columns: columns([100, 100, 100]),
            geometry: NiriViewportGeometry(gap: 10, viewportSpan: 150, orientation: .horizontal),
            motion: .disabled,
            snapToColumn: false
        )

        let viewStart = 220 + state.viewOffset
        XCTAssertEqual(state.activeColumnIndex, 2)
        XCTAssertEqual(viewStart, 180)
    }

    func testWithAllowOverscrollOnAFlingPastTheEndRestsAtTheOverscrollBoundInsteadOfTheGap() {
        var state = makeState()
        state.endGesture(
            currentOffset: 30,
            projectedOffset: 500,
            columns: columns([100, 100, 100]),
            geometry: NiriViewportGeometry(
                gap: 10,
                viewportSpan: 150,
                orientation: .horizontal,
                edgeOverscroll: .enabled(visibleFraction: 0.5)
            ),
            motion: .disabled,
            snapToColumn: false
        )

        XCTAssertEqual(state.activeColumnIndex, 2)
        XCTAssertEqual(220 + state.viewOffset, 260)
    }

    func testAFlingPastTheStartRestsAGapBeforeTheFirstColumn() {
        var state = makeState(activeColumnIndex: 1, viewOffset: 0)
        state.endGesture(
            currentOffset: -30,
            projectedOffset: -500,
            columns: columns([100, 100, 100]),
            geometry: NiriViewportGeometry(gap: 10, viewportSpan: 150, orientation: .horizontal),
            motion: .disabled,
            snapToColumn: false
        )

        XCTAssertEqual(state.activeColumnIndex, 0)
        XCTAssertEqual(state.viewOffset, -10)
    }

    func testDisabledAnimationsJumpToClampedLandingWithoutDeceleration() {
        let widths: [CGFloat] = [100, 100, 100]
        let gap: CGFloat = 10
        let viewportSpan: CGFloat = 150
        var state = makeState()
        state.endGesture(
            currentOffset: 30,
            projectedOffset: 500,
            columns: columns(widths),
            geometry: NiriViewportGeometry(
                gap: gap,
                viewportSpan: viewportSpan,
                orientation: .horizontal
            ),
            motion: .disabled,
            snapToColumn: false
        )

        XCTAssertEqual(state.activeColumnIndex, widths.count - 1)
        XCTAssertEqual(
            state.viewOffset,
            restingOffsetAGapPastTheEnd(widths: widths, gap: gap, viewportSpan: viewportSpan)
        )
        XCTAssertEqual(state.offsetTransition.kind, .jump)
    }

    func testPortraitSnapUsesContainerHeights() {
        var state = makeState()
        state.endGesture(
            currentOffset: 0,
            projectedOffset: 65,
            columns: portraitColumns([100, 100, 100]),
            geometry: NiriViewportGeometry(
                gap: 10,
                viewportSpan: 150,
                orientation: .vertical
            ),
            motion: .disabled
        )

        XCTAssertEqual(state.activeColumnIndex, 1)
        XCTAssertEqual(state.viewOffset, -40)
        XCTAssertEqual(state.offsetTransition.kind, .jump)
    }

    func testShortSnapFlickDoesNotSkipTheNextColumn() throws {
        let geometry = NiriViewportGeometry(gap: 10, viewportSpan: 1550, orientation: .horizontal)
        let workspaceId = WorkspaceDescriptor.ID()
        for centerMode in CenterFocusedColumn.allCases {
            for direction in [-1.0, 1.0] {
                let driver = AnimationDriver()
                driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: 1)
                driver.updateGesture(
                    in: workspaceId, delta: direction * 27.5, timestamp: 1,
                    isTrackpad: true, viewportWidth: Double(geometry.viewportSpan)
                )
                let sample = try XCTUnwrap(driver.sampleGestureEnd(
                    in: workspaceId, isTrackpad: true, viewportWidth: Double(geometry.viewportSpan), timestamp: 1.015
                ))
                var state = makeState(activeColumnIndex: 2, viewOffset: -520)
                state.endGesture(
                    currentOffset: -520 + sample.relativeOffset,
                    projectedOffset: -520 + sample.relativeProjectedOffset,
                    columns: columns([510, 510, 510, 510, 510]),
                    geometry: geometry,
                    motion: .disabled,
                    centerMode: centerMode
                )

                let expectedIndex = 2 + Int(direction)
                let expectedViewStart = 520 + direction * (centerMode == .always ? 520 : 10)
                XCTAssertEqual(state.activeColumnIndex, expectedIndex)
                XCTAssertEqual(Double(state.viewOffset) + Double(state.activeColumnIndex) * 520, expectedViewStart)
            }
        }
    }

    func testCappedShortFlickKeepsTheViewportWhenTheAdjacentColumnAlreadyFits() {
        let strip = columns([510, 510, 510, 510, 510])
        let geometry = NiriViewportGeometry(gap: 10, viewportSpan: 1550, orientation: .horizontal)
        let cases: [(initialOffset: CGFloat, drag: Double, projectedOffset: Double, target: Int)] = [
            (-10, 60, 1_000, 3),
            (-1_030, -60, -2_040, 1)
        ]
        for (initialOffset, drag, projectedOffset, target) in cases {
            var state = makeState(activeColumnIndex: 2, viewOffset: initialOffset)
            state.endGesture(
                currentOffset: Double(initialOffset) + drag, projectedOffset: projectedOffset,
                columns: strip, geometry: geometry, motion: .disabled
            )

            XCTAssertEqual(state.activeColumnIndex, target)
            let viewStart = state.columnX(at: state.activeColumnIndex, columns: strip, gap: 10) + state.viewOffset
            XCTAssertEqual(viewStart, 1_040 + initialOffset)
        }
    }

    func testCenteredShortFlickKeepsTheAdjacentColumnSnapOffset() {
        let geometry = NiriViewportGeometry(
            gap: 10,
            viewportSpan: 1_000,
            orientation: .horizontal,
            workingArea: CGRect(x: 80, y: 30, width: 1_000, height: 840),
            viewFrame: CGRect(x: 0, y: 0, width: 1_200, height: 900),
            scale: 2
        )
        let cases: [(mode: SizingMode, width: CGFloat, offset: CGFloat)] = [
            (.normal, 999.5, -0.25),
            (.maximized, 1_200, 80),
            (.fullscreen, 1_200, 0)
        ]
        for (mode, width, offset) in cases {
            let strip = columns([500, width, 500])
            let window = NiriWindow(token: WindowToken(pid: 1, windowId: 1))
            window.sizingMode = mode
            strip[1].appendChild(window)
            for projectedOffset in [510.0, 1_140] {
                var state = makeState(viewOffset: -250)
                state.endGesture(
                    currentOffset: -190, projectedOffset: projectedOffset, columns: strip,
                    geometry: geometry, motion: .disabled, centerMode: .always
                )

                XCTAssertEqual(state.activeColumnIndex, 1, "\(mode), projection \(projectedOffset)")
                XCTAssertEqual(state.viewOffset, offset, "\(mode), projection \(projectedOffset)")
            }
        }
    }

    func testSnapStillCrossesMultipleColumnsAfterDraggingAcrossThem() {
        var state = makeState(viewOffset: -10)
        state.endGesture(
            currentOffset: 1250,
            projectedOffset: 1490,
            columns: columns([510, 510, 510, 510, 510]),
            geometry: NiriViewportGeometry(gap: 10, viewportSpan: 520, orientation: .horizontal),
            motion: .disabled
        )

        XCTAssertEqual(state.activeColumnIndex, 3)
    }
}
