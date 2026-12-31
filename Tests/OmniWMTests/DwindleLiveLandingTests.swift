// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class DwindleLiveLandingTests: XCTestCase {
    private struct Desk {
        let engine = DwindleLayoutEngine()
        let workspace = WorkspaceDescriptor.ID()
        let screen = CGRect(x: 12, y: 12, width: 2536, height: 1384)
        let mail = WindowToken(pid: 932, windowId: 1)
        let requests = WindowToken(pid: 932, windowId: 2)
        let flights = WindowToken(pid: 932, windowId: 3)
        let music = WindowToken(pid: 932, windowId: 4)

        init() {
            engine.settings.innerGap = 12
            let tiles = [mail, requests, flights, music]
            for (token, side) in zip(tiles, [Direction.right, .right, .down, .right]) {
                _ = engine.setPreselection(side, in: workspace)
                _ = engine.addWindow(token: token, to: workspace, activeWindowFrame: nil)
                _ = solve()
            }
        }

        func solve() -> [WindowToken: CGRect] {
            engine.calculateLayout(for: workspace, screen: screen)
        }

        func start() throws {
            let source = try XCTUnwrap(solve()[mail])
            XCTAssertTrue(engine.liveMoveBegin(token: mail, startLocation: source.center, in: workspace))
            XCTAssertEqual(engine.liveLanding, DragLanding(
                token: mail, workspaceId: workspace, place: .home, frame: source
            ))
        }

        func select(_ point: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertFalse(engine.liveMoveHoldsTarget(at: point), file: file, line: line)
            XCTAssertTrue(engine.liveMoveUpdate(
                currentLocation: point, at: 0, workspaceFrame: screen
            ), file: file, line: line)
            XCTAssertTrue(engine.liveMoveHoldsTarget(at: point), file: file, line: line)
        }
    }

    func testAnEdgeWhereTheDragBeginsCountsOnlyWhenPushedTowards() throws {
        let desk = Desk()
        let edge = desk.engine
        let inside: CGFloat = 14
        for side in [Direction.up, .down, .left, .right] {
            func point(from distance: CGFloat, along: CGFloat = 0) -> CGPoint {
                switch side {
                case .up: CGPoint(x: desk.screen.midX + along, y: desk.screen.maxY - distance)
                case .down: CGPoint(x: desk.screen.midX + along, y: desk.screen.minY + distance)
                case .left: CGPoint(x: desk.screen.minX + distance, y: desk.screen.midY + along)
                case .right: CGPoint(x: desk.screen.maxX - distance, y: desk.screen.midY + along)
                }
            }
            let grab = point(from: inside), along: CGFloat = 60
            XCTAssertEqual(edge.workspaceEdgeDirection(at: grab, in: desk.screen, from: nil), side)
            for distance in [inside / 2 + 1, inside, inside + 6] {
                XCTAssertNil(edge.workspaceEdgeDirection(
                    at: point(from: distance, along: along), in: desk.screen, from: grab
                ))
            }
            XCTAssertEqual(edge.workspaceEdgeDirection(
                at: point(from: inside / 2, along: along), in: desk.screen, from: grab
            ), side)
            XCTAssertEqual(edge.workspaceEdgeDirection(
                at: point(from: inside, along: along), in: desk.screen, from: desk.screen.center
            ), side)
        }
    }

    func testLiftingAWindowAtTheTopOfTheScreenRearrangesNothing() throws {
        let desk = Desk()
        let source = try XCTUnwrap(desk.solve()[desk.mail])
        let grab = CGPoint(x: source.midX, y: source.maxY - 14)
        XCTAssertTrue(desk.engine.liveMoveBegin(token: desk.mail, startLocation: grab, in: desk.workspace))
        XCTAssertFalse(desk.engine.liveMoveUpdate(
            currentLocation: CGPoint(x: grab.x + 40, y: grab.y - 6), at: 0, workspaceFrame: desk.screen
        ))
        XCTAssertEqual(desk.engine.liveLanding?.place, .home)
        desk.select(CGPoint(x: grab.x + 40, y: desk.screen.maxY - 2))
        XCTAssertEqual(desk.engine.liveLanding?.place, .side(.up))
    }

    func testFiveChoicesUseTheEntryTreeEvenWhenRemovingTheSourceExpandsTheTarget() throws {
        let desk = Desk()
        let target = try XCTUnwrap(desk.solve()[desk.requests])
        try desk.start()
        let choices: [Direction?] = [.left, nil, .up, .down, .right, nil]
        for side in choices {
            let point = WindowMoveGeometry.targetFrame(in: target, direction: side).center
            desk.select(point)
            let expected = Desk()
            let place: DragLanding.Place
            if let side {
                XCTAssertTrue(expected.engine.insertLeafTile(
                    of: expected.mail, beside: expected.requests, direction: side, in: expected.workspace
                ))
                place = .beside(desk.requests, side)
            } else {
                XCTAssertTrue(expected.engine.swapLeafTiles(
                    of: expected.mail, and: expected.requests, in: expected.workspace
                ))
                place = .swap(desk.requests)
            }
            let frames = expected.solve()
            XCTAssertEqual(desk.solve(), frames)
            XCTAssertEqual(desk.engine.liveLanding, DragLanding(
                token: desk.mail, workspaceId: desk.workspace, place: place, frame: try XCTUnwrap(frames[desk.mail])
            ))
            XCTAssertFalse(desk.engine.liveMoveUpdate(currentLocation: point, at: 0, workspaceFrame: desk.screen))
        }
        let end = desk.solve()
        XCTAssertEqual(desk.engine.liveMoveEnd(), desk.workspace)
        XCTAssertNil(desk.engine.liveLanding)
        XCTAssertNotNil(desk.engine.stepLayoutHistory(.undo, in: desk.workspace))
        XCTAssertEqual(desk.solve(), Desk().solve())
        XCTAssertNil(desk.engine.stepLayoutHistory(.undo, in: desk.workspace))
        XCTAssertNotNil(desk.engine.stepLayoutHistory(.redo, in: desk.workspace))
        XCTAssertEqual(desk.solve(), end)
    }

    func testCenterReachedFromEitherSideStaysChosenThroughOnePointOfJitter() throws {
        for direction in [Direction.left, .right, .up, .down] {
            let desk = Desk()
            let start = desk.solve()
            let target = try XCTUnwrap(start[desk.requests])
            try desk.start()
            let side = WindowMoveGeometry.targetFrame(in: target, direction: direction).center
            desk.select(side)
            _ = desk.solve()
            let dx = (side.x - target.midX).sign == .minus ? -1.0 : 1.0
            let dy = (side.y - target.midY).sign == .minus ? -1.0 : 1.0
            let middle = CGPoint(x: target.midX + dx, y: target.midY + dy)
            desk.select(middle)
            _ = desk.solve()
            XCTAssertEqual(desk.engine.liveLanding?.place, .swap(desk.requests))
            var inside = target.center
            var outside = side
            while hypot(inside.x - outside.x, inside.y - outside.y) > 1 {
                let point = CGPoint(x: (inside.x + outside.x) / 2, y: (inside.y + outside.y) / 2)
                if WindowMoveGeometry.insertionDirection(at: point, in: target) == nil {
                    inside = point
                } else {
                    outside = point
                }
            }
            XCTAssertTrue(desk.engine.liveMoveHoldsTarget(at: outside))
            desk.select(side)
            XCTAssertTrue(desk.engine.liveMoveHoldsTarget(at: inside))
            XCTAssertEqual(desk.engine.liveMoveCancel(at: 0), desk.workspace)
            XCTAssertEqual(desk.solve(), start)
            XCTAssertNil(desk.engine.liveLanding)
            XCTAssertEqual(desk.engine.layoutHistoryCounts(in: desk.workspace).undo, 0)
        }
    }

    func testRetargetingOnTheNextTileKeepsTheFirstSwapAndCancelRevertsBoth() throws {
        let desk = Desk()
        let initial = desk.solve()
        try desk.start()
        desk.select(try XCTUnwrap(initial[desk.requests]).center)
        let second = try XCTUnwrap(desk.solve()[desk.music])
        desk.select(WindowMoveGeometry.targetFrame(in: second, direction: .up).center)
        _ = desk.solve()
        desk.select(second.center)
        var expected = initial
        expected[desk.mail] = initial[desk.music]
        expected[desk.requests] = initial[desk.mail]
        expected[desk.music] = initial[desk.requests]
        XCTAssertEqual(desk.solve(), expected)
        XCTAssertEqual(desk.engine.liveLanding?.place, .swap(desk.music))
        XCTAssertEqual(desk.engine.liveMoveCancel(at: 0), desk.workspace)
        XCTAssertEqual(desk.solve(), initial)
    }
}

