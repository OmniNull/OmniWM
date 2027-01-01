// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

extension CrossDisplayDragTests {
    private func beginModifierMove(_ token: WindowToken, in fixture: Fixture) throws -> CGPoint {
        fixture.controller.settings.gestures.mouseMoveModifier = .option
        let point = try XCTUnwrap(fixture.frame(token)).center
        XCTAssertTrue(fixture.handler.beginModifierMouseInteraction(
            .left, at: point, modifiers: .maskAlternate, windowIdUnderPointer: token.windowId
        ))
        return point
    }

    func testModifierCrossingPreviewsWithoutTransferringUntilReleaseAndUndoesOnce() throws {
        for sourceNiri in [false, true] {
            for orientation in [Monitor.Orientation.horizontal, .vertical] {
                let f = try makeMixedLiveCrossDisplayFixture(sourceNiri: sourceNiri, orientation: orientation)
                f.controller.hasStartedServices = false
                let resident = f.tokens[2]
                let frame = try XCTUnwrap(f.base.frame(resident))
                let beside = try f.pointBeside(resident, index: 1)
                _ = try beginModifierMove(f.dragged, in: f.base)
                f.handler.handleModifierMouseMove(at: frame.center, released: false)
                XCTAssertEqual(f.handler.state.crossingLanding?.frame, frame)
                f.handler.handleModifierMouseMove(at: beside, released: false)
                let direction: Direction = !sourceNiri && orientation == .vertical ? .up : .right
                XCTAssertEqual(
                    f.handler.state.crossingLanding?.frame,
                    WindowMoveGeometry.targetFrame(in: frame, direction: direction)
                )
                f.assertGroups([[f.tokens[0]], [f.dragged]], index: 0)
                f.assertGroups([[resident]], index: 1)
                f.assertDriver(index: 0)
                for index in f.base.workspaces.indices { f.assertHistory(index: index, undo: 0, redo: 0) }
                f.handler.handleModifierMouseMove(at: beside, released: true)
                f.completeLayout()
                XCTAssertNil(f.handler.state.crossingLanding?.frame)
                f.assertTerminal()
                f.assertGroups([[f.tokens[0]]], index: 0)
                f.assertGroups([[resident], [f.dragged]], index: 1)
                for index in f.base.workspaces.indices { f.assertHistory(index: index, undo: 1, redo: 0) }
                f.command(.sizing(.undo), token: f.tokens[0], index: 0)
                f.assertGroups([[f.tokens[0]], [f.dragged]], index: 0)
                f.assertGroups([[resident]], index: 1)
                f.assertHistory(index: 0, undo: 0, redo: 1)
            }
        }
    }

    func testModifierCrossingReturnsToSourceAndClearsOnCancellation() throws {
        for sourceNiri in [true, false] {
            let f = try makeMixedLiveCrossDisplayFixture(sourceNiri: sourceNiri, orientation: .horizontal)
            f.controller.hasStartedServices = false
            let start = try beginModifierMove(f.dragged, in: f.base)
            let target = try XCTUnwrap(f.base.frame(f.tokens[2]))
            f.handler.handleModifierMouseMove(at: target.center, released: false)
            XCTAssertEqual(f.handler.state.crossingLanding?.frame, target)
            f.handler.handleModifierMouseMove(at: start, released: false)
            XCTAssertNil(f.handler.state.crossingLanding?.frame)
            f.assertDriver(index: 0)
            f.handler.handleModifierMouseMove(at: target.center, released: false)
            XCTAssertEqual(f.handler.state.crossingLanding?.frame, target)
            f.handler.handleInputSuppressionBegan()
            f.handler.handleModifierMouseMove(at: target.center, released: true)
            XCTAssertNil(f.handler.state.crossingLanding?.frame)
            f.assertTerminal()
            f.assertGroups([[f.tokens[0]], [f.dragged]], index: 0)
            f.assertGroups([[f.tokens[2]]], index: 1)
            for index in f.base.workspaces.indices { f.assertHistory(index: index, undo: 0, redo: 0) }
        }
    }

    func testEscapeEndsAKeyDragOnEitherDisplayWithoutMovingAnything() throws {
        for sourceNiri in [true, false] {
            for crossed in [true, false] {
                let f = try makeMixedLiveCrossDisplayFixture(sourceNiri: sourceNiri, orientation: .horizontal)
                f.controller.hasStartedServices = false
                let start = try beginModifierMove(f.dragged, in: f.base)
                let target = try XCTUnwrap(f.base.frame(f.tokens[crossed ? 2 : 0])).center
                f.handler.handleModifierMouseMove(at: target, released: false)
                f.handler.showDragLanding(f.handler.dragLanding)
                XCTAssertNotNil(f.handler.dragSign.landing)

                f.handler.cancelDragWithEscape()
                XCTAssertNil(f.handler.dragSign.landing)
                XCTAssertFalse(f.handler.state.isMoving)
                f.handler.handleModifierMouseMove(at: start, released: true)
                f.completeLayout()
                f.assertTerminal()
                f.assertGroups([[f.tokens[0]], [f.dragged]], index: 0)
                f.assertGroups([[f.tokens[2]]], index: 1)
                for index in f.base.workspaces.indices { f.assertHistory(index: index, undo: 0, redo: 0) }
            }
        }
    }

