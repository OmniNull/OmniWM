// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class NiriAlignColumnTests: XCTestCase {
    private struct Fixture {
        let engine: NiriLayoutEngine
        let workspaceId: WorkspaceDescriptor.ID
        let frame: CGRect
        let gap: CGFloat
        let orientation: Monitor.Orientation
        let tokens: [WindowToken]
        var state: ViewportState

        var context: NiriInteractionContext {
            context(motion: .disabled)
        }

        var columns: [NiriContainer] {
            engine.columns(in: workspaceId)
        }

        var primaryStart: CGFloat {
            orientation == .horizontal ? frame.minX : frame.minY
        }

        var primaryEnd: CGFloat {
            orientation == .horizontal ? frame.maxX : frame.maxY
        }

        var pixel: CGFloat {
            1 / max(engine.displayScale(in: workspaceId), 1)
        }

        func context(motion: MotionSnapshot) -> NiriInteractionContext {
            .init(workspaceId: workspaceId, motion: motion, workingFrame: frame, gaps: gap, orientation: orientation)
        }

        func window(_ index: Int) -> NiriWindow {
            engine.findNode(for: tokens[index], in: workspaceId)!
        }

        func resolvedSpan(_ index: Int) -> CGFloat {
            columns[index][keyPath: orientation.settledSpanKeyPath]
        }

        func span(of index: Int) -> ClosedRange<CGFloat> {
            let sizeKeyPath = orientation.settledSpanKeyPath
            let position: (Int) -> CGFloat = {
                state.containerPosition(at: $0, containers: columns, gap: gap, sizeKeyPath: sizeKeyPath)
            }
            let start = primaryStart + position(index) - position(state.activeColumnIndex) - state.viewOffset
            return start ... start + resolvedSpan(index)
        }

        func isFullyVisible(_ index: Int) -> Bool {
            let span = span(of: index)
            return span.lowerBound >= primaryStart - pixel && span.upperBound <= primaryEnd + pixel
        }

        func renderedRects() -> [WindowToken: CGRect] {
            engine.calculateLayout(
                state: state, workspaceId: workspaceId, monitorFrame: frame,
                gaps: (horizontal: gap, vertical: gap), orientation: orientation
            )
        }

        @discardableResult
        mutating func align(_ alignment: ColumnAlignment, motion: MotionSnapshot = .disabled) -> Bool {
            engine.alignColumn(alignment, context: context(motion: motion), state: &state)
        }

        mutating func focus(_ index: Int, from previous: Int) {
            state.selectedNodeId = window(index).id
            engine.ensureSelectionVisible(
                node: window(index), context: context, state: &state, fromContainerIndex: previous
            )
        }

        mutating func relayout() {
            if let selectedId = state.selectedNodeId, let node = engine.findNode(by: selectedId, in: workspaceId) {
                engine.ensureSelectionVisible(node: node, context: context, state: &state)
            }
            _ = engine.correctViewportAfterColumnRemoval(context: context, state: &state, preservesCenteredView: true)
        }
    }

    private struct Layout {
        var widths: [CGFloat]
        var active = 0
        var centering = CenterFocusedColumn.never
        var alwaysCenterSingleColumn = false
        var keepsStripEndsOnScreen = false
        var singleWindowFit = SingleWindowFit.fullScreen
        var edgePeekShare: CGFloat?
        var orientation = Monitor.Orientation.horizontal
        var frame = CGRect(x: 0, y: 0, width: 1_500, height: 900)
        var monitorFrame: CGRect?
        var gap: CGFloat = 12
    }

    private func makeFixture(_ layout: Layout) -> Fixture {
        let engine = NiriLayoutEngine()
        engine.centerFocusedColumn = layout.centering
        engine.alwaysCenterSingleColumn = layout.alwaysCenterSingleColumn
        engine.policies.keepsStripEndsOnScreen = layout.keepsStripEndsOnScreen
        engine.singleWindowFit = layout.singleWindowFit
        engine.edgePeekShare = layout.edgePeekShare
        let workspaceId = WorkspaceDescriptor.ID()
        let monitorFrame = layout.monitorFrame ?? layout.frame
        let monitor = Monitor(
            id: Monitor.ID(displayId: 96), displayId: 96, frame: monitorFrame, visibleFrame: layout.frame,
            hasNotch: false, name: "Align column"
        )
        engine.syncWorkspaceAssignments(
            [(workspaceId: workspaceId, monitor: monitor)],
            orientations: [monitor.id: layout.orientation]
        )
        let tokens = layout.widths.indices.map { WindowToken(pid: 961, windowId: $0 + 1) }
        var previous: NiriWindow?
        for token in tokens {
            previous = engine.addWindow(token: token, to: workspaceId, afterSelection: previous?.id)
        }
        for (column, width) in zip(engine.columns(in: workspaceId), layout.widths) {
            if layout.orientation == .horizontal {
                column.width = .proportion(width)
            } else {
                column.height = .proportion(width)
            }
            column.invalidateCachedPrimarySpan(orientation: layout.orientation)
        }
        engine.resolvePrimaryContainerSpans(
            in: workspaceId, workingFrame: layout.frame, gaps: layout.gap, orientation: layout.orientation
        )
        var state = ViewportState()
        if tokens.indices.contains(layout.active) {
            state.selectedNodeId = engine.findNode(for: tokens[layout.active], in: workspaceId)?.id
            state.activeColumnIndex = layout.active
        }
        var fixture = Fixture(
            engine: engine, workspaceId: workspaceId, frame: layout.frame, gap: layout.gap,
            orientation: layout.orientation, tokens: tokens, state: state
        )
        fixture.relayout()
        return fixture
    }

    func testAlignPutsAMiddleColumnOneGapFromTheChosenEdgeAndRelayoutKeepsItThere() {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for centering in [CenterFocusedColumn.never, .onOverflow] {
                for width: CGFloat in [0.33, 0.5, 0.75] {
                    for alignment in [ColumnAlignment.left, .right] {
                        var fixture = makeFixture(Layout(
                            widths: Array(repeating: width, count: 8), active: 3, centering: centering,
                            alwaysCenterSingleColumn: true, orientation: orientation,
                            frame: orientation == .horizontal
                                ? CGRect(x: 0, y: 0, width: 1_500, height: 900)
                                : CGRect(x: 0, y: 0, width: 900, height: 1_500)
                        ))
                        let selection = fixture.state.selectedNodeId
                        let label = "\(orientation) \(centering) \(width) \(alignment)"

                        XCTAssertTrue(fixture.align(alignment), label)
                        fixture.relayout()

                        let span = fixture.span(of: 3)
                        if alignment == .left {
                            XCTAssertEqual(
                                span.lowerBound,
                                fixture.primaryStart + fixture.gap,
                                accuracy: fixture.pixel,
                                label
                            )
                        } else {
                            XCTAssertEqual(
                                span.upperBound,
                                fixture.primaryEnd - fixture.gap,
                                accuracy: fixture.pixel,
                                label
                            )
                        }
                        XCTAssertEqual(fixture.state.selectedNodeId, selection, label)
                        XCTAssertEqual(fixture.state.activeColumnIndex, 3, label)
                    }
                }
            }
        }
    }

    func testTheHorizontalSpanMatchesTheEngineScreenSpan() throws {
        var fixture = makeFixture(Layout(widths: Array(repeating: 0.5, count: 6), active: 3))
        fixture.align(.left)

        let column = try XCTUnwrap(fixture.engine.findColumn(containing: fixture.window(3), in: fixture.workspaceId))
        let screenSpan = try XCTUnwrap(
            fixture.engine.columnScreenSpan(column, context: fixture.context, state: fixture.state)
        )
        XCTAssertEqual(screenSpan.lowerBound, fixture.span(of: 3).lowerBound, accuracy: fixture.pixel)
        XCTAssertEqual(screenSpan.upperBound, fixture.span(of: 3).upperBound, accuracy: fixture.pixel)
    }

    func testAlignLeftOnTheFirstColumnKeepsItsNeighbourBesideItAcrossFocusMoves() {
        var fixture = makeFixture(Layout(
            widths: [0.4, 0.5, 0.5, 0.5], centering: .onOverflow, alwaysCenterSingleColumn: true
        ))

        XCTAssertTrue(fixture.align(.left))
        fixture.relayout()
        let first = fixture.span(of: 0)
        XCTAssertEqual(first.lowerBound, fixture.primaryStart + fixture.gap, accuracy: fixture.pixel)
        XCTAssertTrue(fixture.isFullyVisible(0) && fixture.isFullyVisible(1))

        for (target, source) in [(1, 0), (0, 1)] {
            fixture.focus(target, from: source)
            fixture.relayout()
            XCTAssertTrue(fixture.isFullyVisible(0) && fixture.isFullyVisible(1), "focus \(target)")
            XCTAssertEqual(fixture.span(of: 0).lowerBound, first.lowerBound, accuracy: fixture.pixel, "focus \(target)")
            XCTAssertEqual(fixture.span(of: 0).upperBound, first.upperBound, accuracy: fixture.pixel, "focus \(target)")
        }
    }

    func testAlignRightOnTheSecondColumnKeepsThePairVisibleAcrossFocusMoves() {
        var fixture = makeFixture(Layout(
            widths: [0.4, 0.5, 0.5, 0.5], active: 1, centering: .onOverflow, alwaysCenterSingleColumn: true
        ))

        XCTAssertTrue(fixture.align(.right))
        fixture.relayout()
        XCTAssertTrue(fixture.isFullyVisible(0) && fixture.isFullyVisible(1))

        for (target, source) in [(0, 1), (1, 0)] {
            fixture.focus(target, from: source)
            fixture.relayout()
            XCTAssertTrue(fixture.isFullyVisible(0) && fixture.isFullyVisible(1), "focus \(target)")
        }
    }

    func testAlignRightOnAnInteriorColumnKeepsThePreviousColumnOnItsLeft() {
        var fixture = makeFixture(Layout(
            widths: [0.5, 0.4, 0.5, 0.5], active: 2, centering: .onOverflow, alwaysCenterSingleColumn: true
        ))

        XCTAssertTrue(fixture.align(.right))
        fixture.relayout()
        let aligned = fixture.span(of: 2)
        XCTAssertEqual(aligned.upperBound, fixture.primaryEnd - fixture.gap, accuracy: fixture.pixel)
        XCTAssertTrue(fixture.isFullyVisible(1) && fixture.isFullyVisible(2))

        for (target, source) in [(1, 2), (2, 1)] {
            fixture.focus(target, from: source)
            fixture.relayout()
            XCTAssertTrue(fixture.isFullyVisible(1) && fixture.isFullyVisible(2), "focus \(target)")
            XCTAssertEqual(
                fixture.span(of: 2).upperBound,
                aligned.upperBound,
                accuracy: fixture.pixel,
                "focus \(target)"
            )
        }
    }

    func testThePairIsVisibleAgainAfterATripToAThirdColumn() {
        var fixture = makeFixture(Layout(
            widths: [0.4, 0.5, 0.5, 0.5], centering: .onOverflow, alwaysCenterSingleColumn: true
        ))
        let pairFits = fixture.resolvedSpan(0) + fixture.resolvedSpan(1) + fixture.gap * 3
            <= fixture.primaryEnd - fixture.primaryStart
        XCTAssertTrue(pairFits)
        fixture.align(.left)
        fixture.relayout()

        for (target, source) in [(1, 0), (2, 1), (1, 2), (0, 1)] {
            fixture.focus(target, from: source)
            fixture.relayout()
        }

        XCTAssertEqual(fixture.isFullyVisible(0) && fixture.isFullyVisible(1), pairFits)
    }

    func testCenterColumnThenAFocusMoveMatchesTheSameMoveWithoutTheCommand() {
        let layout = Layout(widths: [0.3, 0.3, 0.3], active: 1, centering: .always, alwaysCenterSingleColumn: false)
        var fixture = makeFixture(layout)
        var reference = makeFixture(layout)

        XCTAssertTrue(fixture.align(.center))
        let span = fixture.span(of: layout.active)
        XCTAssertEqual(span.lowerBound + span.upperBound, fixture.primaryStart + fixture.primaryEnd)

        fixture.focus(2, from: 1)
        reference.focus(2, from: 1)
        XCTAssertEqual(fixture.state.viewOffset, reference.state.viewOffset)
        XCTAssertEqual(fixture.state.activeColumnIndex, reference.state.activeColumnIndex)
    }

    func testAtAStripEndTheClampRestoresTheSettledSpan() {
        for keepsStripEndsOnScreen in [false, true] {
            for centering in [CenterFocusedColumn.never, .onOverflow] {
                for (index, alignment) in [(0, ColumnAlignment.right), (3, .left)] {
                    let layout = Layout(
                        widths: [0.4, 0.4, 0.4, 0.4], active: index, centering: centering,
                        alwaysCenterSingleColumn: true, keepsStripEndsOnScreen: keepsStripEndsOnScreen
                    )
                    var fixture = makeFixture(layout)
                    let label = "\(keepsStripEndsOnScreen) \(centering) \(index) \(alignment)"

                    XCTAssertTrue(fixture.align(alignment), label)
                    fixture.relayout()

                    let span = fixture.span(of: index)
                    if index == layout.widths.startIndex {
                        XCTAssertEqual(
                            span.lowerBound,
                            fixture.primaryStart + fixture.gap,
                            accuracy: fixture.pixel,
                            label
                        )
                    } else {
                        XCTAssertEqual(
                            span.upperBound,
                            fixture.primaryEnd - fixture.gap,
                            accuracy: fixture.pixel,
                            label
                        )
                    }
                }
            }
        }
    }

    func testAtAStripEndTheEdgeThatFacesTheStripIsKept() {
        for keepsStripEndsOnScreen in [false, true] {
            for (index, alignment) in [(0, ColumnAlignment.left), (3, .right)] {
                var fixture = makeFixture(Layout(
                    widths: [0.5, 0.5, 0.5, 0.5], active: index, centering: .never,
                    alwaysCenterSingleColumn: true, keepsStripEndsOnScreen: keepsStripEndsOnScreen
                ))

                XCTAssertTrue(fixture.align(alignment))
                fixture.relayout()

                let span = fixture.span(of: index)
                if alignment == .left {
                    XCTAssertEqual(span.lowerBound, fixture.primaryStart + fixture.gap, accuracy: fixture.pixel)
                } else {
                    XCTAssertEqual(span.upperBound, fixture.primaryEnd - fixture.gap, accuracy: fixture.pixel)
                }
            }
        }
    }

    func testAligningUnderAlwaysUsesTheExistingSpringInBothOrientations() {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for alignment in [ColumnAlignment.left, .right] {
                let layout = Layout(
                    widths: Array(repeating: 0.5, count: 6), active: 3, centering: .always, orientation: orientation
                )
                var fixture = makeFixture(layout)

                XCTAssertTrue(fixture.align(alignment, motion: .enabled))

                XCTAssertEqual(fixture.state.offsetTransition.kind, .spring(.niriHorizontalViewMovement))
                let span = fixture.span(of: layout.active)
                if alignment == .left {
                    XCTAssertEqual(span.lowerBound, fixture.primaryStart + fixture.gap, accuracy: fixture.pixel)
                } else {
                    XCTAssertEqual(span.upperBound, fixture.primaryEnd - fixture.gap, accuracy: fixture.pixel)
                }
            }
        }
    }

    func testEdgeAlignmentLeavesTheConfiguredPeekAndCenterUsesTheWorkingFrame() {
        let peekShare: CGFloat = 0.08
        let layout = Layout(
            widths: Array(repeating: 0.4, count: 6), active: 3, edgePeekShare: peekShare,
            frame: CGRect(x: 140, y: 60, width: 1_500, height: 900),
            monitorFrame: CGRect(x: 100, y: 0, width: 1_600, height: 1_000)
        )
        var fixture = makeFixture(layout)
        let display = layout.monitorFrame ?? layout.frame
        let peek = (display.width * peekShare).rounded()
        let leading = max(layout.frame.minX, display.minX + peek) + layout.gap
        let trailing = min(layout.frame.maxX, display.maxX - peek) - layout.gap

        XCTAssertTrue(fixture.align(.left))
        XCTAssertEqual(fixture.span(of: layout.active).lowerBound, leading, accuracy: fixture.pixel)
        XCTAssertTrue(fixture.align(.right))
        XCTAssertEqual(fixture.span(of: layout.active).upperBound, trailing, accuracy: fixture.pixel)
        XCTAssertTrue(fixture.align(.center))
        let span = fixture.span(of: layout.active)
        XCTAssertEqual((span.lowerBound + span.upperBound) / 2, layout.frame.midX, accuracy: fixture.pixel)
    }

    func testAStripThatFitsAndIsCentredAsABlockIsLeftWhereItWas() {
        for centering in CenterFocusedColumn.allCases {
            for alignment in [ColumnAlignment.left, .right] {
                var fixture = makeFixture(Layout(
                    widths: [0.3, 0.3], centering: centering, alwaysCenterSingleColumn: true
                ))
                let stateBefore = fixture.state
                let rectsBefore = fixture.renderedRects()

                XCTAssertFalse(fixture.align(alignment))
                XCTAssertEqual(fixture.state, stateBefore)
                fixture.relayout()

                XCTAssertEqual(fixture.renderedRects(), rectsBefore)
            }
        }
    }

    func testAnOversizedOrFullscreenColumnKeepsTheLeadingFitFallback() {
        for mode in [SizingMode.normal, .fullscreen] {
            for alignment in ColumnAlignment.allCases {
                var fixture = makeFixture(Layout(
                    widths: [0.5, 0.5, 0.5], active: 1
                ))
                let active = fixture.state.activeColumnIndex
                if mode == .normal {
                    fixture.columns[active].width = .fixed(fixture.context.primarySpan + fixture.gap)
                    fixture.columns[active].invalidateCachedPrimarySpan(orientation: fixture.orientation)
                } else {
                    fixture.window(active).sizingMode = mode
                }
                XCTAssertTrue(fixture.align(alignment))
                let span = fixture.span(of: active)
                XCTAssertEqual(span.lowerBound, fixture.primaryStart, accuracy: fixture.pixel)
                if mode == .normal { XCTAssertGreaterThan(span.upperBound, fixture.primaryEnd) }
            }
        }
    }

    func testAlignmentIsMeasuredFromAWorkingFrameThatDoesNotStartAtTheDisplayOrigin() throws {
        for gap: CGFloat in [12, 0] {
            for alignment in [ColumnAlignment.left, .right] {
                var fixture = makeFixture(Layout(
                    widths: Array(repeating: 0.5, count: 6), active: 3, centering: .never,
                    alwaysCenterSingleColumn: true,
                    frame: CGRect(x: 140, y: 60, width: 1_500, height: 900),
                    monitorFrame: CGRect(x: 100, y: 0, width: 1_600, height: 1_000),
                    gap: gap
                ))

                XCTAssertTrue(fixture.align(alignment))
                fixture.relayout()

                let rect = try XCTUnwrap(fixture.renderedRects()[fixture.tokens[3]])
                if alignment == .left {
                    XCTAssertEqual(rect.minX, fixture.frame.minX + gap, accuracy: fixture.pixel, "gap \(gap)")
                } else {
                    XCTAssertEqual(rect.maxX, fixture.frame.maxX - gap, accuracy: fixture.pixel, "gap \(gap)")
                }
            }
        }
    }

    func testAlignWithoutColumnsOrWithALoneWindowDoesNothing() {
        for widths: [CGFloat] in [[], [0.5]] {
            for alwaysCenterSingleColumn in [false, true] {
                for alignment in [ColumnAlignment.left, .right] {
                    var fixture = makeFixture(Layout(
                        widths: widths, centering: .never, alwaysCenterSingleColumn: alwaysCenterSingleColumn
                    ))
                    let before = fixture.state
                    XCTAssertFalse(fixture.align(alignment))
                    XCTAssertEqual(fixture.state, before)
                }
            }
        }
    }

    func testALoneColumnUsingItsContainerSpanCanAlignToEitherEdge() {
        let layout = Layout(widths: [0.5], singleWindowFit: SingleWindowFit(mode: .containerPrimarySpan))
        var fixture = makeFixture(layout)

        XCTAssertTrue(fixture.align(.left))
        fixture.relayout()
        XCTAssertEqual(
            fixture.span(of: layout.active).lowerBound,
            fixture.primaryStart + fixture.gap,
            accuracy: fixture.pixel
        )

        XCTAssertTrue(fixture.align(.right))
        fixture.relayout()
        XCTAssertEqual(
            fixture.span(of: layout.active).upperBound,
            fixture.primaryEnd - fixture.gap,
            accuracy: fixture.pixel
        )
    }
}