extension DwindleLiveTitleBarDragTests {
    func testNativeSideThenCenterUsesTheSolvedContentFrameOfTheGroup() throws {
        let fixture = try makeFixture()
        let target = try XCTUnwrap(fixture.expectedFrames(swapped: false)[fixture.neighbor])
        let group = try XCTUnwrap(fixture.engine.tile(containing: fixture.dragged, in: fixture.workspaceId))
        try fixture.begin()
        fixture.move(to: WindowMoveGeometry.targetFrame(in: target, direction: .left).center)
        XCTAssertEqual(fixture.engine.liveLanding?.place, .home)
        fixture.move(to: target.center)
        fixture.assertLayout(swapped: true)
        XCTAssertTrue(fixture.engine.tile(containing: fixture.dragged, in: fixture.workspaceId) === group)
        XCTAssertEqual(fixture.engine.liveLanding, DragLanding(
            token: fixture.dragged,
            workspaceId: fixture.workspaceId, place: .swap(fixture.neighbor),
            frame: try XCTUnwrap(fixture.expectedFrames(swapped: true)[fixture.dragged])
        ))
        try fixture.release(at: target.center, swapped: true)
        fixture.assertHistory(undo: 1, redo: 0)
        XCTAssertNil(fixture.engine.liveLanding)
    }