    func testEscapeWorksFromTheFirstMovementOfAKeyDrag() throws {
        for sourceNiri in [true, false] {
            let f = try makeMixedLiveCrossDisplayFixture(sourceNiri: sourceNiri, orientation: .horizontal)
            f.controller.hasStartedServices = false
            let start = try beginModifierMove(f.dragged, in: f.base)
            f.handler.handleModifierMouseMove(at: CGPoint(x: start.x + 1, y: start.y), released: false)
            XCTAssertEqual(f.handler.dragSign.landing?.place, .home)

            f.handler.cancelDragWithEscape()

            XCTAssertNil(f.handler.dragSign.landing)
            XCTAssertFalse(f.handler.state.isMoving)
            XCTAssertNil(f.base.dwindle.liveMoveToken)
        }
    }

    func testModifierCrossingUsesTheReleaseDisplayEvenWithoutAPrecedingDragThere() throws {
        for layout in [LayoutType.dwindle, .niri] {
            let f = try makeFixture([layout, layout, layout], sourceOrientation: .horizontal)
            let moved = addWindow(1, to: f.source, f)
            let other = addWindow(2, to: f.target, f)
            let third = f.workspaces[2]
            let partner = addWindow(3, to: third, f)
            f.layout()
            _ = try beginModifierMove(moved, in: f)
            let target = try XCTUnwrap(f.frame(other))
            f.handler.handleModifierMouseMove(at: target.center, released: false)
            XCTAssertEqual(f.handler.state.crossingLanding?.frame, target)
            f.handler.handleModifierMouseMove(at: try XCTUnwrap(f.frame(partner)).center, released: true)
            XCTAssertNil(f.handler.state.crossingLanding?.frame)
            XCTAssertFalse(f.handler.state.isMoving)
            XCTAssertEqual(f.manager.workspace(for: moved), third)
            XCTAssertEqual(f.manager.workspace(for: partner), f.source)
            XCTAssertEqual(f.manager.workspace(for: other), f.target)
        }
    }

    func testModifierCrossingRestoresProvisionalSwapBeforeTransferOrRejection() throws {
        for fullscreen in [false, true] {
            let f = try makeFixture([.dwindle, .dwindle])
            f.controller.motionPolicy.animationsEnabled = false
            let dragged = addWindow(1, to: f.source, f)
            let stays = addWindow(2, to: f.source, f)
            let resident = addWindow(3, to: f.target, f)
            f.layout()
            let sourceSlot = try XCTUnwrap(f.frame(dragged))
            let otherSlot = try XCTUnwrap(f.frame(stays))
            let target = try XCTUnwrap(f.frame(resident)).center
            let sourceRoot = try XCTUnwrap(f.dwindle.root(for: f.source))
            let original = sourceRoot.collectAllWindows()
            _ = try beginModifierMove(dragged, in: f)
            f.handler.handleModifierMouseMove(at: otherSlot.center, released: false)
            XCTAssertEqual(sourceRoot.collectAllWindows(), Array(original.reversed()))
            f.handler.handleModifierMouseMove(at: target, released: false)
            XCTAssertNotNil(f.handler.state.crossingLanding?.frame)
            if fullscreen {
                f.manager.withEngineMutationScope(in: f.target) {
                    XCTAssertEqual(f.dwindle.toggleFullscreen(in: f.target), resident)
                }
            }
            f.handler.handleModifierMouseMove(at: target, released: true)
            f.layout()
            XCTAssertNil(f.handler.state.crossingLanding?.frame)
            XCTAssertNil(f.dwindle.liveMoveWorkspaceId)
            XCTAssertFalse(f.handler.state.isMoving)
            XCTAssertEqual(f.frame(stays), otherSlot)
            XCTAssertEqual(f.frame(fullscreen ? dragged : resident), sourceSlot)
            XCTAssertEqual(f.manager.workspace(for: dragged), fullscreen ? f.source : f.target)
            XCTAssertEqual(f.manager.workspace(for: resident), fullscreen ? f.target : f.source)
        }
    }

