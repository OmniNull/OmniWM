// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

let titleBarInset: CGFloat = 10

private final class DragClock {
    var now: TimeInterval = 0
}

@MainActor
final class WindowServerFrames {
    var unreported: [WindowToken: CGRect] = [:]
}

@MainActor
final class HostedMouseDragTests: XCTestCase {
    struct Grip {
        let instance: HostedManagementInstance
        let start: CGRect
        let grab: CGPoint
    }

    @MainActor
    struct Drag {
        let hosted: HostedManagementFixture
        var instances: [HostedManagementInstance]
        let server: WindowServerFrames

        func mouseReaches(_ windowId: Int) {
            handler.mouseWindowIdProvider = { _ in windowId }
            handler.topmostWindowIdProvider = { _ in windowId }
        }

        var controller: WMController {
            hosted.controller
        }

        var handler: MouseEventHandler {
            controller.mouseEventHandler
        }

        var hasLayoutWork: Bool {
            let state = controller.layoutRefreshController.layoutState
            return state.pendingRefresh != nil || state.activeRefresh != nil
        }

        func settle() async {
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        }

        func frames() throws -> [WindowToken: CGRect] {
            try hosted.layoutFrames(in: hosted.source)
        }

        func order() throws -> [WindowToken] {
            let frames = try frames()
            return instances.map(\.token).sorted { frames[$0]!.minX < frames[$1]!.minX }
        }

        func instance(_ token: WindowToken) throws -> HostedManagementInstance {
            try XCTUnwrap(instances.first { $0.token == token })
        }

        func assertWindowsStandInTheirPlaces(_ message: String, line: UInt = #line) throws {
            let frames = try frames()
            for instance in instances {
                let frame = try XCTUnwrap(frames[instance.token])
                guard hosted.sourceMonitor.frame.contains(frame) else { continue }
                XCTAssertTrue(
                    instance.window.frame.approximatelyEqual(to: frame, tolerance: FrameTolerance.frameWrite),
                    "\(message): \(instance.window.frame) instead of \(frame)", line: line
                )
            }
        }

        func press(at point: CGPoint) {
            handler.retireNativeTitleBarDragAtInputBoundary()
            handler.pressedMouseButtonsProvider = { MouseEventHandler.MouseButton.left.pressedMask }
            XCTAssertFalse(handler.dispatchMouseDown(at: point, modifiers: [], windowIdUnderPointer: nil))
        }

        func drag(_ instance: HostedManagementInstance, to point: CGPoint) {
            handler.dispatchAnnotatedLeftMouseDragged(at: point, windowIdUnderPointer: instance.token.windowId)
            handler.dispatchMouseDragged(at: point)
        }

        func release(at point: CGPoint) {
            handler.pressedMouseButtonsProvider = { 0 }
            handler.dispatchMouseUp(at: point)
        }

        func windowServerMoves(_ instance: HostedManagementInstance, to frame: CGRect) {
            server.unreported[instance.token] = frame
            controller.axEventHandler.handleCGSEvent(.frameChanged(windowId: UInt32(instance.token.windowId)))
        }

        func appKitReports(_ instance: HostedManagementInstance) throws {
            let frame = try XCTUnwrap(server.unreported.removeValue(forKey: instance.token))
            hosted.moveNative(instance, to: frame)
        }

        func macOSSets(_ instance: HostedManagementInstance, to frame: CGRect) throws {
            windowServerMoves(instance, to: frame)
            try appKitReports(instance)
        }

        func relayout() async {
            controller.layoutRefreshController.requestRelayout(
                reason: .axWindowChanged, affectedWorkspaceIds: [hosted.source]
            )
            await settle()
        }

        func grip(_ instance: HostedManagementInstance) -> Grip {
            let start = instance.window.frame
            return Grip(
                instance: instance, start: start, grab: CGPoint(x: start.midX, y: start.maxY - titleBarInset)
            )
        }