@MainActor
final class NiriAlignColumnRelayoutTests: XCTestCase {
    private let edges = [ColumnAlignment.left, .right]

    private func makeFixture(
        center: CenterFocusedColumn, windowCount: Int = 5, layout: LayoutType = .niri
    ) throws -> NiriWorkspaceScrollFixture {
        let fixture = try NiriWorkspaceScrollFixture(center: center, windowCount: windowCount, layout: layout)
        fixture.controller.settings.niri.alwaysCenterSingleColumn = true
        fixture.controller.updateNiriConfig(alwaysCenterSingleColumn: true)
        if layout == .niri { _ = try fixture.reconcile() }
        return fixture
    }

    private func perform(_ action: FocusNavigationAction, in fixture: NiriWorkspaceScrollFixture) {
        XCTAssertEqual(fixture.controller.commandHandler.performCommand(.focusNavigation(action)), .executed)
    }

    private func context(of fixture: NiriWorkspaceScrollFixture) -> NiriInteractionContext {
        .init(
            workspaceId: fixture.workspace, motion: .disabled,
            workingFrame: fixture.controller.niriWorkingFrame(for: fixture.monitor),
            gaps: fixture.controller.innerGap(for: fixture.monitor), orientation: fixture.monitor.autoOrientation
        )
    }

