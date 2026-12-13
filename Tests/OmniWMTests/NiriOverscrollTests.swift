// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriOverscrollTests: XCTestCase {
    private func columns(_ spans: [CGFloat], orientation: Monitor.Orientation) -> [NiriContainer] {
        spans.map { span in
            let column = NiriContainer()
            column.cachedWidth = orientation == .horizontal ? span : 700
            column.cachedHeight = orientation == .vertical ? span : 700
            return column
        }
    }

    func testGestureLimitsKeepConfiguredStripVisibleOnBothAxes() {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for snap in [false, true] {
                for percent in [5, 25, 100] {
                    let columns = columns([100, 100, 200], orientation: orientation)
                    let geometry = NiriViewportGeometry(
                        gap: 10, viewportSpan: 300, orientation: orientation,
                        edgeOverscroll: .init(allowed: true, visibleStripPercent: percent)
                    )
                    for projected in [-10_000.0, 10_000.0] {
                        var state = ViewportState()
                        state.activeColumnIndex = projected < 0 ? 0 : columns.count - 1
                        state.endGesture(
                            currentOffset: 0, projectedOffset: projected, columns: columns, geometry: geometry,
                            motion: .disabled, snapToColumn: snap
                        )
                        let position = state.containerPosition(
                            at: state.activeColumnIndex, containers: columns, gap: 10,
                            sizeKeyPath: orientation.renderedSpanKeyPath
                        ) + state.viewOffset
                        let expected = projected < 0
                            ? CGFloat(percent) + 10 - 300
                            : 420 - CGFloat(percent) * 2 - 10
                        XCTAssertEqual(position, expected)
                        XCTAssertEqual(state.activeColumnIndex, projected < 0 ? 0 : 2)
                    }
                }
            }
        }
    }

    func testCenteringDoesNotRemoveOverscrollBoundarySnaps() {
        for centerMode in CenterFocusedColumn.allCases {
            for count in [1, 3] {
                let columns = columns(Array(repeating: 100, count: count), orientation: .horizontal)
                for projected in [-10_000.0, 10_000.0] {
                    var state = ViewportState()
                    state.activeColumnIndex = projected < 0 ? 0 : columns.count - 1
                    state.endGesture(
                        currentOffset: 0, projectedOffset: projected, columns: columns,
                        geometry: NiriViewportGeometry(
                            gap: 10, viewportSpan: 300, orientation: .horizontal,
                            edgeOverscroll: .enabled(visibleFraction: 0.05)
                        ),
                        motion: .disabled, centerMode: centerMode, alwaysCenterSingleColumn: true
                    )
                    XCTAssertEqual(state.viewOffset, projected < 0 ? -285 : 85)
                }
            }
        }
    }

    func testSnapFlickOnlyReachesDistantOverscrollBoundaryAfterDraggingAcrossColumns() {
        let columnSpan: CGFloat = 510
        let gap: CGFloat = 10
        let pitch = columnSpan + gap
        let viewportSpan = 3 * pitch - gap
        let visibleFraction: CGFloat = 0.05
        let strip = columns(Array(repeating: columnSpan, count: 5), orientation: .horizontal)
        let geometry = NiriViewportGeometry(
            gap: gap, viewportSpan: viewportSpan, orientation: .horizontal,
            edgeOverscroll: .enabled(visibleFraction: visibleFraction)
        )
        let initialColumn = strip.count / 2
        let initialColumnPosition = CGFloat(initialColumn) * pitch
        let initialOffset = -pitch
        let initialViewStart = initialColumnPosition + initialOffset
        let visibleEdge = columnSpan * visibleFraction + gap
        let contentSpan = CGFloat(strip.count) * pitch - gap
        let shortTravel: CGFloat = 60
        let cases: [(direction: Int, boundary: CGFloat)] = [
            (-1, visibleEdge - viewportSpan),
            (1, contentSpan - visibleEdge)
        ]

        for (direction, boundary) in cases {
            let directionSign = CGFloat(direction)
            let distantProjection = boundary + directionSign * pitch - initialColumnPosition
            let adjacentColumn = initialColumn + direction
            let edgeColumn = direction < 0 ? strip.startIndex : strip.index(before: strip.endIndex)
            let travelToEdge = CGFloat(abs(edgeColumn - initialColumn)) * pitch + shortTravel
            let expectations = [
                (travel: shortTravel, column: adjacentColumn, viewStart: initialViewStart + directionSign * gap),
                (travel: travelToEdge, column: edgeColumn, viewStart: boundary)
            ]
            for (travel, expectedColumn, expectedViewStart) in expectations {
                var state = ViewportState()
                state.activeColumnIndex = initialColumn
                state.viewOffset = initialOffset
                state.endGesture(
                    currentOffset: Double(initialOffset + directionSign * travel),
                    projectedOffset: Double(distantProjection),
                    columns: strip, geometry: geometry, motion: .disabled
                )

                XCTAssertEqual(state.activeColumnIndex, expectedColumn)
                let viewStart = state.columnX(at: state.activeColumnIndex, columns: strip, gap: gap) + state.viewOffset
                XCTAssertEqual(viewStart, expectedViewStart)
            }
        }
    }

    func testContinuousScrollCanRestBetweenContentAndOverscrollLimit() {
        var state = ViewportState()
        state.endGesture(
            currentOffset: 0, projectedOffset: -80,
            columns: columns([100, 100, 100], orientation: .horizontal),
            geometry: NiriViewportGeometry(
                gap: 10, viewportSpan: 150, orientation: .horizontal,
                edgeOverscroll: .enabled(visibleFraction: 0.05)
            ),
            motion: .enabled, snapToColumn: false
        )
        XCTAssertEqual(state.viewOffset, -80)
        XCTAssertEqual(state.offsetTransition.kind, .deceleration)
    }

    func testFlingBeyondOverscrollLimitSpringsToVisibleStrip() {
        var state = ViewportState()
        state.endGesture(
            currentOffset: 0, projectedOffset: -10_000,
            columns: columns([100], orientation: .horizontal),
            geometry: NiriViewportGeometry(
                gap: 10, viewportSpan: 150, orientation: .horizontal,
                edgeOverscroll: .enabled(visibleFraction: 0.25)
            ),
            motion: .enabled, snapToColumn: false
        )
        XCTAssertEqual(state.viewOffset, -115)
        XCTAssertEqual(state.offsetTransition.kind, .spring(.niriHorizontalViewMovement))
    }

    func testOversizedColumnStripIsCappedAtViewportSpan() throws {
        let bounds = try XCTUnwrap(NiriEdgeOverscroll.enabled(visibleFraction: 0.25).bounds(
            firstSpan: 2_000, lastSpan: 2_000, totalSpan: 2_000, viewportSpan: 1_000, gap: 10
        ))
        XCTAssertEqual(bounds.lowerBound, -740)
        XCTAssertEqual(bounds.upperBound, 1_740)
    }

    func testDisabledOverscrollStopsAGapBeforeTheFirstColumn() {
        let gap: CGFloat = 10
        var state = ViewportState()
        state.endGesture(
            currentOffset: 0, projectedOffset: -10_000,
            columns: columns([100, 100, 100], orientation: .horizontal),
            geometry: NiriViewportGeometry(gap: gap, viewportSpan: 150, orientation: .horizontal),
            motion: .disabled, snapToColumn: false
        )
        XCTAssertEqual(state.viewOffset, -gap)
    }

    func testExplicitFocusNavigationReleasesGestureOffset() {
        var state = ViewportState()
        state.preservesGestureOffset = true
        state.viewOffset = -130
        let columns = columns([100, 100], orientation: .horizontal)
        state.transitionToColumn(
            0, columns: columns,
            context: .init(
                workspaceId: WorkspaceDescriptor.ID(), motion: .disabled,
                workingFrame: CGRect(x: 0, y: 0, width: 150, height: 100), gaps: 10,
                orientation: .horizontal
            ),
            animate: false, centerMode: .never
        )
        XCTAssertFalse(state.preservesGestureOffset)
        XCTAssertEqual(state.viewOffset, -40)
    }
}
