// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WelcomePracticeTests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1_200, height: 800)

    func testOnlyGoingToTheMarkedWindowCountsAsSwitching() throws {
        let desk = try makeDesk(columns: 3, inView: 2)
        desk.focus(0)
        desk.model.refresh(for: .focus)
        XCTAssertEqual(desk.model.neighbor?.spot.token, desk.windows[1].token)
        XCTAssertEqual(desk.model.neighbor?.direction, .right)

        desk.focus(2)
        desk.model.refresh(for: .focus)
        XCTAssertNil(desk.model.reached)

        desk.focus(0)
        desk.model.refresh(for: .focus)
        XCTAssertEqual(desk.model.neighbor?.spot.token, desk.windows[1].token)
        desk.focus(1)
        desk.model.refresh(for: .focus)
        XCTAssertEqual(desk.model.reached, desk.controller.windowName(of: desk.windows[1].token))
        XCTAssertNil(desk.model.neighbor)

        desk.focus(0)
        desk.model.refresh(for: .focus)
        XCTAssertEqual(desk.model.reached, desk.controller.windowName(of: desk.windows[0].token))
    }

    func testASwitchFromAFloatingWindowCountsOnceItArrives() throws {
        let desk = try makeDesk(columns: 2, inView: 2)
        let floating = WindowToken(pid: pid_t.max, windowId: Int(pid_t.max) - desk.windows.count - 1)
        _ = WindowAdmissionTestSupport.track(floating, in: desk.workspace, controller: desk.controller)
        XCTAssertTrue(desk.manager.setWindowMode(.floating, for: floating))
        try desk.focusInView(1)
        XCTAssertTrue(desk.manager.setManagedFocus(floating, in: desk.workspace))
        XCTAssertEqual(desk.manager.renderableFocusToken, floating)
        desk.model.refresh(for: .focus)
        let target = desk.windows[0].token
        XCTAssertEqual(desk.model.neighbor?.spot.token, target)

        XCTAssertTrue(desk.controller.niriLayoutHandler.focusNeighbor(direction: .left))
        XCTAssertNotEqual(desk.manager.renderableFocusToken, target)
        desk.model.refresh(for: .focus)
        XCTAssertEqual(desk.model.neighbor?.spot.token, target)
        XCTAssertNil(desk.model.reached)

        let request = try XCTUnwrap(desk.controller.intentLedger.activeManagedRequest)
        XCTAssertTrue(desk.manager.confirmManagedFocus(
            target, in: desk.workspace, activateWorkspaceOnMonitor: false, requestId: request.requestId
        ))
        XCTAssertEqual(desk.manager.renderableFocusToken, target)
        desk.model.refresh(for: .focus)
        XCTAssertEqual(desk.model.reached, desk.controller.windowName(of: target))
    }

    func testClosingTheWindowInFrontDoesNotCountAsSwitching() throws {
        let desk = try makeDesk(columns: 2, inView: 2)
        desk.focus(0)
        desk.model.refresh(for: .focus)
        XCTAssertEqual(desk.model.neighbor?.spot.token, desk.windows[1].token)

        let closed = desk.windows[0].token
        XCTAssertNotNil(desk.manager.removeWindow(pid: closed.pid, windowId: closed.windowId))
        desk.focus(1)
        desk.model.refresh(for: .focus)

        XCTAssertNil(desk.model.reached)
    }

    func testDroppingOnTheMarkEndsTheStepOnceItIsLetGo() throws {
        for (dragged, goal) in [(0, Direction.right), (1, .left)] {
            for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 0.5)] {
                let desk = try makeDesk(columns: 2, inView: 2)
                try desk.focusInView(dragged)
                desk.model.refresh(for: .move)
                let move = try XCTUnwrap(desk.model.move)
                XCTAssertEqual(move.window.token, desk.windows[dragged].token)
                XCTAssertEqual(move.goal, goal)

                desk.pointer.isDown = true
                try desk.drag(dragged, to: move.target.point(at: corner))
                desk.model.refresh(for: .move)
                XCTAssertTrue(desk.model.isHeld)
                XCTAssertEqual(desk.model.move, move)
                XCTAssertFalse(desk.model.hasMoved)

                desk.pointer.isDown = false
                desk.model.refresh(for: .move)
                XCTAssertTrue(desk.model.hasMoved, "\(goal) \(corner)")
                XCTAssertNil(desk.model.move)
            }
        }
    }

    func testStackingTheWindowsAsksForTheOtherSideAgain() throws {
        let desk = try makeDesk(columns: 2, inView: 2)
        desk.focus(0)
        desk.model.refresh(for: .move)
        let place = try XCTUnwrap(desk.model.move).place

        try desk.drag(0, to: place.frame.center)
        desk.model.refresh(for: .move)

        XCTAssertEqual(desk.controller.niriEngine?.columns(in: desk.workspace).count, 1)
        XCTAssertFalse(desk.model.hasMoved)
        XCTAssertEqual(desk.model.move?.goal, .right)
    }

    func testTheMarkMeansItsSideInTheSplitsToo() {
        for frame in [CGRect(x: 40, y: 20, width: 1_250, height: 1_360), CGRect(
            x: 0,
            y: 0,
            width: 1_070,
            height: 480
        )] {
            for goal in [Direction.left, .right, .up, .down] {
                let target = WelcomePracticeModel.target(in: frame, toward: goal)
                XCTAssertTrue(frame.contains(target))
                for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)] {
                    let inside = target.insetBy(dx: target.width / 100, dy: target.height / 100).point(at: corner)
                    XCTAssertEqual(WindowMoveGeometry.insertionDirection(at: inside, in: frame), goal, "\(corner)")
                }
            }
        }
    }

    func testSwitchingWindowsIsNoMove() throws {
        let desk = try makeDesk(columns: 3, inView: 2)
        for index in [0, 1, 0] {
            desk.focus(index)
            desk.model.refresh(for: .move)
            XCTAssertEqual(desk.model.move?.window.token, desk.windows[index].token)
            XCTAssertFalse(desk.model.hasMoved)
        }
    }

    func testAMoveNeedsASecondWindow() throws {
        let desk = try makeDesk(columns: 1, inView: 1)
        desk.focus(0)
        desk.model.refresh(for: .move)
        XCTAssertNil(desk.model.move)
        XCTAssertFalse(desk.model.hasMoved)
    }

    func testTurningBackBeforeOverviewOpensDoesNotFinishPractice() throws {
        let desk = try makeDesk(columns: 1, inView: 1)
        desk.model.noteOverview(.opening)
        desk.model.noteOverview(.closing(targetWindow: nil))
        desk.model.noteOverview(.closed)
        XCTAssertFalse(desk.model.hasSeenOverview)
    }

    func testOverviewCountsOnceItHasBeenOpenAndIsClosedAgain() throws {
        let desk = try makeDesk(columns: 2, inView: 2)
        desk.model.noteOverview(.closed)
        XCTAssertFalse(desk.model.hasSeenOverview)
        desk.model.noteOverview(.open)
        XCTAssertFalse(desk.model.hasSeenOverview)
        desk.model.noteOverview(.closing(targetWindow: nil))
        desk.model.noteOverview(.opening)
        desk.model.noteOverview(.open)
        XCTAssertFalse(desk.model.hasSeenOverview)
        desk.model.noteOverview(.closed)
        XCTAssertTrue(desk.model.hasSeenOverview)
    }

    func testTheMarkFollowsTheLayoutsOwnFocusKeys() throws {
        for direction in [Direction.left, .right, .up, .down] {
            for index in 0 ..< 3 {
                let desk = try makeDesk(columns: 3, inView: 3)
                desk.focus(index)
                let expected = desk.model.display.destination(of: direction)

                let moved = desk.controller.niriLayoutHandler.focusNeighbor(direction: direction)

                XCTAssertEqual(moved, expected != nil, "\(direction) \(index)")
                let selected = desk.manager.niriViewportState(for: desk.workspace).selectedNodeId
                if let expected {
                    XCTAssertEqual(desk.windows.first { $0.id == selected }?.token, expected, "\(direction) \(index)")
                }
            }
        }
    }

    func testTheHandleTakesTheTallestGapNextToTheMiddle() {
        let gap: CGFloat = 30, width = (display.width - 2 * gap) / 3, height = (display.height - gap) / 2
        let columns = (0 ..< 3).map { index in
            CGRect(x: CGFloat(index) * (width + gap), y: 0, width: width, height: display.height)
        }
        let halves = [0, height + gap].map { CGRect(x: columns[2].minX, y: $0, width: width, height: height) }
        let first = CGRect(x: columns[0].maxX, y: 0, width: gap, height: display.height)
        let second = first.offsetBy(dx: width + gap, dy: 0)
        func largest(_ frames: [CGRect], near column: Int) -> WelcomePracticeModel.Gap? {
            WelcomePracticeModel.largestGap(between: frames, around: columns[column].center)
        }

        XCTAssertEqual(largest(columns, near: 0), .init(frame: first, isBetweenRows: false))
        XCTAssertEqual(largest(columns, near: 2), .init(frame: second, isBetweenRows: false))
        XCTAssertEqual(largest(Array(columns.prefix(2)) + halves, near: 2), .init(frame: first, isBetweenRows: false))
        XCTAssertEqual(largest(halves, near: 0), .init(
            frame: CGRect(x: halves[0].minX, y: halves[0].maxY, width: width, height: gap), isBetweenRows: true
        ))
        XCTAssertNil(largest([columns[0]], near: 0))
    }

    func testTheArrowPointsAtTheButtonAndStaysOnTheDisplay() {
        for x in [display.minX, display.midX, display.maxX - 24] {
            for y in [display.minY, display.maxY - 30] {
                let button = CGRect(x: x, y: y, width: 24, height: 30)
                let place = WelcomePointer.place(beside: button, in: display)
                XCTAssertTrue(display.contains(place.frame), "\(button)")
                XCTAssertFalse(place.frame.intersects(button), "\(button)")
                XCTAssertEqual(place.pointsUp, y > display.midY, "\(button)")
                XCTAssertTrue((0 ... WelcomePointer.size.width).contains(place.tip), "\(button)")
            }
        }
        let middle = CGRect(x: display.midX, y: display.maxY - 30, width: 24, height: 30)
        let place = WelcomePointer.place(beside: middle, in: display)
        XCTAssertEqual(place.frame.minX + place.tip, middle.midX)
    }

    func testColorsHaveTheNamesPeopleUse() {
        for color in WelcomeDesk.colors {
            XCTAssertEqual(color.dark.name, color.name)
            if color.name != "white" { XCTAssertEqual(color.light.name, color.name) }
        }
    }

    private final class Pointer {
        var isDown = false
    }

    @MainActor private struct Desk {
        let controller: WMController
        let workspace: WorkspaceDescriptor.ID
        let windows: [NiriWindow]
        let model: WelcomePracticeModel
        let pointer: Pointer

        func drag(_ index: Int, to point: CGPoint) throws {
            let engine = try XCTUnwrap(controller.niriEngine)
            let context = try XCTUnwrap(controller.mouseEventHandler.liveColumnContext(for: workspace))
            var state = manager.niriViewportState(for: workspace), time: TimeInterval = 0
            engine.isMutationSanctioned = true
            defer { engine.isMutationSanctioned = false }
            XCTAssertTrue(engine.liveColumnMoveBegin(
                windowId: windows[index].id, windowToken: windows[index].token, pullsTab: false, context: context,
                state: &state
            ))
            var step = engine.liveColumnMoveUpdate(cursor: point, at: time, context: context, state: &state)
            while let deadline = step.hoverDeadline, deadline > time {
                if step.changesLayout { engine.liveColumnMoveSettled() }
                time = deadline
                step = engine.liveColumnMoveUpdate(cursor: point, at: time, context: context, state: &state)
            }
            if step.changesLayout { engine.liveColumnMoveSettled() }
            XCTAssertTrue(engine.liveColumnMoveEnd(releasedAt: point, context: context, state: &state))
            if engine.isLiveStackDropPending(in: workspace) {
                XCTAssertTrue(engine.liveStackDropFinish(context: context, state: &state))
            }
            manager.updateNiriViewportState(state, for: workspace)
        }

        var manager: WorkspaceManager {
            controller.workspaceManager
        }

        func focusInView(_ index: Int) throws {
            let engine = try XCTUnwrap(controller.niriEngine)
            let context = try XCTUnwrap(controller.mouseEventHandler.liveColumnContext(for: workspace))
            var state = manager.niriViewportState(for: workspace)
            let strip = engine.liveColumnStrip(context: context, state: state)
            state.jumpOffset(to: state.viewOffset + strip[state.activeColumnIndex].minX - strip[index].minX)
            manager.updateNiriViewportState(state, for: workspace)
            focus(index)
        }

        func focus(_ index: Int) {
            var state = manager.niriViewportState(for: workspace)
            state.activeColumnIndex = index
            state.selectedNodeId = windows[index].id
            manager.updateNiriViewportState(state, for: workspace)
            _ = manager.setManagedFocus(windows[index].token, in: workspace)
        }
    }

    private func makeDesk(columns: Int, inView: CGFloat) throws -> Desk {
        let controller = InputControllerTestSupport.controller(for: self)
        controller.motionPolicy.animationsEnabled = false
        let monitor = Monitor(
            id: .init(displayId: 432), displayId: 432, frame: display, visibleFrame: display, hasNotch: false,
            name: "Practice"
        )
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        _ = manager.setActiveWorkspace(workspace, on: monitor.id)
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        let area = controller.niriInteractionGeometry(for: monitor)
        let span = (area.workingFrame.width - area.innerGap * (inView + 1)) / inView
        var windows: [NiriWindow] = []
        for id in 1 ... columns {
            let token = WindowToken(pid: pid_t.max, windowId: Int(pid_t.max) - id)
            _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
            windows.append(engine.addWindow(token: token, to: workspace, afterSelection: windows.last?.id))
        }
        for column in engine.columns(in: workspace) {
            column.width = .fixed(span)
            column.cachedWidth = span
        }
        manager.updateNiriViewportState(
            ViewportState(activeColumnIndex: 0, viewOffset: -area.innerGap, selectedNodeId: windows[0].id),
            for: workspace
        )
        controller.layoutRefreshController.resetState()
        let pointer = Pointer()
        return Desk(
            controller: controller, workspace: workspace, windows: windows,
            model: WelcomePracticeModel(
                display: WelcomeDisplay(monitor, of: controller), setup: WelcomeSetup(settings: controller.settings),
                isDragging: { pointer.isDown }
            ),
            pointer: pointer
        )
    }
}

extension CGRect {
    fileprivate func point(at share: CGPoint) -> CGPoint {
        CGPoint(x: minX + width * share.x, y: minY + height * share.y)
    }
}