    private func expectedOffset(_ alignment: ColumnAlignment, in fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        let context = context(of: fixture)
        let columns = fixture.engine.columns(in: fixture.workspace)
        let span = columns[fixture.state.activeColumnIndex][keyPath: context.orientation.settledSpanKeyPath]
        let slack = context.primarySpan - span
        return switch alignment {
        case .left: -context.gaps
        case .center: -slack / 2
        case .right: context.gaps - slack
        }
    }

    func testTheAlignedPositionSurvivesRelayoutsWithoutChangingCenterMode() throws {
        for center in CenterFocusedColumn.allCases {
            for alignment in edges {
                let fixture = try makeFixture(center: center, windowCount: 7)
                defer { fixture.stop() }
                let before = fixture.state
                let aligned = expectedOffset(alignment, in: fixture)
                let pixel = 1 / max(fixture.engine.displayScale(in: fixture.workspace), 1)

                perform(.alignColumn(alignment), in: fixture)
                _ = try fixture.reconcile()
                _ = try fixture.reconcile()

                XCTAssertEqual(fixture.state.viewOffset, aligned, accuracy: pixel, "\(center) \(alignment)")
                XCTAssertEqual(fixture.state.activeColumnIndex, before.activeColumnIndex)
                XCTAssertEqual(fixture.state.selectedNodeId, before.selectedNodeId)
                XCTAssertEqual(fixture.controller.settings.niri.centerFocusedColumn, center)
                XCTAssertEqual(fixture.engine.centerFocusedColumn, center)
            }
        }
    }

