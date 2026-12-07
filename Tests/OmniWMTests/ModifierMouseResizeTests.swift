// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class ModifierMouseResizeTests: XCTestCase {
    func testTapReturnsTheOriginalEventsWhenOffOrUnmatched() throws {
        let fixture = try makeFixture(.niri)
        let tap = fixture.handler.inputTapThread
        let start = try fixture.frame(fixture.target).center
        let (down, drag, up) = try makeRightEvents(at: start, target: fixture.target)
        let previousHandler = MouseEventHandler._instance
        MouseEventHandler._instance = fixture.handler
        defer { MouseEventHandler._instance = previousHandler }

        fixture.base.controller.settings.gestures.mouseResizeModifier = .off
        fixture.handler.syncTapFilterSnapshot()
        down.flags = .maskAlternate
        XCTAssertTrue(tap.evaluateTap(type: .rightMouseDown, event: down) === down)
        XCTAssertTrue(tap.evaluateTap(type: .rightMouseDragged, event: drag) === drag)
        XCTAssertTrue(tap.evaluateTap(type: .rightMouseUp, event: up) === up)

        fixture.base.controller.settings.gestures.mouseResizeModifier = .option
        fixture.handler.syncTapFilterSnapshot()
        for flags: CGEventFlags in [[], [.maskAlternate, .maskShift]] {
            down.flags = flags
            XCTAssertTrue(tap.evaluateTap(type: .rightMouseDown, event: down) === down)
            XCTAssertTrue(tap.evaluateTap(type: .rightMouseDragged, event: drag) === drag)
            XCTAssertTrue(tap.evaluateTap(type: .rightMouseUp, event: up) === up)
        }
        XCTAssertFalse(fixture.handler.state.isResizing)
    }

    func testTapKeepsReleaseOwnershipAfterTheResizeIsCancelled() throws {
        let fixture = try makeFixture(.niri)
        let controller = fixture.base.controller
        let tap = fixture.handler.inputTapThread
        let (down, drag, up) = try makeRightEvents(at: fixture.frame(fixture.target).center, target: fixture.target)
        let previousHandler = MouseEventHandler._instance
        MouseEventHandler._instance = fixture.handler
        controller.eventIntake.open(sink: controller.eventInterpreter)
        defer {
            controller.eventIntake.close()
            MouseEventHandler._instance = previousHandler
        }

        fixture.handler.syncTapFilterSnapshot()
        down.flags = [.maskAlternate, .maskAlphaShift]
        XCTAssertNil(tap.evaluateTap(type: .rightMouseDown, event: down))
        XCTAssertTrue(fixture.handler.state.isResizing)
        XCTAssertNil(tap.evaluateTap(type: .rightMouseDragged, event: drag))
        fixture.handler.cancelActiveMouseInteraction()
        XCTAssertFalse(fixture.handler.state.isResizing)

        XCTAssertNil(tap.evaluateTap(type: .rightMouseUp, event: up))
        down.flags = []
        XCTAssertTrue(tap.evaluateTap(type: .rightMouseDown, event: down) === down)
        XCTAssertTrue(tap.evaluateTap(type: .rightMouseDragged, event: drag) === drag)
        XCTAssertTrue(tap.evaluateTap(type: .rightMouseUp, event: up) === up)
        controller.eventIntake.drainNow()
        XCTAssertFalse(fixture.handler.state.isResizing)
    }

    func testNiriChoosesEachCornerWithoutMovingFocusOrSettlingAnUnchangedClick() throws {
        let fixture = try makeFixture(.niri)
        let frame = try fixture.frame(fixture.target)
        let before = fixture.viewport
        let horizontalEdges: [ResizeEdge] = [.left, .right]
        let verticalEdges: [ResizeEdge] = [.bottom, .top]
        for xEdge in horizontalEdges {
            for yEdge in verticalEdges {
                let start = point(in: frame, toward: xEdge.union(yEdge))
                XCTAssertTrue(fixture.begin(at: start))
                XCTAssertEqual(fixture.base.niri.interactiveResize?.edges, xEdge.union(yEdge))
                XCTAssertEqual(fixture.handler.state.activeInteractionSource, .mouse(.right))
                XCTAssertEqual(fixture.base.manager.nativeManagedFocusToken, fixture.first)

                fixture.handler.endModifierMouseResize(at: start)

                XCTAssertEqual(fixture.viewport, before)
                XCTAssertFalse(fixture.handler.state.isResizing)
                XCTAssertNil(fixture.base.niri.interactiveResize)
            }
        }
    }

    func testRightDragAppliesTheLatestWidthAndMovesTheNeighborBeforeRelease() throws {
        let fixture = try makeFixture(.niri)
        let controller = fixture.base.controller
        let tap = fixture.handler.inputTapThread
        let frame = try fixture.frame(fixture.first)
        let neighbor = try fixture.frame(fixture.target)
        let start = point(in: frame, toward: [.right, .top])
        let horizontalTravel = frame.width / 8
        let verticalTravel = frame.height / 8
        let latest = CGPoint(x: start.x - horizontalTravel, y: start.y - verticalTravel)
        let (down, drag, up) = try makeRightEvents(at: start, target: fixture.first)
        let previousHandler = MouseEventHandler._instance
        MouseEventHandler._instance = fixture.handler
        controller.eventIntake.open(sink: controller.eventInterpreter)
        defer {
            controller.eventIntake.close()
            MouseEventHandler._instance = previousHandler
        }
        let modifier = ModifierChord.controlCommandShift
        controller.settings.gestures.mouseResizeModifier = modifier
        fixture.handler.syncTapFilterSnapshot()
        down.flags = modifier.cgEventFlags

        XCTAssertNil(tap.evaluateTap(type: .rightMouseDown, event: down))
        XCTAssertTrue(fixture.handler.state.isResizing)
        FrameApplyTrace.shared.beginCapture()
        FrameEffectTraceContext.beginCapture(generation: UInt64(fixture.monitor.displayId))
        defer {
            FrameEffectTraceContext.endCapture()
            FrameApplyTrace.shared.endCapture()
        }

        drag.location = ScreenCoordinateSpace.toWindowServer(point: CGPoint(x: start.x + horizontalTravel, y: start.y))
        XCTAssertNil(tap.evaluateTap(type: .rightMouseDragged, event: drag))
        drag.location = ScreenCoordinateSpace.toWindowServer(point: latest)
        XCTAssertNil(tap.evaluateTap(type: .rightMouseDragged, event: drag))
        controller.eventIntake.drainNow()
        fixture.handler.tickModifierMouseResize(on: fixture.monitor.displayId + 1)

        XCTAssertEqual(try fixture.frame(fixture.first), frame)
        XCTAssertEqual(try fixture.frame(fixture.target), neighbor)
        XCTAssertTrue(fixture.frameEvents(for: fixture.first).isEmpty)
        XCTAssertTrue(fixture.frameEvents(for: fixture.target).isEmpty)

        fixture.handler.tickModifierMouseResize(on: fixture.monitor.displayId)

        XCTAssertTrue(fixture.handler.state.isResizing)
        XCTAssertEqual(
            try fixture.frame(fixture.first),
            CGRect(origin: frame.origin, size: CGSize(width: frame.width - horizontalTravel, height: frame.height))
        )
        XCTAssertEqual(try fixture.frame(fixture.target), neighbor.offsetBy(dx: -horizontalTravel, dy: 0))
        let resizeWrites = fixture.frameEvents(for: fixture.first)
        let neighborWrites = fixture.frameEvents(for: fixture.target)
        XCTAssertEqual(resizeWrites.count, 1)
        XCTAssertEqual(neighborWrites.count, 1)

        fixture.handler.tickModifierMouseResize(on: fixture.monitor.displayId)

        XCTAssertEqual(fixture.frameEvents(for: fixture.first), resizeWrites)
        XCTAssertEqual(fixture.frameEvents(for: fixture.target), neighborWrites)

        up.location = ScreenCoordinateSpace.toWindowServer(point: latest)
        XCTAssertNil(tap.evaluateTap(type: .rightMouseUp, event: up))
        controller.eventIntake.drainNow()
        XCTAssertFalse(fixture.handler.state.isResizing)
        XCTAssertEqual(fixture.base.manager.nativeManagedFocusToken, fixture.first)
    }

    func testDiagonalRightDragResizesTheWindowsInAnOrdinaryStack() throws {
        let fixture = try makeFixture(.niri, windowCount: 3)
        let stackMate = fixture.target
        try CrossDisplayDragTests().stack(stackMate, onto: fixture.first, in: fixture.base.source, fixture.base)
        fixture.base.layout()
        let frame = try fixture.frame(fixture.first)
        let mateFrame = try fixture.frame(stackMate)
        let verticalEdge: ResizeEdge = frame.midY < mateFrame.midY ? .top : .bottom
        let start = point(in: frame, toward: verticalEdge.union(.right))
        let horizontalTravel = frame.width / 8
        let verticalTravel = frame.height / 8
        let drag = CGPoint(
            x: start.x - horizontalTravel,
            y: start.y + (verticalEdge == .top ? verticalTravel : -verticalTravel)
        )

        XCTAssertTrue(fixture.begin(at: start, token: fixture.first))
        fixture.handler.queueModifierMouseResize(at: drag)
        fixture.handler.tickModifierMouseResize(on: fixture.monitor.displayId)

        XCTAssertTrue(fixture.handler.state.isResizing)
        XCTAssertEqual(try fixture.frame(fixture.first).width, frame.width - horizontalTravel)
        XCTAssertEqual(try fixture.frame(stackMate).width, mateFrame.width - horizontalTravel)
        XCTAssertGreaterThan(try fixture.frame(fixture.first).height, frame.height)
        XCTAssertLessThan(try fixture.frame(stackMate).height, mateFrame.height)
    }

    func testReleaseFlushesItsFinalPointWithoutScrollingToTheOtherWideTile() throws {
        let fixture = try makeFixture(.niri, wideNiriColumns: true)
        let frame = try fixture.frame(fixture.target)
        let display = fixture.monitor.visibleFrame
        let start = frame.intersection(display).center
        let travel = frame.width / 8
        let selectedNode = fixture.viewport.selectedNodeId
        let selectedColumn = fixture.viewport.activeColumnIndex
        let firstWidth = try fixture.frame(fixture.first).width
        XCTAssertGreaterThan(firstWidth, display.width / 2)
        XCTAssertGreaterThan(frame.width, display.width / 2)
        XCTAssertTrue(display.contains(start))
        XCTAssertTrue(frame.contains(start))
        XCTAssertLessThan(start.x, frame.midX)
        XCTAssertTrue(fixture.begin(at: start))
        XCTAssertEqual(fixture.base.niri.interactiveResize?.windowId, fixture.base.niriNode(fixture.target)?.id)

        fixture.handler.queueModifierMouseResize(at: CGPoint(x: start.x - travel, y: start.y))
        fixture.handler.endModifierMouseResize(at: CGPoint(x: start.x + travel, y: start.y))

        XCTAssertEqual(try fixture.frame(fixture.target).width, frame.width - travel)
        XCTAssertEqual(try fixture.frame(fixture.first).width, firstWidth)
        XCTAssertEqual(fixture.base.manager.nativeManagedFocusToken, fixture.first)
        XCTAssertEqual(fixture.base.manager.selectedManagedToken, fixture.first)
        XCTAssertEqual(fixture.viewport.selectedNodeId, selectedNode)
        XCTAssertEqual(fixture.viewport.activeColumnIndex, selectedColumn)
        XCTAssertNil(fixture.base.niri.interactiveResize)
    }

    func testDwindleUsesTheOppositeMovableSplitFromAnOuterCorner() throws {
        let fixture = try makeFixture(.dwindle)
        let frame = try fixture.frame(fixture.first)
        let neighbor = try fixture.frame(fixture.target)
        XCTAssertLessThan(frame.midX, neighbor.midX)
        let start = point(in: frame, toward: [.left, .bottom])
        XCTAssertTrue(fixture.begin(at: start, token: fixture.first))
        XCTAssertEqual(fixture.base.dwindle.interactiveResize?.edges, .right)
        XCTAssertEqual(fixture.base.dwindle.interactiveResize?.token, fixture.first)

        fixture.handler.queueModifierMouseResize(at: CGPoint(
            x: start.x + frame.width / 8,
            y: start.y - frame.height / 8
        ))
        fixture.handler.tickModifierMouseResize(on: fixture.monitor.displayId)

        let resized = try fixture.frame(fixture.first)
        let movedNeighbor = try fixture.frame(fixture.target)
        XCTAssertGreaterThan(resized.width, frame.width)
        XCTAssertEqual(resized.height, frame.height)
        XCTAssertGreaterThan(movedNeighbor.minX, neighbor.minX)
        XCTAssertLessThan(movedNeighbor.width, neighbor.width)
        XCTAssertEqual(movedNeighbor.height, neighbor.height)
        XCTAssertTrue(fixture.handler.state.isResizing)
        XCTAssertEqual(fixture.base.manager.nativeManagedFocusToken, fixture.first)
    }

    func testDwindlePassesThePressThroughWhenThereIsNoMovableSplit() throws {
        let fixture = try makeFixture(.dwindle, windowCount: 1)
        let frame = try fixture.frame(fixture.first)

        XCTAssertFalse(fixture.begin(at: frame.center, token: fixture.first))
        XCTAssertFalse(fixture.handler.state.isResizing)
        XCTAssertNil(fixture.base.dwindle.interactiveResize)
    }

    func testUnannotatedPressRequiresAnOrderedHitOnTheVisibleTile() throws {
        let fixture = try makeFixture(.niri)
        let start = try fixture.frame(fixture.first).center
        let floatingPoint = try fixture.frame(fixture.target).center
        let unmanaged = fixture.target.windowId - 1
        fixture.handler.topmostWindowIdProvider = { _ in nil }
        XCTAssertFalse(fixture.handler.beginModifierMouseResize(
            at: start, modifiers: .maskAlternate, windowIdUnderPointer: nil
        ))

        fixture.handler.topmostWindowIdProvider = { _ in unmanaged }
        XCTAssertFalse(fixture.handler.beginModifierMouseResize(
            at: start, modifiers: .maskAlternate, windowIdUnderPointer: nil
        ))

        XCTAssertTrue(fixture.base.manager.setWindowMode(.floating, for: fixture.target))
        fixture.handler.topmostWindowIdProvider = { _ in fixture.target.windowId }
        XCTAssertFalse(fixture.handler.beginModifierMouseResize(
            at: start, modifiers: .maskAlternate, windowIdUnderPointer: nil
        ))
        XCTAssertFalse(fixture.begin(at: floatingPoint, token: fixture.target))

        fixture.handler.topmostWindowIdProvider = { _ in fixture.first.windowId }
        XCTAssertTrue(fixture.handler.beginModifierMouseResize(
            at: start, modifiers: .maskAlternate, windowIdUnderPointer: nil
        ))
        XCTAssertEqual(fixture.base.niri.interactiveResize?.windowId, fixture.base.niriNode(fixture.first)?.id)
    }

    func testPressOnAnOwnedInteractiveSurfacePassesThrough() throws {
        let fixture = try makeFixture(.niri)
        let frame = try fixture.frame(fixture.target)
        let number = fixture.target.windowId - 1
        let surfaceId = "modifier-resize-owned-\(number)"
        let registry = fixture.base.controller.ownedWindowRegistry
        registry.registerWindowNumber(
            surfaceId: surfaceId,
            policy: SurfacePolicy(
                kind: .utility, hitTestPolicy: .interactive, capturePolicy: .included,
                suppressesManagedFocusRecovery: true
            ),
            windowNumber: number,
            frameProvider: { frame },
            visibilityProvider: { true }
        )
        defer { registry.unregister(surfaceId: surfaceId) }

        XCTAssertFalse(fixture.begin(at: frame.center))
        XCTAssertNil(fixture.base.niri.interactiveResize)
    }

    func testCancellationDropsPendingDragAndRelease() throws {
        let fixture = try makeFixture(.niri)
        let frame = try fixture.frame(fixture.target)
        let start = point(in: frame, toward: [.right, .top])
        let drag = CGPoint(x: start.x - frame.width / 8, y: start.y)
        XCTAssertTrue(fixture.begin(at: start))
        fixture.handler.queueModifierMouseResize(at: drag)

        fixture.handler.cancelActiveMouseInteraction()
        fixture.handler.tickModifierMouseResize(on: fixture.monitor.displayId)
        fixture.handler.endModifierMouseResize(at: drag)

        XCTAssertEqual(try fixture.frame(fixture.target), frame)
        XCTAssertFalse(fixture.handler.state.isResizing)
        XCTAssertNil(fixture.base.niri.interactiveResize)
    }

    @MainActor
    private struct Fixture {
        let base: CrossDisplayDragTests.Fixture
        let tokens: [WindowToken]

        var first: WindowToken {
            tokens[0]
        }

        var target: WindowToken {
            tokens[tokens.count - 1]
        }

        var handler: MouseEventHandler {
            base.handler
        }

        var monitor: Monitor {
            base.monitors[0]
        }

        var viewport: ViewportState {
            base.manager.niriViewportState(for: base.source)
        }

        func begin(at location: CGPoint, token: WindowToken? = nil) -> Bool {
            handler.beginModifierMouseResize(
                at: location, modifiers: .maskAlternate, windowIdUnderPointer: (token ?? target).windowId
            )
        }

        func frame(_ token: WindowToken) throws -> CGRect {
            try XCTUnwrap(base.niriNode(token)?.renderedFrame ?? base.frame(token))
        }

        func frameEvents(for token: WindowToken) -> [Substring] {
            FrameApplyTrace.shared.dump().split(separator: "\n").filter {
                $0.contains("win=\(token.windowId) ") && $0.contains("event=ledger-prepared ")
            }
        }
    }

    private func makeFixture(
        _ layout: LayoutType, windowCount: Int = 2, wideNiriColumns: Bool = false
    ) throws -> Fixture {
        let host = CrossDisplayDragTests()
        let base = try host.makeFixture([layout], sourceOrientation: .horizontal)
        addTeardownBlock { @MainActor in
            base.controller.hasStartedServices = false
            base.handler.cleanup()
            base.controller.layoutRefreshController.resetState()
            base.controller.axManager.cleanup()
            base.controller.surfaceReconciler.cleanup()
        }
        base.controller.settings.gestures.mouseResizeModifier = .option
        base.controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        base.handler.pressedMouseButtonsProvider = { MouseEventHandler.MouseButton.right.pressedMask }
        let tokens = (0 ..< windowCount).map { index in
            host.addWindow(Int(CGWindowID.max) - index, to: base.source, pid: 965_921, base)
        }
        for token in tokens {
            base.manager.setCachedConstraints(.unconstrained, for: token)
        }
        if layout == .niri {
            let frame = base.monitors[0].visibleFrame
            let equalShare = frame.width / CGFloat(windowCount)
            let extent = wideNiriColumns ? equalShare + equalShare / 4 : equalShare * 3 / 4
            for column in base.niri.columns(in: base.source) {
                column.width = .fixed(extent)
                column.cachedWidth = extent
            }
            base.manager.withNiriViewportState(for: base.source) { viewport in
                viewport.activeColumnIndex = 0
                viewport.selectedNodeId = base.niriNode(tokens[0])?.id
            }
        }
        XCTAssertTrue(base.manager.confirmManagedFocus(tokens[0], in: base.source, activateWorkspaceOnMonitor: false))
        base.layout()
        let fixture = Fixture(base: base, tokens: tokens)
        for token in tokens {
            base.controller.axManager.confirmFrameWrite(for: token.windowId, frame: try fixture.frame(token))
        }
        return fixture
    }

    private func point(in frame: CGRect, toward edges: ResizeEdge) -> CGPoint {
        let xEdge = edges.contains(.left) ? frame.minX : frame.maxX
        let yEdge = edges.contains(.bottom) ? frame.minY : frame.maxY
        return CGPoint(x: (xEdge + frame.midX) / 2, y: (yEdge + frame.midY) / 2)
    }

    private func makeRightEvents(at point: CGPoint, target: WindowToken) throws -> (CGEvent, CGEvent, CGEvent) {
        let source = try XCTUnwrap(CGEventSource(stateID: .combinedSessionState))
        func event(_ type: CGEventType) throws -> CGEvent {
            try XCTUnwrap(CGEvent(
                mouseEventSource: source, mouseType: type,
                mouseCursorPosition: ScreenCoordinateSpace.toWindowServer(point: point), mouseButton: .right
            ))
        }
        let down = try event(.rightMouseDown)
        down.setIntegerValueField(
            .mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
            value: Int64(target.windowId)
        )
        return try (down, event(.rightMouseDragged), event(.rightMouseUp))
    }
}
