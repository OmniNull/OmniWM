// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriViewportPrecisionTests: XCTestCase {
    private struct Fixture {
        let engine: NiriLayoutEngine
        let workspaceId: WorkspaceDescriptor.ID
        let windows: [NiriWindow]
        let workingFrame: CGRect
        let gap: CGFloat
        var state: ViewportState

        var columns: [NiriContainer] {
            engine.columns(in: workspaceId)
        }

        var context: NiriInteractionContext {
            .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gap,
                orientation: .horizontal
            )
        }

        func renderedFrames(scale: CGFloat) throws -> [CGRect] {
            let frames = engine.calculateLayout(
                state: state,
                workspaceId: workspaceId,
                monitorFrame: workingFrame,
                gaps: (gap, gap),
                scale: scale,
                orientation: .horizontal,
                isSettled: true
            )
            return try windows.map { try XCTUnwrap(frames[$0.token]) }.sorted { $0.minX < $1.minX }
        }

        mutating func focusColumn(_ index: Int, scale: CGFloat) {
            state.selectedNodeId = windows[index].id
            state.transitionToColumn(
                index, columns: columns, context: context, animate: false, centerMode: .never, scale: scale
            )
        }
    }

    private func makeFixture(width: CGFloat, gap: CGFloat, visibleCount: Int = 3, columnCount: Int = 2) -> Fixture {
        let engine = NiriLayoutEngine(visibleContainerCount: visibleCount)
        engine.defaultContainerPrimarySpan = nil
        let workspaceId = WorkspaceDescriptor.ID()
        let windows = (1 ... columnCount).map {
            engine.addWindow(token: WindowToken(pid: 615, windowId: $0), to: workspaceId, afterSelection: nil)
        }
        let workingFrame = CGRect(x: 0, y: 0, width: width, height: 900)
        var state = ViewportState(selectedNodeId: windows[0].id)
        state.jumpOffset(to: -gap)
        _ = engine.calculateLayout(
            state: state,
            workspaceId: workspaceId,
            monitorFrame: workingFrame,
            gaps: (gap, gap),
            orientation: .horizontal
        )
        return Fixture(
            engine: engine, workspaceId: workspaceId, windows: windows,
            workingFrame: workingFrame, gap: gap, state: state
        )
    }

    func testFractionalThirdsKeepBothGapsAtOneScale() throws {
        let columnCount = 3
        let fixture = makeFixture(width: 3_856, gap: 8, columnCount: columnCount)
        let pitch = (fixture.workingFrame.width - fixture.gap) / CGFloat(columnCount)
        let expectedWidths = (0 ..< columnCount).map { index in
            let start = CGFloat(index) * pitch
            return (start + pitch - fixture.gap).rounded() - start.rounded()
        }

        let frames = try fixture.renderedFrames(scale: 1)
        let gaps = zip(frames, frames.dropFirst()).map { $1.minX - $0.maxX }

        XCTAssertEqual(frames.map(\.width), expectedWidths)
        XCTAssertEqual(gaps, Array(repeating: fixture.gap, count: columnCount - 1))
        XCTAssertEqual(frames.last?.maxX, fixture.workingFrame.maxX - fixture.gap)
    }

    func testSettledRetinaColumnsUseWholePointEdgesWithoutChangingTheGaps() throws {
        let handler = NiriLayoutHandler(controller: nil)
        for (width, gap, count) in [(2544, 8, 3), (1266, 9, 2)] {
            let fixture = makeFixture(
                width: CGFloat(width), gap: CGFloat(gap), visibleCount: count, columnCount: count
            )
            let screen = fixture.workingFrame
            let monitor = LayoutMonitorSnapshot(
                monitorId: .init(displayId: 1), displayId: 1, frame: screen, visibleFrame: screen,
                workingFrame: screen, fullscreenLayoutFrame: screen, scale: 2, orientation: .horizontal
            )
            let frames = try fixture.renderedFrames(scale: 2)
            let windows = fixture.windows.map {
                LayoutWindowSnapshot(
                    token: $0.token,
                    constraints: .unconstrained,
                    hiddenState: nil,
                    layoutReason: .standard
                )
            }
            var context = NiriLayoutDiffContext(
                engine: fixture.engine, workspaceId: fixture.workspaceId,
                canRestoreHiddenWorkspaceWindows: true, reassertHidden: true
            )
            func targets(_ input: [CGRect]) -> [CGRect] {
                let diff = handler.layoutDiff(
                    windows: windows, frames: Dictionary(uniqueKeysWithValues: zip(windows.map(\.token), input)),
                    hiddenHandles: [:], context: context
                )
                XCTAssertEqual(diff.frameChanges.map(\.frame), input)
                return diff.frameChanges.map(\.applicationFrame)
            }
            XCTAssertEqual(targets(frames), frames)
            context.settledContext = (monitor, fixture.state)
            let settled = targets(frames)
            XCTAssertEqual(settled.first?.minX, fixture.gap)
            XCTAssertEqual(settled.last?.maxX, screen.maxX - fixture.gap)
            for frame in settled {
                XCTAssertEqual(frame.minX, frame.minX.rounded())
                XCTAssertEqual(frame.width, frame.width.rounded())
            }
            for (left, right) in zip(settled, settled.dropFirst()) {
                XCTAssertEqual(right.minX - left.maxX, fixture.gap)
            }
            func vertical(_ frame: CGRect) -> CGRect {
                CGRect(x: frame.minY, y: frame.minX - screen.midX, width: frame.height, height: frame.width)
            }
            let portrait = vertical(screen)
            let rotated = LayoutMonitorSnapshot(
                monitorId: monitor.monitorId, displayId: monitor.displayId, frame: portrait, visibleFrame: portrait,
                workingFrame: portrait, fullscreenLayoutFrame: portrait, scale: 2, orientation: .vertical
            )
            context.settledContext = (rotated, fixture.state)
            XCTAssertEqual(targets(frames.map(vertical)), settled.map(vertical))
        }
    }

    func testScrolledFractionalPairKeepsGapsAndFitsAtOneScale() throws {
        var fixture = makeFixture(width: 2_578, gap: 9, visibleCount: 2, columnCount: 3)
        let firstPair = try fixture.renderedFrames(scale: 1).prefix(2)

        fixture.focusColumn(1, scale: 1)
        XCTAssertEqual(try fixture.renderedFrames(scale: 1).prefix(2), firstPair)

        fixture.focusColumn(2, scale: 1)
        let secondPair = try fixture.renderedFrames(scale: 1).suffix(2)
        let leading = try XCTUnwrap(secondPair.first)
        let trailing = try XCTUnwrap(secondPair.last)
        XCTAssertEqual(leading.minX, fixture.workingFrame.minX + fixture.gap)
        XCTAssertEqual(trailing.minX - leading.maxX, fixture.gap)
        XCTAssertEqual(trailing.maxX, fixture.workingFrame.maxX - fixture.gap)
        XCTAssertEqual(leading.width, firstPair.last?.width)

        fixture.focusColumn(1, scale: 1)
        XCTAssertEqual(try fixture.renderedFrames(scale: 1).suffix(2), secondPair)
    }

    func testFractionalWorkingOriginKeepsTheGapAcrossZero() {
        let gap: CGFloat = 8.5
        let monitorFrame = CGRect(x: 0, y: 0, width: 2_561, height: 900)
        let workingFrame = monitorFrame.insetBy(dx: -gap, dy: -gap)
        let area = WorkingAreaContext(workingFrame: workingFrame, viewFrame: monitorFrame, scale: 1)
        let columnCount = 2
        let pitch = (workingFrame.width - gap) / CGFloat(columnCount)
        let span = pitch - gap

        let leading = area.canonicalContainerRect(position: 0, span: span, orientation: .horizontal)
        let trailing = area.canonicalContainerRect(position: pitch, span: span, orientation: .horizontal)
        let leadingVisible = area.visibleRenderedContainerRect(
            canonicalRect: leading, viewPosition: -gap,
            workspaceOffset: 0, renderOffset: .zero, orientation: .horizontal
        )

        XCTAssertEqual(leadingVisible.minX, monitorFrame.minX)
        XCTAssertEqual(trailing.minX - leading.maxX, pitch.rounded() - span.rounded())
    }

    func testFittedPairDoesNotCenterForFloatingOverflow() {
        for scale: CGFloat in [1, 2] {
            var fixture = makeFixture(width: 3440, gap: 8)
            let columns = fixture.columns
            let context = fixture.context
            fixture.state.transitionToColumn(
                1,
                columns: columns,
                context: context,
                animate: false,
                centerMode: .onOverflow,
                scale: scale
            )

            let viewStart = fixture.state.columnX(at: 1, columns: columns, gap: fixture.gap)
                + fixture.state.viewOffset
            XCTAssertEqual(viewStart, -fixture.gap)
            XCTAssertEqual(columns.map(\.width), [.proportion(1.0 / 3), .proportion(1.0 / 3)])
        }
    }

    func testFilledPairExpansionPreservesChosenWidthsAndFullWidthState() {
        for (width, gap): (CGFloat, CGFloat) in [(3440, 8), (1000, 6)] {
            for activeIndex in 0 ... 1 {
                var fixture = makeFixture(width: width, gap: gap)
                let columns = fixture.columns
                let originalSpans = columns.map(\.cachedWidth)
                fixture.state.activeColumnIndex = activeIndex
                fixture.state.selectedNodeId = fixture.windows[activeIndex].id
                fixture.state.jumpOffset(to: -gap - fixture.state.columnX(
                    at: activeIndex, columns: columns, gap: gap
                ))

                for scale: CGFloat in [1, 2] {
                    XCTAssertNil(NiriColumnExpansionPlan(
                        column: columns[activeIndex],
                        columns: columns,
                        state: fixture.state,
                        context: fixture.context,
                        scale: scale
                    ))
                }
                fixture.engine.expandContainerToAvailablePrimarySpan(
                    columns[activeIndex],
                    context: fixture.context,
                    state: &fixture.state
                )

                XCTAssertEqual(columns.map(\.width), [.proportion(1.0 / 3), .proportion(1.0 / 3)])
                XCTAssertEqual(columns.map(\.cachedWidth), originalSpans)
                XCTAssertEqual(columns.map(\.isFullWidth), [false, false])
                XCTAssertEqual(columns.map(\.savedWidth), [nil, nil])
            }
        }
    }

    func testOnOverflowStillCentersForOnePhysicalPixelOfOverflow() {
        for scale: CGFloat in [1, 2] {
            let fixture = makeFixture(width: 1000, gap: 0, visibleCount: 2)
            let columns = fixture.columns
            let targetWidth = 600 + 1 / scale
            for (column, width) in zip(columns, [CGFloat(400), targetWidth]) {
                column.width = .fixed(width)
                column.cachedWidth = width
            }
            let offset = fixture.state.computeVisibleOffset(
                containerIndex: 1,
                containers: columns,
                context: fixture.context,
                currentViewStart: 0,
                centerMode: .onOverflow,
                fromContainerIndex: 0,
                scale: scale
            )

            XCTAssertEqual(offset, -(1000 - targetWidth) / 2)
        }
    }

    func testExpansionStillUsesOnePhysicalPixelOfAvailableSpace() throws {
        for scale: CGFloat in [1, 2] {
            var fixture = makeFixture(width: 1000, gap: 0, visibleCount: 2)
            let columns = fixture.columns
            let pixel = 1 / scale
            for (column, width) in zip(columns, [CGFloat(400), 600 - pixel]) {
                column.width = .fixed(width)
                column.cachedWidth = width
            }
            let plan = try XCTUnwrap(NiriColumnExpansionPlan(
                column: columns[0],
                columns: columns,
                state: fixture.state,
                context: fixture.context,
                scale: scale
            ))
            XCTAssertEqual(plan.availableWidth, pixel)
            XCTAssertTrue(plan.countedNonActiveColumn)

            fixture.engine.expandContainerToAvailablePrimarySpan(
                columns[0],
                context: fixture.context,
                state: &fixture.state
            )

            XCTAssertEqual(columns[0].width, .fixed(400 + pixel))
            XCTAssertEqual(columns[0].cachedWidth, 400 + pixel)
            XCTAssertEqual(columns[1].width, .fixed(600 - pixel))
            XCTAssertEqual(columns.map(\.isFullWidth), [false, false])
        }
    }
}