        func move(_ grip: Grip, to point: CGPoint) throws {
            drag(grip.instance, to: point)
            try macOSSets(
                grip.instance, to: grip.start.offsetBy(dx: point.x - grip.grab.x, dy: point.y - grip.grab.y)
            )
        }

        func beginMove(of instance: HostedManagementInstance) async throws -> Grip {
            let grip = grip(instance)
            press(at: grip.grab)
            try move(grip, to: CGPoint(x: grip.grab.x + titleBarInset, y: grip.grab.y))
            await relayout()
            return grip
        }

        func liveResize(_ instance: HostedManagementInstance, _ name: Notification.Name) -> Notification {
            hosted.notification(instance.window, name: name)
        }

        func beginResize(of instance: HostedManagementInstance, at press: CGPoint) {
            self.press(at: press)
            hosted.manager.windowWillStartLiveResize(liveResize(instance, NSWindow.willStartLiveResizeNotification))
        }

        func endResize(of instance: HostedManagementInstance) {
            hosted.manager.windowDidEndLiveResize(liveResize(instance, NSWindow.didEndLiveResizeNotification))
        }

        func resizeRightEdge(of instance: HostedManagementInstance, by delta: CGFloat) async throws -> CGRect {
            var frame = instance.window.frame
            beginResize(of: instance, at: CGPoint(x: frame.maxX - 1, y: frame.midY))
            frame.size.width += delta
            let pointer = CGPoint(x: frame.maxX - 1, y: frame.midY)
            drag(instance, to: pointer)
            try macOSSets(instance, to: frame)
            release(at: pointer)
            endResize(of: instance)
            await settle()
            return frame
        }
    }

    func makeDrag(_ layout: LayoutType, windows: Int = 3) async throws -> Drag {
        let hosted = try HostedManagementFixture(layout: layout)
        let server = WindowServerFrames()
        addTeardownBlock { @MainActor in
            hosted.controller.mouseEventHandler.cleanup()
            hosted.close()
            await ShellWidgetHost.flushRetiredWork()
        }
        hosted.controller.updateNiriConfig(edgePeekShare: hosted.controller.edgePeekShare)
        hosted.controller.niriEngine?.liveHoverDelay = 0
        hosted.controller.mouseEventHandler.state.moveTap = try XCTUnwrap(
            CFMachPortCreate(kCFAllocatorDefault, nil, nil, nil)
        )
        let manager = hosted.manager
        hosted.controller.mouseEventHandler.pressedMouseButtonsProvider = { 0 }
        hosted.controller.mouseEventHandler.hostedWindowFrameProvider = {
            server.unreported[$0] ?? manager.frame(for: $0)
        }
        hosted.controller.axEventHandler.windowInfoProvider = { id in
            manager.window(withWindowNumber: Int(id)).map {
                WindowServerInfo(
                    id: id, pid: getpid(), level: 0, frame: ScreenCoordinateSpace.toWindowServer(rect: $0.frame)
                )
            }
        }
        let instances = try (0 ..< windows).map { _ in try hosted.open() }
        let drag = Drag(hosted: hosted, instances: instances, server: server)
        await drag.settle()
        await drag.relayout()
        try drag.assertWindowsStandInTheirPlaces("\(layout)")
        return drag
    }

    func testATitleBarDragMovesAnOwnWindowToAnotherPlace() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let before = try drag.order()
            let dragged = try drag.instance(before[0])
            let observed = drag.hosted.world.entry(for: before[0])?.observedState.frame
            let grip = try await drag.beginMove(of: dragged)
            for step in 2 ... 3 {
                try drag.move(grip, to: CGPoint(x: grip.grab.x + CGFloat(step) * titleBarInset, y: grip.grab.y))
                let shown = dragged.window.frame
                await drag.relayout()
                XCTAssertEqual(dragged.window.frame, shown, "\(layout): the layout pulled the window back")
            }
            XCTAssertEqual(
                drag.hosted.world.entry(for: before[0])?.observedState.frame, observed,
                "\(layout): a move under the mouse changed the workspace"
            )
            let target = try XCTUnwrap(drag.frames()[before[1]])
            let pointer = CGPoint(x: target.midX + target.width / 4, y: target.midY)
            try drag.move(grip, to: pointer)
            drag.drag(dragged, to: pointer)

