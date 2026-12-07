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
            return span.lowerBound >= primaryStart - 0.5 && span.upperBound <= primaryEnd + 0.5
        }

        func renderedRects() -> [WindowToken: CGRect] {
            engine.calculateLayout(
                state: state, workspaceId: workspaceId, monitorFrame: frame,
                gaps: (horizontal: gap, vertical: gap), orientation: orientation
            )
        }

        func alignedOffset(_ alignment: ColumnAlignment) -> CGFloat {
            state.computeAlignedOffset(
                alignment, containerIndex: state.activeColumnIndex, containers: columns, context: context,
                viewFrame: engine.monitorForWorkspace(workspaceId)?.frame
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
                            XCTAssertEqual(span.lowerBound, fixture.primaryStart + fixture.gap, accuracy: 0.5, label)
                        } else {
                            XCTAssertEqual(span.upperBound, fixture.primaryEnd - fixture.gap, accuracy: 0.5, label)
                        }
                        XCTAssertEqual(fixture.state.viewOffset, fixture.alignedOffset(alignment), label)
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
        XCTAssertEqual(screenSpan.lowerBound, fixture.span(of: 3).lowerBound, accuracy: 0.5)
        XCTAssertEqual(screenSpan.upperBound, fixture.span(of: 3).upperBound, accuracy: 0.5)
    }

    func testAlignLeftOnTheFirstColumnKeepsItsNeighbourBesideItAcrossFocusMoves() {
        var fixture = makeFixture(Layout(
            widths: [0.4, 0.5, 0.5, 0.5], centering: .onOverflow, alwaysCenterSingleColumn: true
        ))

        XCTAssertTrue(fixture.align(.left))
        fixture.relayout()
        let first = fixture.span(of: 0)
        XCTAssertEqual(first.lowerBound, fixture.primaryStart + fixture.gap, accuracy: 0.5)
        XCTAssertTrue(fixture.isFullyVisible(0) && fixture.isFullyVisible(1))

        for (target, source) in [(1, 0), (0, 1)] {
            fixture.focus(target, from: source)
            fixture.relayout()
            XCTAssertTrue(fixture.isFullyVisible(0) && fixture.isFullyVisible(1), "focus \(target)")
            XCTAssertEqual(fixture.span(of: 0).lowerBound, first.lowerBound, accuracy: 0.5, "focus \(target)")
            XCTAssertEqual(fixture.span(of: 0).upperBound, first.upperBound, accuracy: 0.5, "focus \(target)")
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
        XCTAssertEqual(aligned.upperBound, fixture.primaryEnd - fixture.gap, accuracy: 0.5)
        XCTAssertTrue(fixture.isFullyVisible(1) && fixture.isFullyVisible(2))

        for (target, source) in [(1, 2), (2, 1)] {
            fixture.focus(target, from: source)
            fixture.relayout()
            XCTAssertTrue(fixture.isFullyVisible(1) && fixture.isFullyVisible(2), "focus \(target)")
            XCTAssertEqual(fixture.span(of: 2).upperBound, aligned.upperBound, accuracy: 0.5, "focus \(target)")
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
        XCTAssertEqual(fixture.state.viewOffset, fixture.alignedOffset(.center))
        XCTAssertEqual(fixture.state.viewOffset, reference.state.viewOffset)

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
                        widths: [0.5, 0.5, 0.5, 0.5], active: index, centering: centering,
                        alwaysCenterSingleColumn: true, keepsStripEndsOnScreen: keepsStripEndsOnScreen
                    )
                    var fixture = makeFixture(layout)
                    let settled = makeFixture(layout).span(of: index)
                    let label = "\(keepsStripEndsOnScreen) \(centering) \(index) \(alignment)"

                    XCTAssertTrue(fixture.align(alignment), label)
                    fixture.relayout()

                    XCTAssertEqual(fixture.span(of: index).lowerBound, settled.lowerBound, accuracy: 0.5, label)
                    XCTAssertEqual(fixture.span(of: index).upperBound, settled.upperBound, accuracy: 0.5, label)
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
                    XCTAssertEqual(span.lowerBound, fixture.primaryStart + fixture.gap, accuracy: 0.5)
                } else {
                    XCTAssertEqual(span.upperBound, fixture.primaryEnd - fixture.gap, accuracy: 0.5)
                }
            }
        }
    }

    func testUnderAlwaysLeftAndRightAreRefusedAndCenterStillCenters() {
        for alignment in ColumnAlignment.allCases {
            var fixture = makeFixture(Layout(
                widths: Array(repeating: 0.5, count: 6), active: 3, centering: .always,
                alwaysCenterSingleColumn: true
            ))
            fixture.state.jumpOffset(to: fixture.alignedOffset(.left))
            let before = fixture.state

            XCTAssertEqual(fixture.align(alignment), alignment == .center, "\(alignment)")

            if alignment == .center {
                XCTAssertEqual(fixture.state.viewOffset, fixture.alignedOffset(.center))
                XCTAssertNotEqual(fixture.state.viewOffset, before.viewOffset)
            } else {
                XCTAssertEqual(fixture.state, before, "\(alignment)")
            }
        }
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

    func testAFullSpanOrFullscreenColumnGetsTheSameOffsetFromEveryAlignment() {
        for fullscreen in [false, true] {
            let offsets = ColumnAlignment.allCases.map { alignment in
                var fixture = makeFixture(Layout(
                    widths: [0.5, 1.0, 0.5], active: 1, centering: .never, alwaysCenterSingleColumn: true
                ))
                if fullscreen { fixture.window(1).sizingMode = .fullscreen }
                XCTAssertTrue(fixture.align(alignment))
                return fixture.state.viewOffset
            }
            XCTAssertEqual(Set(offsets).count, 1, "fullscreen=\(fullscreen) \(offsets)")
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
                    XCTAssertEqual(rect.minX, fixture.frame.minX + gap, accuracy: 0.5, "gap \(gap)")
                } else {
                    XCTAssertEqual(rect.maxX, fixture.frame.maxX - gap, accuracy: 0.5, "gap \(gap)")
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

    private func alignedOffset(_ alignment: ColumnAlignment, in fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        fixture.state.computeAlignedOffset(
            alignment,
            containerIndex: fixture.state.activeColumnIndex,
            containers: fixture.engine.columns(in: fixture.workspace),
            context: context(of: fixture),
            viewFrame: fixture.monitor.frame, scale: 2
        )
    }

    private func isFullyVisible(_ index: Int, in fixture: NiriWorkspaceScrollFixture) -> Bool {
        let columns = fixture.engine.columns(in: fixture.workspace)
        let state = fixture.state
        let context = context(of: fixture)
        let position: (Int) -> CGFloat = {
            state.containerPosition(at: $0, containers: columns, gap: context.gaps, sizeKeyPath: \.settledWidth)
        }
        let start = position(index) - position(state.activeColumnIndex) - state.viewOffset
        return start >= -0.5 && start + columns[index].settledWidth <= context.workingFrame.width + 0.5
    }

    func testOutsideAlwaysTheAlignedPositionSurvivesRelayouts() throws {
        for center in [CenterFocusedColumn.never, .onOverflow] {
            for alignment in edges {
                let fixture = try makeFixture(center: center, windowCount: 7)
                defer { fixture.stop() }
                let before = fixture.state
                let aligned = alignedOffset(alignment, in: fixture)

                perform(.alignColumn(alignment), in: fixture)
                _ = try fixture.reconcile()
                _ = try fixture.reconcile()

                XCTAssertEqual(fixture.state.viewOffset, aligned, "\(center) \(alignment)")
                XCTAssertEqual(fixture.state.activeColumnIndex, before.activeColumnIndex)
                XCTAssertEqual(fixture.state.selectedNodeId, before.selectedNodeId)
            }
        }
    }

    func testUnderAlwaysLeftAndRightDoNothingAndCenterStillCenters() throws {
        let fixture = try makeFixture(center: .always)
        defer { fixture.stop() }
        let centred = fixture.state
        XCTAssertEqual(centred.viewOffset, alignedOffset(.center, in: fixture))

        for alignment in edges {
            perform(.alignColumn(alignment), in: fixture)
            XCTAssertEqual(fixture.state, centred, "\(alignment)")
        }
        perform(.alignColumn(.center), in: fixture)
        _ = try fixture.reconcile()

        XCTAssertEqual(fixture.state.viewOffset, centred.viewOffset)
        XCTAssertEqual(fixture.state.activeColumnIndex, centred.activeColumnIndex)
        XCTAssertEqual(fixture.state.selectedNodeId, centred.selectedNodeId)
    }

    func testSwitchingToOnOverflowThenAligningLeftKeepsThePairVisible() throws {
        let fixture = try makeFixture(center: .always)
        defer { fixture.stop() }
        let controller = fixture.controller
        let active = fixture.state.activeColumnIndex
        let pairIsVisible = { [self] in
            isFullyVisible(active, in: fixture) && isFullyVisible(active + 1, in: fixture)
        }
        XCTAssertFalse(pairIsVisible())

        XCTAssertEqual(
            controller.commandHandler.performCommand(.sizing(.setCenterFocusedColumn(.onOverflow))),
            .executed
        )
        XCTAssertEqual(controller.settings.niri.centerFocusedColumn, .onOverflow)
        XCTAssertEqual(fixture.engine.centerFocusedColumn, .onOverflow)
        perform(.alignColumn(.left), in: fixture)
        _ = try fixture.reconcile()
        let aligned = fixture.state.viewOffset
        XCTAssertEqual(aligned, alignedOffset(.left, in: fixture))
        XCTAssertTrue(pairIsVisible())

        for action in [FocusNavigationAction.upOrRight, .downOrLeft] {
            perform(action, in: fixture)
            _ = try fixture.reconcile()
            XCTAssertTrue(pairIsVisible(), "\(action)")
        }
        XCTAssertEqual(fixture.state.activeColumnIndex, active)
        XCTAssertEqual(fixture.state.viewOffset, aligned)
        XCTAssertEqual(
            controller.commandHandler.performCommand(.sizing(.setCenterFocusedColumn(.onOverflow))), .noChange
        )
    }

    func testAlignDoesNothingOnDwindle() throws {
        let fixture = try makeFixture(center: .never, layout: .dwindle)
        defer { fixture.stop() }
        let before = fixture.state
        let sequence = fixture.manager.worldSeq

        for alignment in ColumnAlignment.allCases {
            _ = fixture.controller.commandHandler.performCommand(.focusNavigation(.alignColumn(alignment)))
        }

        XCTAssertEqual(fixture.state, before)
        XCTAssertEqual(fixture.manager.worldSeq, sequence)
    }

    func testTheCenterModeCommandWorksFromADwindleWorkspace() throws {
        let fixture = try makeFixture(center: .always, layout: .dwindle)
        defer { fixture.stop() }

        XCTAssertEqual(
            fixture.controller.commandHandler.performCommand(.sizing(.setCenterFocusedColumn(.onOverflow))),
            .executed
        )

        XCTAssertEqual(fixture.controller.settings.niri.centerFocusedColumn, .onOverflow)
    }
}
