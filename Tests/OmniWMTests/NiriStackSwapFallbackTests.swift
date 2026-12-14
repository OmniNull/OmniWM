// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriStackSwapFallbackTests: XCTestCase {
    @MainActor private struct Fixture {
        let controller: WMController
        let engine: NiriLayoutEngine
        let workspaceId: WorkspaceDescriptor.ID
        let monitor: Monitor
        let orientation: Monitor.Orientation
        let tokens: [WindowToken]

        var order: [[WindowToken]] {
            engine.columns(in: workspaceId).map { $0.windowNodes.map(\.token) }
        }

        var stackingSpan: CGFloat {
            let workingFrame = controller.niriWorkingFrame(for: monitor)
            return orientation == .horizontal ? workingFrame.height : workingFrame.width
        }

        var stripSpan: CGFloat {
            let workingFrame = controller.niriWorkingFrame(for: monitor)
            return orientation == .horizontal ? workingFrame.width : workingFrame.height
        }

        func direction(step: Int) throws -> Direction {
            try XCTUnwrap([Direction.left, .right, .up, .down].first { $0.primaryStep(for: orientation) == step })
        }

        func node(_ index: Int) throws -> NiriWindow {
            try XCTUnwrap(engine.findNode(for: tokens[index], in: workspaceId))
        }

        func columnIndex(of index: Int) throws -> Int {
            let column = try XCTUnwrap(engine.column(of: node(index)))
            return try XCTUnwrap(engine.columnIndex(of: column, in: workspaceId))
        }

        func handle(_ index: Int) throws -> WindowHandle {
            try XCTUnwrap(controller.workspaceManager.handle(for: tokens[index]))
        }
    }

    private let portrait = CGRect(x: 0, y: 0, width: 900, height: 1_600)
    private let landscape = CGRect(x: 0, y: 0, width: 1_600, height: 900)

    func testLoneWindowMovesSwapRowsThatCannotStackOnAPortraitDisplay() throws {
        let fixture = try makeFixture(frame: portrait, windowCount: 3)
        XCTAssertEqual(fixture.orientation, .vertical)
        try assertLoneWindowMovesSwapContainers(in: fixture)
    }

    func testLoneWindowMovesSwapColumnsThatCannotStackOnALandscapeDisplay() throws {
        let fixture = try makeFixture(frame: landscape, windowCount: 3)
        XCTAssertEqual(fixture.orientation, .horizontal)
        try assertLoneWindowMovesSwapContainers(in: fixture)
    }

    func testConsumeSwapsTheFocusedColumnWithTheNextOneWhenTheWindowCannotStack() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 3)
            require(fixture.stackingSpan, of: [0, 1, 2], in: fixture)
            try select(0, in: fixture)
            let original = fixture.order
            let focused = try fixture.columnIndex(of: 0)
            let handle = try fixture.handle(0)

            XCTAssertTrue(fixture.controller.niriLayoutHandler.consumeWindowIntoColumn(containing: handle).didMutate)

            XCTAssertEqual(fixture.order, swapped(original, focused, with: focused + 1))
            let column = try XCTUnwrap(fixture.engine.column(of: fixture.node(0)))
            XCTAssertEqual(shownMessage(in: fixture), .stackRefused(swapped: true, columnId: column.id))
            try assertSelection(0, in: fixture)
        }
    }

    func testConsumeOrExpelSwapsALoneWindowThatCannotStack() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 3)
            require(fixture.stackingSpan, of: [0, 1, 2], in: fixture)
            try select(1, in: fixture)
            let original = fixture.order
            let handle = try fixture.handle(1)

            XCTAssertTrue(
                fixture.controller.niriLayoutHandler.consumeOrExpelWindow(handle: handle, direction: .right).didMutate
            )

            XCTAssertEqual(fixture.order, swapped(original, 1, with: 2))
            let column = try XCTUnwrap(fixture.engine.column(of: fixture.node(1)))
            XCTAssertEqual(shownMessage(in: fixture), .stackRefused(swapped: true, columnId: column.id))
            try assertSelection(1, in: fixture)
        }
    }

    func testLoneWindowMoveSwapsWithAGroupThatHasNoRoomForIt() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 3)
            let forward = try fixture.direction(step: 1)
            try group(1, 2, in: fixture)
            require(fixture.stackingSpan / 4, of: [1, 2], in: fixture)
            require(fixture.stackingSpan, of: [0], in: fixture)
            try select(0, in: fixture)

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: forward), .movedWithinWorkspace)

            XCTAssertEqual(fixture.order, [[fixture.tokens[1], fixture.tokens[2]], [fixture.tokens[0]]])
            let column = try XCTUnwrap(fixture.engine.column(of: fixture.node(0)))
            XCTAssertEqual(shownMessage(in: fixture), .stackRefused(swapped: true, columnId: column.id))
            try assertSelection(0, in: fixture)
        }
    }

    func testWraparoundExchangesTheExactPairTheStackAttemptSelected() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 3, infiniteLoop: true)
            let forward = try fixture.direction(step: 1)
            XCTAssertTrue(fixture.engine.effectiveInfiniteLoop(in: fixture.workspaceId))
            require(fixture.stackingSpan, of: [0, 1, 2], in: fixture)
            let last = fixture.tokens.count - 1
            try select(last, in: fixture)
            let original = fixture.order

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: forward), .movedWithinWorkspace)

            XCTAssertEqual(fixture.order, swapped(original, last, with: 0))
            try assertSelection(last, in: fixture)
        }
    }

    func testWraparoundSwapAnimatesEveryColumnFromWhereItWas() throws {
        try assertWraparoundSwapAnimatesEveryColumn(windowCount: 3)
    }

    func testWraparoundSwapAcrossALongStripAnimatesEveryColumnFromWhereItWas() throws {
        try assertWraparoundSwapAnimatesEveryColumn(windowCount: 30)
    }

    func testWindowInAGroupStillMovesOutIntoItsOwnColumn() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 3)
            let forward = try fixture.direction(step: 1)
            try group(0, 1, in: fixture)
            require(fixture.stackingSpan / 4, of: [0, 1], in: fixture)
            require(fixture.stackingSpan, of: [2], in: fixture)
            try select(1, in: fixture)

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: forward), .movedWithinWorkspace)

            XCTAssertEqual(fixture.order, fixture.tokens.map { [$0] })
            try assertSelection(1, in: fixture)
        }
    }

    func testWindowThatFitsStillStacks() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 2)
            let forward = try fixture.direction(step: 1)
            require(fixture.stackingSpan / 4, of: [0, 1], in: fixture)
            try select(0, in: fixture)

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: forward), .movedWithinWorkspace)

            XCTAssertEqual(fixture.order.map(Set.init), [Set(fixture.tokens)])
        }
    }

    func testTabbedNeighborStillTakesAWindowThatCannotStack() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 2)
            let forward = try fixture.direction(step: 1)
            require(fixture.stackingSpan, of: [0, 1], in: fixture)
            let tabbedColumn = try XCTUnwrap(fixture.engine.column(of: fixture.node(1)))
            fixture.controller.workspaceManager.withEngineMutationScope(in: fixture.workspaceId) {
                tabbedColumn.displayMode = .tabbed
            }
            try select(0, in: fixture)

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: forward), .movedWithinWorkspace)

            XCTAssertEqual(fixture.engine.columns(in: fixture.workspaceId).count, 1)
            XCTAssertTrue(fixture.engine.columns(in: fixture.workspaceId).first === tabbedColumn)
            XCTAssertEqual(Set(tabbedColumn.windowNodes.map(\.token)), Set(fixture.tokens))
        }
    }

    func testWorkspaceEdgeWithoutATargetStaysAtTheEdge() throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: 2)
            let forward = try fixture.direction(step: 1)
            require(fixture.stackingSpan, of: [0, 1], in: fixture)
            let last = fixture.tokens.count - 1
            try select(last, in: fixture)
            let original = fixture.order

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: forward), .atWorkspaceEdge)
            let handle = try fixture.handle(last)
            XCTAssertFalse(fixture.controller.niriLayoutHandler.consumeWindowIntoColumn(containing: handle).didMutate)

            XCTAssertEqual(fixture.order, original)
        }
    }

    func testStackRefusalWithoutAnAvailableSwapReportsIt() throws {
        let fixture = try makeFixture(frame: landscape, windowCount: 2)
        require(fixture.stackingSpan, of: [0, 1], in: fixture)
        try select(0, in: fixture)
        let original = fixture.order
        let handler = fixture.controller.niriLayoutHandler
        let column = try XCTUnwrap(fixture.engine.column(of: fixture.node(0)))

        let gap = fixture.controller.innerGap(for: fixture.monitor)
        _ = fixture.engine.calculateLayout(
            state: fixture.controller.workspaceManager.niriViewportState(for: fixture.workspaceId),
            workspaceId: fixture.workspaceId,
            monitorFrame: fixture.controller.niriWorkingFrame(for: fixture.monitor),
            screenFrame: fixture.monitor.frame,
            gaps: (horizontal: gap, vertical: gap),
            orientation: fixture.orientation
        )
        addTeardownBlock { @MainActor in fixture.controller.columnModeToast.destroy() }

        let outcome = handler.performStructuralMutation(handle: try fixture.handle(0)) { ctx, state in
            handler.swapColumn(withColumnAt: original.count, in: ctx, state: &state)
        }

        XCTAssertFalse(outcome.didMutate)
        XCTAssertEqual(fixture.order, original)
        XCTAssertNil(handler.pendingColumnMessage)
        XCTAssertEqual(fixture.controller.columnModeToast.message, .stackRefused(swapped: false, columnId: column.id))
    }

    func testAcceptedStackAndTargetlessEdgeStaySilent() throws {
        for frame in [portrait, landscape] {
            let fits = try makeFixture(frame: frame, windowCount: 2)
            let forward = try fits.direction(step: 1)
            require(fits.stackingSpan / 4, of: [0, 1], in: fits)
            try select(0, in: fits)
            XCTAssertEqual(fits.controller.niriLayoutHandler.moveWindow(direction: forward), .movedWithinWorkspace)
            XCTAssertNil(shownMessage(in: fits))

            let edge = try makeFixture(frame: frame, windowCount: 2)
            require(edge.stackingSpan, of: [0, 1], in: edge)
            let last = edge.tokens.count - 1
            try select(last, in: edge)
            XCTAssertEqual(edge.controller.niriLayoutHandler.moveWindow(direction: forward), .atWorkspaceEdge)
            let handle = try edge.handle(last)
            XCTAssertFalse(edge.controller.niriLayoutHandler.consumeWindowIntoColumn(containing: handle).didMutate)
            XCTAssertNil(shownMessage(in: edge))
        }
    }

    private func shownMessage(in fixture: Fixture) -> ColumnModeToastController.Message? {
        fixture.controller.niriLayoutHandler.pendingColumnMessage?.message ?? fixture.controller.columnModeToast.message
    }

    func testSwapInsteadOfAStackIsOneUndoStep() throws {
        let fixture = try makeFixture(frame: portrait, windowCount: 3)
        let backward = try fixture.direction(step: -1)
        require(fixture.stackingSpan, of: [0, 1, 2], in: fixture)
        try select(1, in: fixture)
        let original = fixture.order

        XCTAssertEqual(fixture.controller.commandHandler.performCommand(.move(backward)), .executed)
        XCTAssertEqual(fixture.order, swapped(original, 1, with: 0))

        XCTAssertTrue(fixture.controller.niriLayoutHandler.stepLayoutHistory(.undo, in: fixture.workspaceId))
        XCTAssertEqual(fixture.order, original)
        XCTAssertFalse(fixture.controller.niriLayoutHandler.stepLayoutHistory(.undo, in: fixture.workspaceId))
        XCTAssertEqual(fixture.order, original)
    }

    private func assertWraparoundSwapAnimatesEveryColumn(windowCount: Int) throws {
        for frame in [portrait, landscape] {
            let fixture = try makeFixture(frame: frame, windowCount: windowCount, infiniteLoop: true)
            let forward = try fixture.direction(step: 1)
            fixture.controller.motionPolicy.animationsEnabled = true
            fixture.controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
            require(fixture.stackingSpan, of: Array(fixture.tokens.indices), in: fixture)
            let before = fixture.engine.columns(in: fixture.workspaceId)
            let spans = before.indices.map { (fixture.stripSpan / 4).rounded(.down) + CGFloat($0) }
            setPrimarySpans(spans, in: fixture)
            let last = fixture.tokens.count - 1
            try select(last, in: fixture)

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: forward), .movedWithinWorkspace)

            let after = fixture.engine.columns(in: fixture.workspaceId)
            XCTAssertTrue(after.first === before.last && after.last === before.first)
            let gap = fixture.controller.innerGap(for: fixture.monitor)
            let span = Dictionary(uniqueKeysWithValues: zip(before.map(ObjectIdentifier.init), spans))
            func position(of column: NiriContainer, in order: [NiriContainer]) -> CGFloat {
                order.prefix { $0 !== column }.reduce(0) { $0 + (span[ObjectIdentifier($1)] ?? .nan) + gap }
            }
            for column in after {
                let start = try XCTUnwrap(column.moveAnimation?.animation.startTime)
                let offset = column.renderOffset(at: start)
                XCTAssertEqual(
                    fixture.orientation == .horizontal ? offset.x : offset.y,
                    position(of: column, in: before) - position(of: column, in: after)
                )
            }
            try assertSelection(last, in: fixture)
        }
    }

    private func assertLoneWindowMovesSwapContainers(in fixture: Fixture) throws {
        require(fixture.stackingSpan, of: [0, 1, 2], in: fixture)
        try select(1, in: fixture)
        let original = fixture.order

        for direction in [try fixture.direction(step: -1), try fixture.direction(step: 1)] {
            let before = fixture.order
            let index = try fixture.columnIndex(of: 1)
            let step = try XCTUnwrap(direction.primaryStep(for: fixture.orientation))

            XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: direction), .movedWithinWorkspace)

            XCTAssertEqual(fixture.order, swapped(before, index, with: index + step))
            try assertSelection(1, in: fixture)
        }
        XCTAssertEqual(fixture.order, original)
    }

    private func makeFixture(frame: CGRect, windowCount: Int, infiniteLoop: Bool = false) throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMNiriStackSwapFallbackTests")
        controller.motionPolicy.animationsEnabled = false
        controller.settings.focus.crossesMonitorAtEdge = false
        controller.settings.focus.moveCrossesMonitorAtEdge = false
        controller.settings.niri.infiniteLoop = infiniteLoop
        let monitor = Monitor(
            id: .init(displayId: 48_800),
            displayId: 48_800,
            frame: frame,
            visibleFrame: frame,
            hasNotch: false,
            name: "Stack Swap"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        let orientation = try XCTUnwrap(engine.monitor(for: monitor.id)?.orientation)
        let tokens = (0 ..< windowCount).map { WindowToken(pid: pid_t(48_810 + $0), windowId: 48_820 + $0) }
        var previous: NodeId?
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
            previous = engine.addWindow(token: token, to: workspaceId, afterSelection: previous).id
        }
        return Fixture(
            controller: controller,
            engine: engine,
            workspaceId: workspaceId,
            monitor: monitor,
            orientation: orientation,
            tokens: tokens
        )
    }

    private func require(_ span: CGFloat, of indices: [Int], in fixture: Fixture) {
        var minSize = WindowSizeConstraints.unconstrained.minSize
        switch fixture.orientation {
        case .horizontal: minSize.height = span
        case .vertical: minSize.width = span
        }
        let constraints = WindowSizeConstraints(minSize: minSize, maxSize: .zero, isFixed: false)
        for index in indices {
            fixture.controller.workspaceManager.setCachedConstraints(constraints, for: fixture.tokens[index])
        }
        fixture.controller.workspaceManager.withEngineMutationScope(in: fixture.workspaceId) {
            for index in indices {
                fixture.engine.updateWindowConstraints(
                    for: fixture.tokens[index],
                    constraints: constraints,
                    in: fixture.workspaceId,
                    motion: .disabled
                )
            }
        }
    }

    private func setPrimarySpans(_ spans: [CGFloat], in fixture: Fixture) {
        fixture.controller.workspaceManager.withEngineMutationScope(in: fixture.workspaceId) {
            for (column, span) in zip(fixture.engine.columns(in: fixture.workspaceId), spans) {
                switch fixture.orientation {
                case .horizontal:
                    column.width = .fixed(span)
                    column.cachedWidth = span
                case .vertical:
                    column.height = .fixed(span)
                    column.cachedHeight = span
                }
            }
        }
    }

    private func group(_ first: Int, _ second: Int, in fixture: Fixture) throws {
        let target = try XCTUnwrap(fixture.engine.column(of: fixture.node(first)))
        let source = try XCTUnwrap(fixture.engine.column(of: fixture.node(second)))
        let member = try fixture.node(second)
        fixture.controller.workspaceManager.withEngineMutationScope(in: fixture.workspaceId) {
            target.appendChild(member)
            source.remove()
        }
    }

    private func select(_ index: Int, in fixture: Fixture) throws {
        let node = try fixture.node(index)
        fixture.controller.workspaceManager.withEngineMutationScope(in: fixture.workspaceId) {
            fixture.engine.activateWindow(node.id, in: fixture.workspaceId)
        }
        _ = fixture.controller.workspaceManager.commitWorkspaceSelection(
            nodeId: node.id,
            focusedToken: fixture.tokens[index],
            in: fixture.workspaceId,
            onMonitor: fixture.monitor.id
        )
    }

    private func assertSelection(_ index: Int, in fixture: Fixture, line: UInt = #line) throws {
        let state = fixture.controller.workspaceManager.niriViewportState(for: fixture.workspaceId)
        XCTAssertEqual(state.selectedNodeId, try fixture.node(index).id, line: line)
        XCTAssertEqual(state.activeColumnIndex, try fixture.columnIndex(of: index), line: line)
    }

    private func swapped(_ order: [[WindowToken]], _ index: Int, with other: Int) -> [[WindowToken]] {
        var order = order
        order.swapAt(index, other)
        return order
    }
}