            drag.release(at: pointer)
            await drag.settle()

            XCTAssertNotEqual(try drag.order()[0], before[0], "\(layout): the window went back")
            try drag.assertWindowsStandInTheirPlaces("\(layout)")
            XCTAssertNil(drag.handler.state.nativeTitleBarDrag, "\(layout)")
            XCTAssertTrue(drag.controller.axManager.frameLedger.forceApplyWindowIds.isEmpty, "\(layout)")
        }
    }

    func testTheLayoutFollowsADragBeforeAppKitHearsOfIt() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let before = try drag.order()
            let dragged = try drag.instance(before[0])
            let grip = drag.grip(dragged)
            let pointer = CGPoint(x: grip.grab.x + titleBarInset, y: grip.grab.y)
            drag.press(at: grip.grab)
            drag.drag(dragged, to: pointer)

            drag.windowServerMoves(dragged, to: grip.start.offsetBy(dx: titleBarInset, dy: 0))

            XCTAssertEqual(dragged.window.frame, grip.start)
            let state = drag.handler.state.nativeTitleBarDrag
            XCTAssertEqual(layout == .niri ? state?.liveDrag : state?.dwindleLiveDrag, true, "\(layout)")

            drag.release(at: pointer)
            await drag.settle()
            try drag.appKitReports(dragged)
            await drag.settle()

            XCTAssertEqual(try drag.order(), before, "\(layout)")
            try drag.assertWindowsStandInTheirPlaces("\(layout)")
        }
    }

    func testADragKeepsWhereTheTitleBarWasGrabbed() async throws {
        let drag = try await makeDrag(.niri)
        let dragged = try drag.instance(drag.order()[0])
        let start = dragged.window.frame
        let grab = CGPoint(x: start.minX + start.width / 4, y: start.maxY - titleBarInset)
        drag.press(at: grab)
        drag.handler.dispatchAnnotatedLeftMouseDragged(
            at: CGPoint(x: grab.x + titleBarInset, y: grab.y), windowIdUnderPointer: dragged.token.windowId
        )

        drag.windowServerMoves(dragged, to: start.offsetBy(dx: titleBarInset, dy: 0))

        XCTAssertEqual(drag.handler.liveDragSession?.referenceOffset, start.midX - grab.x)
    }

    func testAMoveOnlyAppKitReportedIsUndone() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let dragged = try drag.instance(drag.order()[0])
            let grip = drag.grip(dragged)
            let pointer = CGPoint(x: grip.grab.x + titleBarInset, y: grip.grab.y)
            drag.press(at: grip.grab)
            drag.drag(dragged, to: pointer)
            drag.hosted.moveNative(dragged, to: grip.start.offsetBy(dx: titleBarInset, dy: 0))

            drag.release(at: pointer)
            await drag.settle()

            XCTAssertEqual(dragged.window.frame, grip.start, "\(layout)")
        }
    }

    func testAMoveThatArrivesAfterTheReleaseIsUndone() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let before = try drag.order()
            let dragged = try drag.instance(before[0])
            let grip = drag.grip(dragged)
            let pointer = CGPoint(x: grip.grab.x + titleBarInset, y: grip.grab.y)
            drag.press(at: grip.grab)
            drag.drag(dragged, to: pointer)
            drag.release(at: pointer)
            await drag.settle()

            try drag.macOSSets(dragged, to: grip.start.offsetBy(dx: titleBarInset, dy: 0))
            await drag.settle()

            XCTAssertEqual(try drag.order(), before, "\(layout)")
            try drag.assertWindowsStandInTheirPlaces("\(layout)")
        }
    }

    func testALateMoveIsUndoneWhileAnotherDisplayAnimates() async throws {
        let drag = try await makeDrag(.niri)
        let moved = drag.instances[1]
        let place = moved.window.frame
        let niri = drag.controller.niriLayoutHandler
        niri.scrollAnimationByDisplay[drag.hosted.destinationMonitor.displayId] = drag.hosted.destination

        try drag.macOSSets(moved, to: place.offsetBy(dx: titleBarInset, dy: 0))
        niri.scrollAnimationByDisplay.removeAll()
        await drag.settle()

        XCTAssertEqual(moved.window.frame, place)
    }

    func testATitleBarDragOntoAWindowStacksBoth() async throws {
        let drag = try await makeDrag(.niri)
        let engine = try XCTUnwrap(drag.controller.niriEngine)
        let clock = DragClock()
        drag.handler.liveDragClock = { clock.now }
        let order = try drag.order()
        let grip = try await drag.beginMove(of: drag.instance(order[0]))
        let target = try XCTUnwrap(drag.frames()[order[1]])
        let pointer = CGPoint(x: target.midX, y: target.minY + target.height / 4)
        try drag.move(grip, to: pointer)
        clock.now += engine.liveCentreStackDelay
        drag.handler.liveDragSession?.hoverTimer?.fire()
        XCTAssertNotNil(engine.liveColumnMove?.landing)

        drag.release(at: pointer)
        await drag.settle()

        let column = try XCTUnwrap(engine.columns(in: drag.hosted.source).first { column in
            column.windowNodes.contains { $0.token == order[1] }
        })
        XCTAssertEqual(column.windowNodes.map(\.token), [order[0], order[1]])
        XCTAssertFalse(engine.isLiveStackDropPending(in: drag.hosted.source))
        try drag.assertWindowsStandInTheirPlaces("stacked")
    }

    func testATitleBarDragReachesTheOtherDisplay() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let dragged = drag.instances[1]
            let grip = try await drag.beginMove(of: dragged)
            let pointer = drag.hosted.destinationMonitor.frame.center
            try drag.move(grip, to: pointer)
            drag.drag(dragged, to: pointer)

            drag.release(at: pointer)
            await drag.settle()

            XCTAssertEqual(drag.hosted.world.workspace(for: dragged.token), drag.hosted.destination, "\(layout)")
            let place = try XCTUnwrap(drag.hosted.layoutFrames(in: drag.hosted.destination)[dragged.token])
            XCTAssertTrue(
                dragged.window.frame.approximatelyEqual(to: place, tolerance: FrameTolerance.frameWrite),
                "\(layout): \(dragged.window.frame) instead of \(place)"
            )
        }
    }

    func testAFlickOntoTheOtherDisplayMovesTheWindowThere() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let dragged = drag.instances[1]
            let grip = drag.grip(dragged)
            let pointer = drag.hosted.destinationMonitor.frame.center
            drag.press(at: grip.grab)
            drag.drag(dragged, to: pointer)
            drag.server.unreported[dragged.token] = grip.start.offsetBy(
                dx: pointer.x - grip.grab.x, dy: pointer.y - grip.grab.y
            )

            drag.release(at: pointer)
            await drag.settle()

            XCTAssertEqual(drag.hosted.world.workspace(for: dragged.token), drag.hosted.destination, "\(layout)")
        }
    }

    func testAPressInsideTheContentLeavesNothingBehind() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let pressed = try drag.instance(drag.order()[0])
            let content = pressed.window.frame.center
            let tap = drag.handler.state.moveTap
            drag.handler.state.moveTap = nil
            drag.press(at: content)
            drag.release(at: content)
            XCTAssertNil(drag.handler.state.nativeCrossDisplayMove, "\(layout) without the annotated tap")
            drag.handler.state.moveTap = tap
            drag.press(at: content)
            drag.handler.dispatchMouseDragged(at: CGPoint(x: content.x + titleBarInset, y: content.y))
            drag.release(at: content)
            XCTAssertNil(drag.handler.state.nativeCrossDisplayMove, "\(layout) without a drag target")
            for end in [
                content, CGPoint(x: content.x + titleBarInset, y: content.y),
                drag.hosted.destinationMonitor.frame.center
            ] {
                drag.press(at: content)
                if end != content { drag.drag(pressed, to: end) }
                drag.release(at: end)

                XCTAssertNil(drag.handler.state.nativeTitleBarDrag, "\(layout) \(end)")
                XCTAssertNil(drag.handler.state.nativeCrossDisplayMove, "\(layout) \(end)")
                XCTAssertFalse(drag.hasLayoutWork, "\(layout) \(end)")
            }
        }
    }

    private enum MouseUp: CaseIterable {
        case first
        case last
        case missed
    }

    func testAnEdgeDragResizesAnOwnWindow() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            for mouseUp in MouseUp.allCases {
                let message = "\(layout) mouse-up \(mouseUp)"
                let drag = try await makeDrag(layout)
                let resized = try drag.instance(drag.order()[0])
                let start = resized.window.frame
                drag.beginResize(of: resized, at: CGPoint(x: start.maxX - 1, y: start.midY))
                var frame = start
                for step in 1 ... 3 {
                    frame.size.width = start.width - CGFloat(step) * titleBarInset
                    drag.drag(resized, to: CGPoint(x: frame.maxX - 1, y: frame.midY))
                    try drag.macOSSets(resized, to: frame)
                    await drag.relayout()
                    XCTAssertEqual(resized.window.frame, frame, "\(message): the layout undid the resize")
                }

                let pointer = CGPoint(x: frame.maxX - 1, y: frame.midY)
                if mouseUp == .first {
                    drag.release(at: pointer)
                    XCTAssertFalse(drag.hasLayoutWork, "\(message): the release didn't wait for AppKit")
                }
                drag.endResize(of: resized)
                if mouseUp == .last { drag.release(at: pointer) }
                await drag.settle()

                let settled = try XCTUnwrap(drag.frames()[resized.token])
                XCTAssertEqual(settled.width, frame.width, accuracy: FrameTolerance.frameWrite, message)
                try drag.assertWindowsStandInTheirPlaces(message)
                XCTAssertNil(drag.handler.state.nativeTitleBarDrag, message)
            }
        }
    }

    func testMacOSTilingAnOwnWindowLeavesItsWidthAlone() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let drag = try await makeDrag(layout)
            let tiled = try drag.instance(drag.order()[0])
            let place = tiled.window.frame
            let half = place.insetBy(dx: -titleBarInset, dy: 0)
            drag.hosted.manager.windowWillStartLiveResize(
                drag.liveResize(tiled, NSWindow.willStartLiveResizeNotification)
            )
            try drag.macOSSets(tiled, to: half)
            await drag.relayout()
            XCTAssertEqual(tiled.window.frame, half, "\(layout): the layout fought macOS")

            drag.endResize(of: tiled)
            await drag.settle()

            XCTAssertEqual(tiled.window.frame, place, "\(layout)")
        }
    }

    func testAPartlyVisibleWindowKeepsItsNewWidthBeforeItScrollsIntoView() async throws {
        let drag = try await makeDrag(.niri)
        let screen = drag.hosted.sourceMonitor.frame
        try drag.hosted.select(drag.instances[0])
        await drag.settle()
        let neighbour = drag.instances[1]
        _ = try await drag.resizeRightEdge(of: neighbour, by: -neighbour.window.frame.width / 2)
        let clipped = drag.instances[2]
        let start = clipped.window.frame
        XCTAssertTrue(start.intersects(screen) && !screen.contains(start), "\(start) in \(screen)")
        let niri = drag.controller.niriLayoutHandler
        drag.controller.setAnimationsEnabled(true)
        drag.beginResize(of: clipped, at: CGPoint(x: start.minX + 1, y: start.midY))
        drag.hosted.manager.windowDidBecomeKey(
            drag.hosted.notification(clipped.window, name: NSWindow.didBecomeKeyNotification)
        )
        XCTAssertEqual(drag.handler.state.deferredClickScroll, clipped.token)
        var frame = start
        frame.origin.x -= titleBarInset
        frame.size.width += titleBarInset
        let pointer = CGPoint(x: frame.minX + 1, y: frame.midY)
        drag.drag(clipped, to: pointer)
        try drag.macOSSets(clipped, to: frame)

        drag.release(at: pointer)
        XCTAssertFalse(niri.hasScrollAnimation(for: drag.hosted.source), "the view scrolled before the resize ended")
        drag.endResize(of: clipped)

        XCTAssertTrue(niri.hasScrollAnimation(for: drag.hosted.source))
        XCTAssertNil(drag.handler.state.deferredClickScroll)
        niri.cancelAnimationMotion(for: drag.hosted.source)
        await drag.relayout()
        let settled = try XCTUnwrap(drag.frames()[clipped.token])
        XCTAssertEqual(settled.width, frame.width, accuracy: FrameTolerance.frameWrite)
        XCTAssertTrue(screen.contains(settled), "\(settled) in \(screen)")
    }

    func testAResizeTheSplitCannotTakePutsTheWindowBack() async throws {
        let drag = try await makeDrag(.dwindle, windows: 2)
        let resized = try drag.instance(drag.order()[0])
        for attempt in 1 ... 2 {
            let frame = try await drag.resizeRightEdge(of: resized, by: drag.hosted.sourceMonitor.frame.width)

            XCTAssertNotEqual(resized.window.frame, frame, "attempt \(attempt)")
            try drag.assertWindowsStandInTheirPlaces("attempt \(attempt)")
        }
    }

    func testAnOwnWriteAsksForNoSecondLayout() async throws {
        let drag = try await makeDrag(.niri)
        let events = drag.controller.axEventHandler
        for instance in drag.instances {
            let id = UInt32(instance.token.windowId)
            events.handleCGSEvent(.frameChanged(windowId: id))
            await events.frameObservations.byWindowId[id]?.task.value
        }

        XCTAssertFalse(drag.hasLayoutWork)
    }

    func testAUtilityIsLeftAloneWhileItsParentIsDragged() async throws {
        let hosted = try HostedManagementFixture(layout: .niri)
        addTeardownBlock { @MainActor in
            hosted.close()
            await ShellWidgetHost.flushRetiredWork()
        }
        let parent = try hosted.open()
        await WindowAdmissionTestSupport.drainLayoutRefreshes(hosted.controller)
        let utility = try await openHostedUtility(parent, fixture: hosted)
        let observed = hosted.world.entry(for: utility.token)?.observedState.frame
        let screen = hosted.sourceMonitor.visibleFrame
        var frame = utility.window.frame
        frame.origin.x = screen.maxX - frame.width / 2

        hosted.controller.axManager.beginNativeTitleBarDrag(for: parent.token)
        utility.window.setFrame(frame, display: false)
        hosted.manager.windowDidMove(hosted.notification(utility.window, name: NSWindow.didMoveNotification))
        hosted.manager.reconcileAttachedGeometry(in: hosted.source)
        XCTAssertEqual(utility.window.frame, frame)
        XCTAssertEqual(hosted.world.entry(for: utility.token)?.observedState.frame, observed)

        _ = hosted.controller.axManager.endNativeTitleBarDrag(for: parent.token)
        hosted.manager.reconcileAttachedGeometry(in: hosted.source)
        XCTAssertTrue(screen.contains(utility.window.frame))
    }

    func testADropOnAnotherDisplayKnowsTheAppsMinimumSize() async throws {
        let drag = try await makeDrag(.niri, windows: 1)
        let token = drag.instances[0].token
        let minimum = try XCTUnwrap(drag.hosted.world.entry(for: token)?.target.hostedMetadata).minimumSize

        let constraints = drag.controller.layoutRefreshController.destinationConstraints(
            for: token, on: drag.hosted.destinationMonitor
        )

        XCTAssertEqual(constraints.minSize, minimum)
    }
}