    func testModifierCrossingHonorsGroupPolicyOnAnEmptyDisplay() throws {
        for wholeGroup in [true, false] {
            let f = try makeFixture([.dwindle, .niri])
            f.controller.settings.gestures.dwindleGroupDragAcrossDisplays = wholeGroup ? .group : .window
            let sibling = addWindow(1, to: f.source, f)
            let dragged = addWindow(2, to: f.source, f)
            f.manager.withEngineMutationScope(in: f.source) {
                XCTAssertTrue(f.dwindle.groupWindow(dragged, into: sibling, in: f.source))
            }
            f.layout()
            _ = try beginModifierMove(dragged, in: f)
            let target = f.controller.niriInteractionGeometry(for: f.monitors[1]).workingFrame
            f.handler.handleModifierMouseMove(at: target.center, released: false)
            XCTAssertEqual(f.handler.state.crossingLanding?.frame, target)
            f.handler.handleModifierMouseMove(at: target.center, released: true)
            XCTAssertNil(f.handler.state.crossingLanding?.frame)
            XCTAssertEqual(f.manager.workspace(for: sibling), wholeGroup ? f.target : f.source)
            XCTAssertEqual(f.manager.workspace(for: dragged), f.target)
            XCTAssertEqual(f.columns(f.target).count, 1)
            XCTAssertEqual(Set(f.columns(f.target).flatMap { $0 }), wholeGroup ? [sibling, dragged] : [dragged])
        }
    }

    func testRejectedModifierCrossingRestoresNiriViewportAndWindowFrames() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            let f = try makeMixedLiveCrossDisplayFixture(sourceNiri: true, orientation: orientation)
            f.controller.hasStartedServices = false
            let source = f.base.source
            let target = f.base.target
            f.completeLayout()
            let originalViewport = f.manager.niriViewportState(for: source)
            let before = originalViewport.viewOffset
            let frame = try XCTUnwrap(f.base.frame(f.dragged))
            let start = try beginModifierMove(f.dragged, in: f.base)
            let displacement = orientation == .horizontal ? frame.width : frame.height
            f.manager.withNiriViewportState(for: source) { $0.jumpOffset(to: before + displacement) }
            XCTAssertNotEqual(f.manager.niriViewportState(for: source).viewOffset, before)
            f.handler.handleModifierMouseMove(at: CGPoint(x: frame.midX + frame.width / 4, y: start.y), released: false)
            f.manager.withEngineMutationScope(in: target) {
                XCTAssertEqual(f.base.dwindle.toggleFullscreen(in: target), f.tokens[2])
            }
            let point = f.base.monitors[1].frame.center
            f.handler.handleModifierMouseMove(at: point, released: false)
            XCTAssertEqual(f.handler.dragSign.landing?.place, .home)
            XCTAssertEqual(f.handler.dragSign.words, DragLanding.putBack)
            XCTAssertEqual(f.handler.dragSign.landing?.frame.isNull, true)
            f.handler.handleModifierMouseMove(at: point, released: true)
            XCTAssertNil(f.handler.dragSign.landing)
            f.completeLayout()
            f.assertTerminal()
            XCTAssertEqual(
                f.manager.niriViewportState(for: source).activeColumnIndex,
                originalViewport.activeColumnIndex
            )
            XCTAssertEqual(f.manager.niriViewportState(for: source).viewOffset, before)
            XCTAssertEqual(f.base.frame(f.dragged), frame)
            f.assertGroups([[f.tokens[0]], [f.dragged]], index: 0)
            f.assertHistory(index: 0, undo: 0, redo: 0)
        }
    }

    func testFirstDwindlePlanAfterModifierDropNeverWritesTheOriginalSlot() throws {
        let f = try makeFixture([.dwindle, .dwindle])
        let dragged = addWindow(1, to: f.source, f)
        let resident = addWindow(2, to: f.target, f)
        f.layout()
        let sourceFrame = try XCTUnwrap(f.frame(dragged))
        let targetFrame = try XCTUnwrap(f.frame(resident))
        _ = try beginModifierMove(dragged, in: f)
        let localPoint = WindowMoveGeometry.targetFrame(in: sourceFrame, direction: .right).center
        f.handler.handleModifierMouseMove(at: localPoint, released: false)
        let carried = try XCTUnwrap(f.dwindle.interactiveMove?.floatingFrame)
        XCTAssertNotEqual(carried, sourceFrame)
        f.handler.handleModifierMouseMove(at: targetFrame.center, released: false)
        XCTAssertEqual(f.dwindle.interactiveMove?.floatingFrame, carried)
        f.handler.handleModifierMouseMove(at: targetFrame.center, released: true)
        let plans = f.manager.withBatchedLayoutBuild {
            f.controller.dwindleLayoutHandler.layoutWithDwindleEngine(activeWorkspaces: Set(f.workspaces))
        }
        let firstFrames = plans.flatMap { $0.diff.frameChanges }.filter { $0.token == dragged }
        XCTAssertEqual(firstFrames.count, 1)
        let first = try XCTUnwrap(firstFrames.first)
        XCTAssertTrue(f.monitors[1].frame.contains(first.frame.center))
        XCTAssertFalse(f.monitors[0].frame.contains(first.frame.center))
    }
}
