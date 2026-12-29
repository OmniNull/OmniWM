// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class MouseMoveModifierTests: XCTestCase {
    func testModifiedBodyDragsPassToApplicationsInEveryLayout() throws {
        for kind in TrackpadWindowMoveFrameTests.MoveKind.allCases {
            let fixture = try TrackpadWindowMoveFrameTests().makeMoveFixture(kind)
            defer { fixture.finish() }
            let handler = fixture.handler
            let point = fixture.startFrame.center
            let worldSeq = fixture.base.manager.worldSeq
            for flags in [
                CGEventFlags.maskAlternate,
                .maskControl,
                .maskCommand,
                .maskShift,
                [.maskControl, .maskShift]
            ] {
                XCTAssertFalse(handler.dispatchMouseDown(
                    at: point, modifiers: flags, windowIdUnderPointer: fixture.moved.windowId,
                    windowServerFramesAtMouseDown: [
                        fixture.moved: ScreenCoordinateSpace
                            .toWindowServer(rect: fixture.startFrame)
                    ]
                ))
                handler.dispatchMouseDragged(at: CGPoint(x: point.x + fixture.startFrame.width / 8, y: point.y))
                XCTAssertFalse(handler.state.isMoving)
                XCTAssertFalse(handler.state.isResizing)
                XCTAssertNil(handler.state.activeInteractionButton)
                XCTAssertNil(handler.tapInputs.capturedInteractionButton)
                XCTAssertNil(fixture.base.niri.interactiveMove)
                XCTAssertNil(fixture.base.dwindle.interactiveMove)
                handler.dispatchMouseUp(at: point)
                XCTAssertEqual(fixture.base.manager.worldSeq, worldSeq)
                XCTAssertEqual(fixture.order(), [[fixture.moved], [fixture.target]])
            }
        }
    }

    func testModifiedRightDragPassesThroughWithoutStartingAResize() throws {
        for kind in TrackpadWindowMoveFrameTests.MoveKind.allCases {
            let fixture = try TrackpadWindowMoveFrameTests().makeMoveFixture(kind)
            defer { fixture.finish() }
            let handler = fixture.handler
            let frame = fixture.startFrame
            let edge = CGPoint(x: frame.maxX - FrameTolerance.frameWrite, y: frame.midY)
            for point in [frame.center, edge] {
                for flags in [CGEventFlags.maskAlternate, .maskControl, .maskCommand] {
                    XCTAssertFalse(handler.dispatchMouseDown(at: point, modifiers: flags, button: .right))
                    handler.dispatchMouseDragged(at: CGPoint(x: point.x + frame.width / 8, y: point.y), button: .right)
                    XCTAssertFalse(handler.state.isResizing)
                    XCTAssertFalse(handler.state.isMoving)
                    XCTAssertNil(handler.state.activeInteractionButton)
                    XCTAssertNil(handler.tapInputs.capturedInteractionButton)
                    XCTAssertNil(fixture.base.niri.interactiveResize)
                    XCTAssertNil(fixture.base.dwindle.interactiveResize)
                    handler.dispatchMouseUp(at: point, button: .right)
                    XCTAssertNil(fixture.base.niri.interactiveResize)
                    XCTAssertNil(fixture.base.dwindle.interactiveResize)
                }
            }
        }
    }

    func testModifierMovesTheTileThroughTheTapInEveryLayout() throws {
        for kind in TrackpadWindowMoveFrameTests.MoveKind.allCases {
            try withMoveTap(kind) { fixture, tap in
                let down = try event(.leftMouseDown, at: fixture.startFrame.center, on: fixture.moved)
                down.flags = [.maskAlternate, .maskAlphaShift]
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
                XCTAssertEqual(fixture.handler.state.activeInteractionSource, .mouse(.left))
                XCTAssertTrue(fixture.handler.state.isMoving)
                let target = fixture.targetFrame.center
                let drag = try event(.leftMouseDragged, at: target, on: fixture.target)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDragged, event: drag))
                fixture.controller.eventIntake.drainNow()
                let frames = try fixture.projection().frameChanges.filter { $0.token == fixture.moved }.map(\.frame)
                XCTAssertEqual(frames, [fixture.expectedFloatingFrame(at: fixture.targetTouch)])
                let up = try event(.leftMouseUp, at: target, on: fixture.target)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseUp, event: up))
                fixture.controller.eventIntake.drainNow()
                XCTAssertEqual(fixture.order(), [[fixture.target], [fixture.moved]])
                XCTAssertNil(fixture.base.niri.liveColumnMove)
                XCTAssertNil(fixture.base.dwindle.interactiveMove)
                XCTAssertFalse(fixture.handler.state.isMoving)
                XCTAssertNil(tap.filterSnapshot.activeCapture)
            }
        }
    }

    func testModifierMovesTheWindowInThePictureNotTheHiddenOneBelowIt() throws {
        try withMoveTap(.horizontal) { fixture, _ in
            let tap = tap(picturing: fixture.moved, at: fixture.targetFrame, for: fixture.handler)
            let down = try event(.leftMouseDown, at: fixture.targetFrame.center, on: fixture.target)
            down.flags = .maskAlternate
            XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
            XCTAssertTrue(fixture.handler.state.isMoving)
            XCTAssertEqual(fixture.base.niri.liveColumnMove?.windowToken, fixture.moved)
            let up = try event(.leftMouseUp, at: fixture.targetFrame.center, on: fixture.target)
            XCTAssertNil(tap.evaluateTap(type: .leftMouseUp, event: up))
        }
    }

    func testAPressCountsForTheWindowInThePicture() throws {
        try withMoveTap(.horizontal) { fixture, _ in
            let tap = tap(picturing: fixture.moved, at: fixture.targetFrame, for: fixture.handler)
            let down = try event(.leftMouseDown, at: fixture.targetFrame.center, on: fixture.target)
            XCTAssertTrue(tap.evaluateTap(type: .leftMouseDown, event: down) === down)
            fixture.controller.eventIntake.drainNow()
            XCTAssertEqual(fixture.handler.state.nativeTitleBarDrag?.token, fixture.moved)
        }
    }

    private func tap(
        picturing token: WindowToken, at frame: CGRect, for handler: MouseEventHandler
    ) -> InputTapThread {
        let tap = InputTapThread(picturedWindows: PicturedWindows { _, _ in true })
        tap.updateFilterSnapshot { [snapshot = handler.inputTapThread.filterSnapshot] in $0 = snapshot }
        let panel = PicturedWindows.Panel(id: 1, area: ScreenCoordinateSpace.toWindowServer(rect: frame))
        for pictured in [tap.picturedWindows, handler.inputTapThread.picturedWindows] {
            var shown = PicturedWindows.Shown(panels: [panel], places: [
                .init(windowId: UInt32(token.windowId), frame: panel.area, height: 0, panel: panel.id)
            ])
            pictured.exchange(&shown)
        }
        return tap
    }

    func testDwindleDropFollowsTheCarriedWindowWhereverItWasGrabbed() throws {
        for grabFraction in [0.05, 0.5, 0.95] {
            try withMoveTap(.dwindle) { fixture, tap in
                let start = fixture.startFrame
                let grab = CGPoint(x: start.minX + start.width * grabFraction, y: start.midY)
                let release = CGPoint(x: grab.x + fixture.targetFrame.midX - start.midX, y: grab.y)
                let down = try event(.leftMouseDown, at: grab, on: fixture.moved)
                down.flags = .maskAlternate
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
                let up = try event(.leftMouseUp, at: release, on: fixture.target)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseUp, event: up))
                fixture.controller.eventIntake.drainNow()
                XCTAssertEqual(fixture.order(), [[fixture.target], [fixture.moved]], "grab \(grabFraction)")
            }
        }
    }

    func testDwindleReleaseCanSwapAfterEnteringTheNearSideOfASibling() throws {
        for rightToLeft in [true, false] {
            try withMoveTap(.dwindle) { fixture, tap in
                let left = fixture.startFrame
                let right = fixture.targetFrame
                let gap = right.minX - left.maxX
                let source = rightToLeft ? right : left
                let target = rightToLeft ? left : right
                let dragged = rightToLeft ? fixture.target : fixture.moved
                let neighbor = rightToLeft ? fixture.moved : fixture.target
                let outerEdge = rightToLeft ? source.maxX : source.minX
                let grab = CGPoint(x: (outerEdge + source.midX) / 2, y: source.midY)
                let entry = CGPoint(x: rightToLeft ? left.maxX - gap : right.minX + gap, y: grab.y)
                let release = CGPoint(x: grab.x + target.midX - source.midX, y: grab.y)
                let side: Direction = rightToLeft ? .right : .left
                XCTAssertEqual(WindowMoveGeometry.insertionDirection(at: entry, in: target), side)
                XCTAssertEqual(WindowMoveGeometry.insertionDirection(at: release, in: target), side)

                let down = try event(.leftMouseDown, at: grab, on: dragged)
                down.flags = .maskAlternate
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
                let drag = try event(.leftMouseDragged, at: entry, on: neighbor)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDragged, event: drag))
                fixture.controller.eventIntake.drainNow()
                let initial = [[fixture.moved], [fixture.target]]
                XCTAssertEqual(fixture.order(), initial)
                let up = try event(.leftMouseUp, at: release, on: neighbor)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseUp, event: up))
                fixture.controller.eventIntake.drainNow()
                XCTAssertEqual(fixture.order(), [[fixture.target], [fixture.moved]])
                XCTAssertTrue(fixture.controller.dwindleLayoutHandler.stepLayoutHistory(.undo, in: fixture.workspace))
                XCTAssertEqual(fixture.order(), initial)
            }
        }
    }

    func testReleaseUsesTheLastPointEvenWhenTheDragIsStillQueued() throws {
        for kind in TrackpadWindowMoveFrameTests.MoveKind.allCases {
            try withMoveTap(kind) { fixture, tap in
                let down = try event(.leftMouseDown, at: fixture.startFrame.center, on: fixture.moved)
                down.flags = .maskAlternate
                let drag = try event(.leftMouseDragged, at: fixture.startFrame.center, on: fixture.moved)
                let up = try event(.leftMouseUp, at: fixture.targetFrame.center, on: fixture.target)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDragged, event: drag))
                XCTAssertNil(tap.evaluateTap(type: .leftMouseUp, event: up))
                fixture.controller.eventIntake.drainNow()
                XCTAssertEqual(fixture.order(), [[fixture.target], [fixture.moved]])
                XCTAssertFalse(fixture.handler.state.isMoving)
            }
        }
    }

    func testOffExtraModifiersAndCoveredTilesLeaveTheEntirePressWithTheApp() throws {
        try withMoveTap(.dwindle) { fixture, tap in
            let point = fixture.startFrame.center
            let drag = try event(.leftMouseDragged, at: point, on: fixture.moved)
            let up = try event(.leftMouseUp, at: point, on: fixture.moved)
            for (modifier, flags, window): (ModifierChord, CGEventFlags, WindowToken) in [
                (.off, .maskAlternate, fixture.moved),
                (.control, .maskAlternate, fixture.moved),
                (.option, [.maskShift, .maskAlternate], fixture.moved),
                (.option, .maskAlternate, fixture.target)
            ] {
                fixture.controller.settings.gestures.mouseMoveModifier = modifier
                fixture.handler.syncTapFilterSnapshot()
                let before = fixture.controller.userActionCount
                let down = try event(.leftMouseDown, at: point, on: window)
                down.flags = flags
                XCTAssertTrue(tap.evaluateTap(type: .leftMouseDown, event: down) === down)
                XCTAssertTrue(tap.evaluateTap(type: .leftMouseDragged, event: drag) === drag)
                XCTAssertTrue(tap.evaluateTap(type: .leftMouseUp, event: up) === up)
                fixture.controller.eventIntake.drainNow()
                XCTAssertEqual(fixture.controller.userActionCount, before + 1)
                XCTAssertFalse(fixture.handler.state.isMoving)
                XCTAssertNil(tap.filterSnapshot.activeCapture)
            }
        }
    }

    func testTurningMoveOffCancelsTheDragAndConsumesOnlyItsOwnRelease() throws {
        for kind in TrackpadWindowMoveFrameTests.MoveKind.allCases {
            try withMoveTap(kind) { fixture, tap in
                let down = try event(.leftMouseDown, at: fixture.startFrame.center, on: fixture.moved)
                down.flags = .maskAlternate
                let drag = try event(.leftMouseDragged, at: fixture.targetFrame.center, on: fixture.target)
                let up = try event(.leftMouseUp, at: fixture.targetFrame.center, on: fixture.target)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDragged, event: drag))
                fixture.controller.eventIntake.drainNow()
                fixture.controller.settings.gestures.mouseMoveModifier = .off
                fixture.handler.cancelDisabledModifierInteractions()
                fixture.handler.syncTapFilterSnapshot()
                XCTAssertFalse(fixture.handler.state.isMoving)
                XCTAssertEqual(fixture.order(), [[fixture.moved], [fixture.target]])
                tap.updateFilterSnapshot { $0.isInputSuppressed = true }
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDragged, event: drag))
                XCTAssertNil(tap.evaluateTap(type: .leftMouseUp, event: up))
                fixture.controller.eventIntake.drainNow()
                fixture.handler.syncTapFilterSnapshot()
                XCTAssertTrue(tap.evaluateTap(type: .leftMouseDown, event: down) === down)
                XCTAssertTrue(tap.evaluateTap(type: .leftMouseUp, event: up) === up)
                XCTAssertNil(tap.filterSnapshot.activeCapture)
            }
        }
    }

    func testRightButtonTakesPrecedenceWhileHeldAndResizesWithTheSameModifier() throws {
        try withMoveTap(.dwindle) { fixture, tap in
            let start = fixture.startFrame.center
            fixture.handler.pressedMouseButtonsProvider = { MouseEventHandler.MouseButton.right.pressedMask }
            let left = try event(.leftMouseDown, at: start, on: fixture.moved)
            left.flags = .maskAlternate
            XCTAssertTrue(tap.evaluateTap(type: .leftMouseDown, event: left) === left)
            let lift = try event(.leftMouseUp, at: start, on: fixture.moved)
            XCTAssertTrue(tap.evaluateTap(type: .leftMouseUp, event: lift) === lift)
            let right = try event(.rightMouseDown, at: start, on: fixture.moved, button: .right)
            right.flags = .maskAlternate
            XCTAssertNil(tap.evaluateTap(type: .rightMouseDown, event: right))
            XCTAssertTrue(fixture.handler.state.isResizing)
            XCTAssertFalse(fixture.handler.state.isMoving)
            let up = try event(.rightMouseUp, at: start, on: fixture.moved, button: .right)
            XCTAssertNil(tap.evaluateTap(type: .rightMouseUp, event: up))
            fixture.controller.eventIntake.drainNow()
            XCTAssertFalse(fixture.handler.state.isResizing)
        }
    }

    func testLostReleaseRecoveryAndTargetRemovalCannotLeaveAMoveActive() throws {
        for kind in TrackpadWindowMoveFrameTests.MoveKind.allCases {
            try withMoveTap(kind) { fixture, tap in
                let down = try event(.leftMouseDown, at: fixture.startFrame.center, on: fixture.moved)
                down.flags = .maskAlternate
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
                fixture.handler.pressedMouseButtonsProvider = { 0 }
                fixture.handler.recoverAfterTapDisable()
                XCTAssertNil(tap.filterSnapshot.activeCapture)
                XCTAssertFalse(fixture.handler.state.isMoving)
                fixture.handler.pressedMouseButtonsProvider = { MouseEventHandler.MouseButton.left.pressedMask }
                XCTAssertNil(tap.evaluateTap(type: .leftMouseDown, event: down))
                fixture.handler.discardNativeTitleBarDrag(for: fixture.moved)
                XCTAssertFalse(fixture.handler.state.isMoving)
                let up = try event(.leftMouseUp, at: fixture.startFrame.center, on: fixture.moved)
                XCTAssertNil(tap.evaluateTap(type: .leftMouseUp, event: up))
                fixture.controller.eventIntake.drainNow()
                XCTAssertNil(tap.filterSnapshot.activeCapture)
                XCTAssertEqual(fixture.order(), [[fixture.moved], [fixture.target]])
            }
        }
    }

    private func withMoveTap(
        _ kind: TrackpadWindowMoveFrameTests.MoveKind,
        run: (TrackpadWindowMoveFrameTests.Fixture, InputTapThread) throws -> Void
    ) throws {
        let fixture = try TrackpadWindowMoveFrameTests().makeMoveFixture(kind)
        let handler = fixture.handler
        let controller = fixture.controller
        let previous = MouseEventHandler._instance
        MouseEventHandler._instance = handler
        controller.eventIntake.open(sink: controller.eventInterpreter)
        defer {
            controller.eventIntake.close()
            fixture.finish()
            MouseEventHandler._instance = previous
        }
        controller.settings.gestures.windowMoveEnabled = false
        controller.settings.gestures.mouseMoveModifier = .option
        controller.settings.gestures.mouseResizeModifier = .option
        handler.pressedMouseButtonsProvider = { MouseEventHandler.MouseButton.left.pressedMask }
        handler.syncTapFilterSnapshot()
        try run(fixture, handler.inputTapThread)
    }

    private func event(
        _ type: CGEventType, at point: CGPoint, on token: WindowToken, button: CGMouseButton = .left
    ) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(
            mouseEventSource: nil, mouseType: type,
            mouseCursorPosition: ScreenCoordinateSpace.toWindowServer(point: point), mouseButton: button
        ))
        event.flags = []
        event.setIntegerValueField(
            .mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
            value: Int64(token.windowId)
        )
        return event
    }
}