    func testPullOneTabAcrossItsOriginalGroupAndReturnItWithoutHistory() throws {
        let fixture = try makeTabPullFixture()
        let original = fixture.contentFrame(index: 0, grouped: true)
        let first = WindowMoveGeometry.targetFrame(in: original, direction: .left).center
        let area = fixture.controller.insetWorkingFrame(for: fixture.base.monitor)
        XCTAssertNil(fixture.engine.workspaceEdgeDirection(at: first, in: area, from: nil))
        _ = try fixture.begin(at: first)
        XCTAssertEqual(fixture.engine.liveLanding?.place, .beside(fixture.kept, .left))
        for side in [nil, Direction.right, .down, .up, nil] {
            let point = WindowMoveGeometry.targetFrame(in: original, direction: side).center
            fixture.move(to: point)
            let place = side.map { DragLanding.Place.beside(fixture.kept, $0) } ?? .home
            XCTAssertEqual(fixture.engine.liveLanding?.place, place)
            if side == nil {
                XCTAssertEqual(fixture.engine.liveLanding?.frame, original)
                XCTAssertEqual(fixture.base.order().first, [fixture.kept, fixture.pulled])
            } else {
                XCTAssertEqual(
                    fixture.engine.tile(containing: fixture.pulled, in: fixture.workspaceId)?.members.count,
                    1
                )
            }
        }
        fixture.release(at: original.center)
        fixture.assertLayout(joined: false)
        fixture.base.assertHistory(undo: 0, redo: 0)
    }

    func testPullOneTabThenAlternateBetweenJoiningAndSplittingTheSameTile() throws {
        let fixture = try makeTabPullFixture()
        let start = try fixture.begin()
        let area = fixture.controller.insetWorkingFrame(for: fixture.base.monitor)
        XCTAssertEqual(fixture.engine.workspaceEdgeDirection(at: start, in: area, from: nil), .left)
        XCTAssertEqual(fixture.engine.liveLanding?.place, .side(.left))
        let target = try XCTUnwrap(fixture.engine.currentFrames(in: fixture.workspaceId)[fixture.fourth])
        for side in [nil, Direction.down, nil, .left] {
            let point = WindowMoveGeometry.targetFrame(in: target, direction: side).center
            fixture.move(to: point)
            let place = side.map { DragLanding.Place.beside(fixture.fourth, $0) } ?? .tab(fixture.fourth)
            let visible = side == nil ? fixture.fourth : fixture.pulled
            let frame = try XCTUnwrap(fixture.engine.currentFrames(in: fixture.workspaceId)[visible])
            XCTAssertEqual(fixture.engine.liveLanding, DragLanding(
                token: fixture.pulled, workspaceId: fixture.workspaceId, place: place, frame: frame
            ))
            XCTAssertEqual(
                fixture.engine.tile(containing: fixture.fourth, in: fixture.workspaceId)?.members.map(\.token),
                side == nil ? [fixture.target, fixture.fourth, fixture.pulled] : [fixture.target, fixture.fourth]
            )
        }
        fixture.cancel(at: target.center)
        fixture.assertLayout(joined: false)
        fixture.base.assertHistory(undo: 0, redo: 0)
    }
}
