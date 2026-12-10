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
        let columnSpan: CGFloat = 510
        let gap: CGFloat = 10
        let pitch = columnSpan + gap
        let geometry = NiriViewportGeometry(gap: gap, viewportSpan: 3 * pitch - gap, orientation: .horizontal)
        let strip = columns(Array(repeating: columnSpan, count: 5))
        let startColumn = strip.count / 2
        let initialOffset = -pitch
        let initialViewStart = CGFloat(startColumn) * pitch + initialOffset
        let workspaceId = WorkspaceDescriptor.ID()
        let sampleTimestamp: TimeInterval = 1
        let flickDuration: TimeInterval = 0.015
        let flickTravel: Double = 27.5

        for centerMode in CenterFocusedColumn.allCases {
            for direction in [-1, 1] {
                let driver = AnimationDriver()
                driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: sampleTimestamp)
                driver.updateGesture(
                    in: workspaceId, delta: Double(direction) * flickTravel, timestamp: sampleTimestamp,
                    isTrackpad: true, viewportWidth: Double(geometry.viewportSpan)
                )
                let sample = try XCTUnwrap(driver.sampleGestureEnd(
                    in: workspaceId, isTrackpad: true, viewportWidth: Double(geometry.viewportSpan),
                    timestamp: sampleTimestamp + flickDuration
                ))
                var state = makeState(activeColumnIndex: startColumn, viewOffset: initialOffset)
                state.endGesture(
                    currentOffset: Double(initialOffset) + sample.relativeOffset,
                    projectedOffset: Double(initialOffset) + sample.relativeProjectedOffset,
                    columns: strip,
                    geometry: geometry,
                    motion: .disabled,
                    centerMode: centerMode
                )

                let expectedColumn = startColumn + direction
                let expectedViewStart = centerMode == .always
                    ? CGFloat(expectedColumn) * pitch - (geometry.viewportSpan - columnSpan) / 2
                    : initialViewStart + CGFloat(direction) * gap
                XCTAssertEqual(state.activeColumnIndex, expectedColumn)
                let viewStart = state.columnX(at: state.activeColumnIndex, columns: strip, gap: gap) + state.viewOffset
                XCTAssertEqual(viewStart, expectedViewStart)
            }
        }
    }

    func testCappedShortFlickKeepsTheViewportWhenTheAdjacentColumnAlreadyFits() {
        let columnSpan: CGFloat = 510
        let gap: CGFloat = 10
        let pitch = columnSpan + gap
        let strip = columns(Array(repeating: columnSpan, count: 5))
        let geometry = NiriViewportGeometry(gap: gap, viewportSpan: 3 * pitch - gap, orientation: .horizontal)
        let startColumn = strip.count / 2
        let startColumnPosition = CGFloat(startColumn) * pitch
        let shortDrag: CGFloat = 60

        for direction in [-1, 1] {
            let initialViewStart = direction > 0 ? startColumnPosition - gap : gap
            let initialOffset = initialViewStart - startColumnPosition
            var state = makeState(activeColumnIndex: startColumn, viewOffset: initialOffset)
            state.endGesture(
                currentOffset: Double(initialOffset + CGFloat(direction) * shortDrag),
                projectedOffset: Double(initialOffset + CGFloat(direction) * 2 * pitch),
                columns: strip, geometry: geometry, motion: .disabled
            )

            XCTAssertEqual(state.activeColumnIndex, startColumn + direction)
            let viewStart = state.columnX(at: state.activeColumnIndex, columns: strip, gap: gap) + state.viewOffset
            XCTAssertEqual(viewStart, initialViewStart)
        }
    }

    func testCenteredShortFlickKeepsTheAdjacentColumnSnapOffset() {
        let workingArea = CGRect(x: 80, y: 30, width: 1_000, height: 840)
        let viewFrame = CGRect(x: 0, y: 0, width: 1_200, height: 900)
        let scale: CGFloat = 2
        let geometry = NiriViewportGeometry(
            gap: 10,
            viewportSpan: workingArea.width,
            orientation: .horizontal,
            workingArea: workingArea,
            viewFrame: viewFrame,
            scale: scale
        )
        let onePixel = 1 / scale
        let normalWidth = workingArea.width - onePixel
        let sideColumnWidth = workingArea.width / 2
        let initialOffset = -sideColumnWidth / 2
        let shortDrag: CGFloat = 60
        let cases: [(mode: SizingMode, width: CGFloat, offset: CGFloat)] = [
            (.normal, normalWidth, -onePixel / 2),
            (.maximized, viewFrame.width, workingArea.minX - viewFrame.minX),
            (.fullscreen, viewFrame.width, 0)
        ]
        for (mode, width, offset) in cases {
            let strip = columns([sideColumnWidth, width, sideColumnWidth])
            let adjacentColumn = strip.index(after: strip.startIndex)
            let window = NiriWindow(token: WindowToken(pid: 1, windowId: 1))
            window.sizingMode = mode
            strip[adjacentColumn].appendChild(window)
            for projectedOffset in [sideColumnWidth + geometry.gap, viewFrame.width - shortDrag] {
                var state = makeState(viewOffset: initialOffset)
                state.endGesture(
                    currentOffset: Double(initialOffset + shortDrag),
                    projectedOffset: Double(projectedOffset),
                    columns: strip, geometry: geometry, motion: .disabled, centerMode: .always
                )

                XCTAssertEqual(state.activeColumnIndex, adjacentColumn, "\(mode), projection \(projectedOffset)")
                XCTAssertEqual(state.viewOffset, offset, "\(mode), projection \(projectedOffset)")
            }
        }
    }

    func testSnapStillCrossesMultipleColumnsAfterDraggingAcrossThem() {
        let columnSpan: CGFloat = 510
        let gap: CGFloat = 10
        let pitch = columnSpan + gap
        let strip = columns(Array(repeating: columnSpan, count: 5))
        let crossedColumns = 2
        let dragPastLastCrossing: CGFloat = 210
        let releaseProjection: CGFloat = 240
        let currentOffset = CGFloat(crossedColumns) * pitch + dragPastLastCrossing
        var state = makeState(viewOffset: -gap)
        state.endGesture(
            currentOffset: Double(currentOffset),
            projectedOffset: Double(currentOffset + releaseProjection),
            columns: strip,
            geometry: NiriViewportGeometry(gap: gap, viewportSpan: pitch, orientation: .horizontal),
            motion: .disabled
        )

        XCTAssertEqual(state.activeColumnIndex, strip.startIndex + crossedColumns + 1)
    }
}