    func testFocusNavigationAfterAnEdgeAlignmentUsesTheConfiguredCenterMode() throws {
        let fixture = try makeFixture(center: .always)
        defer { fixture.stop() }
        let active = fixture.state.activeColumnIndex
        let pixel = 1 / max(fixture.engine.displayScale(in: fixture.workspace), 1)

        perform(.alignColumn(.left), in: fixture)
        _ = try fixture.reconcile()
        XCTAssertEqual(fixture.state.viewOffset, expectedOffset(.left, in: fixture), accuracy: pixel)

        for action in [FocusNavigationAction.upOrRight, .downOrLeft] {
            perform(action, in: fixture)
            _ = try fixture.reconcile()
            XCTAssertEqual(fixture.state.viewOffset, expectedOffset(.center, in: fixture), accuracy: pixel, "\(action)")
        }
        XCTAssertEqual(fixture.state.activeColumnIndex, active)
    }

    func testSwitchingToOnOverflowKeepsTheAlignedPairVisibleUntilAlwaysReturns() throws {
        let fixture = try makeFixture(center: .always)
        defer { fixture.stop() }
        let handler = fixture.controller.commandHandler
        let active = fixture.state.activeColumnIndex
        let context = context(of: fixture)
        let pixel = 1 / max(fixture.engine.displayScale(in: fixture.workspace), 1)
        func pairIsVisible() -> Bool {
            let strip = fixture.engine.liveColumnStrip(context: context, state: fixture.state)
            return strip[active].minX >= context.primaryOrigin - pixel
                && strip[active + 1].maxX <= context.primaryEnd + pixel
        }

        XCTAssertFalse(pairIsVisible())
        XCTAssertEqual(handler.performCommand(.sizing(.setCenterFocusedColumn(.onOverflow))), .executed)
        perform(.alignColumn(.left), in: fixture)
        _ = try fixture.reconcile()
        let aligned = expectedOffset(.left, in: fixture)
        XCTAssertEqual(fixture.state.viewOffset, aligned, accuracy: pixel)
        XCTAssertTrue(pairIsVisible())
        for (action, index) in [(FocusNavigationAction.upOrRight, active + 1), (.downOrLeft, active)] {
            perform(action, in: fixture)
            _ = try fixture.reconcile()
            XCTAssertEqual(fixture.state.activeColumnIndex, index)
            XCTAssertTrue(pairIsVisible())
        }
        XCTAssertEqual(fixture.state.viewOffset, aligned, accuracy: pixel)
        XCTAssertEqual(handler.performCommand(.sizing(.setCenterFocusedColumn(.always))), .executed)
        _ = try fixture.reconcile()
        XCTAssertEqual(fixture.state.viewOffset, expectedOffset(.center, in: fixture), accuracy: pixel)
    }

    func testModeChangeClearsAnEdgeAlignmentMadeUnderAlways() throws {
        let fixture = try makeFixture(center: .always)
        defer { fixture.stop() }
        perform(.alignColumn(.left), in: fixture)
        _ = try fixture.reconcile()
        XCTAssertNotNil(fixture.state.explicitAlignment)
        for mode in [CenterFocusedColumn.onOverflow, .always] {
            XCTAssertEqual(fixture.controller.setCenterFocusedColumn(mode), .executed)
            _ = try fixture.reconcile()
            XCTAssertNil(fixture.state.explicitAlignment)
        }
        let pixel = 1 / max(fixture.engine.displayScale(in: fixture.workspace), 1)
        XCTAssertEqual(fixture.state.viewOffset, expectedOffset(.center, in: fixture), accuracy: pixel)
    }

    func testCenterModeRespectsDisplayOverridesAndSkipsHistoryAndRepeatedWork() throws {
        let fixture = try makeFixture(center: .never)
        defer { fixture.stop() }
        let controller = fixture.controller
        let niri = controller.settings.niri
        let override = MonitorNiriSettings(monitorName: fixture.monitor.name, centerFocusedColumn: .always)
        niri.update(override, for: fixture.monitor)
        controller.updateMonitorNiriSettings()
        let command = HotkeyCommand.sizing(.setCenterFocusedColumn(.onOverflow))
        XCTAssertNil(CommandHandler.layoutChangeCoverage(of: command))
        XCTAssertEqual(controller.commandHandler.performCommand(command), .executed)
        XCTAssertEqual(niri.centerFocusedColumn, .onOverflow)
        XCTAssertEqual(fixture.engine.centerFocusedColumn, .onOverflow)
        XCTAssertEqual(fixture.engine.effectiveSettings(in: fixture.workspace).centerFocusedColumn, .always)

        let refresh = controller.layoutRefreshController
        refresh.layoutState.pendingRefresh = nil
        niri.onChange = { XCTFail("Repeated mode attempted to save settings") }
        XCTAssertEqual(controller.commandHandler.performCommand(command), .noChange)
        XCTAssertNil(refresh.layoutState.pendingRefresh)
    }

    func testCenterModeFromLuauNeedsNoSelectionInDwindle() throws {
        let fixture = try makeFixture(center: .never, layout: .dwindle)
        defer { fixture.stop() }
        let controller = fixture.controller
        let target = controller.configScriptTarget()
        XCTAssertNil(target.token)
        XCTAssertEqual(
            controller.performConfigScriptCommand(.sizing(.setCenterFocusedColumn(.onOverflow)), target: target),
            .executed
        )
        XCTAssertEqual(controller.settings.niri.centerFocusedColumn, .onOverflow)
        XCTAssertEqual(fixture.engine.centerFocusedColumn, .onOverflow)
    }

    func testConfirmingAPendingFocusMoveKeepsTheNewAlignmentOfThatSameColumn() throws {
        let fixture = try makeFixture(center: .always, windowCount: 7)
        defer { fixture.stop() }
        let controller = fixture.controller
        let original = fixture.selectedToken

        perform(.upOrRight, in: fixture)
        let token = try XCTUnwrap(fixture.selectedToken)
        XCTAssertNotEqual(token, original)
        let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest(for: token))
        let entry = try XCTUnwrap(fixture.manager.entry(for: token))
        let pixel = 1 / max(fixture.engine.displayScale(in: fixture.workspace), 1)
        let aligned = expectedOffset(.left, in: fixture)

        perform(.alignColumn(.left), in: fixture)
        XCTAssertEqual(fixture.state.viewOffset, aligned, accuracy: pixel)
        controller.axEventHandler.handleManagedAppActivation(
            entry: entry, isWorkspaceActive: true, appFullscreen: false, activeRequestId: request.requestId
        )

        XCTAssertNil(controller.intentLedger.activeManagedRequest(for: token))
        XCTAssertEqual(fixture.manager.nativeManagedFocusToken, token)
        XCTAssertEqual(fixture.state.viewOffset, aligned, accuracy: pixel)
        _ = try fixture.reconcile()
        XCTAssertEqual(fixture.state.viewOffset, aligned, accuracy: pixel)
    }

    func testAlignDoesNothingOnDwindle() throws {
        let fixture = try makeFixture(center: .never, layout: .dwindle)
        defer { fixture.stop() }
        let before = fixture.state
        let sequence = fixture.manager.worldSeq

        for alignment in ColumnAlignment.allCases {
            XCTAssertEqual(
                fixture.controller.commandHandler.performCommand(.focusNavigation(.alignColumn(alignment))),
                .ignoredLayoutMismatch
            )
        }

        XCTAssertEqual(fixture.state, before)
        XCTAssertEqual(fixture.manager.worldSeq, sequence)
    }

    func testARefusedAlignmentReportsNoChangeWithoutMovingTheViewportOrRequestingLayout() throws {
        let fixture = try makeFixture(center: .always, windowCount: 1)
        defer { fixture.stop() }
        let before = fixture.state
        let refresh = fixture.controller.layoutRefreshController
        refresh.layoutState.pendingRefresh = nil

        for alignment in edges {
            XCTAssertEqual(
                fixture.controller.commandHandler.performCommand(.focusNavigation(.alignColumn(alignment))),
                .noChange
            )
        }
        XCTAssertEqual(fixture.state, before)
        XCTAssertNil(refresh.layoutState.pendingRefresh)
    }
}
