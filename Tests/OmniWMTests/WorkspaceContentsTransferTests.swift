// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import OmniWMIPC
import XCTest

extension CrossDisplayDragTests {
    func testWorkspaceMenuMovesCompleteColumnsAndFloatingWindowsIntoPopulatedNiri() throws {
        let fixture = try makeFixture([.niri, .niri])
        let first = addWindow(1, to: fixture.source, fixture)
        let second = addWindow(2, to: fixture.source, fixture)
        let third = addWindow(3, to: fixture.source, fixture)
        try stack(second, onto: first, in: fixture.source, fixture)
        let resident = addWindow(4, to: fixture.target, fixture)
        let floating = addWindow(5, to: fixture.source, fixture)
        let manager = fixture.manager
        XCTAssertTrue(manager.setWindowMode(.floating, for: floating))
        let frame = CGRect(x: 120, y: 140, width: 300, height: 220)
        manager.updateFloatingGeometry(frame: frame, for: floating, referenceMonitor: fixture.monitors[0])
        manager.withEngineMutationScope(in: fixture.source) {
            fixture.niri.removeWindow(token: floating, in: fixture.source)
        }
        let columns = fixture.niri.columns(in: fixture.source)
        let original = fixture.columns(fixture.source)
        let modes = columns.map(\.displayMode)
        XCTAssertEqual(original.count, 2)

        fixture.controller.performWorkspaceBarMenuAction(
            .moveAllWindows(from: fixture.source, to: fixture.target), barMonitorId: fixture.monitors[0].id
        )

        XCTAssertTrue(manager.entries(in: fixture.source).isEmpty)
        XCTAssertEqual(fixture.columns(fixture.target), [[resident]] + original)
        XCTAssertEqual(fixture.niri.columns(in: fixture.target).dropFirst().map(\.displayMode), modes)
        XCTAssertEqual(
            Set(manager.entries(in: fixture.target).map(\.token)),
            [resident, first, second, third, floating]
        )
        XCTAssertEqual(manager.windowMode(for: floating), .floating)
        XCTAssertEqual(manager.floatingState(for: floating)?.referenceMonitorId, fixture.monitors[1].id)
        XCTAssertEqual(manager.floatingState(for: floating)?.lastFrame.size, frame.size)
        XCTAssertNil(fixture.niriNode(floating))

        let relocatedFrame = manager.floatingState(for: floating)?.lastFrame
        XCTAssertTrue(fixture.controller.niriLayoutHandler.stepLayoutHistory(.undo, in: fixture.target))
        XCTAssertEqual(fixture.columns(fixture.source), original)
        XCTAssertEqual(fixture.niri.columns(in: fixture.source).map(\.displayMode), modes)
        XCTAssertEqual(fixture.columns(fixture.target), [[resident]])
        XCTAssertEqual(Set(manager.entries(in: fixture.source).map(\.token)), [first, second, third])
        XCTAssertEqual(Set(manager.entries(in: fixture.target).map(\.token)), [resident, floating])
        XCTAssertEqual(manager.windowMode(for: floating), .floating)
        XCTAssertEqual(manager.floatingState(for: floating)?.referenceMonitorId, fixture.monitors[1].id)
        XCTAssertEqual(manager.floatingState(for: floating)?.lastFrame, relocatedFrame)
        XCTAssertNil(fixture.niriNode(floating))
    }

    func testWorkspaceIPCMovesAnIntactDwindleTreeAndGroupIntoEmptyAndOccupiedTargets() throws {
        for occupied in [false, true] {
            let fixture = try makeFixture([.dwindle, .dwindle])
            let moved = (1 ... 4).map { addWindow($0, to: fixture.source, fixture) }
            let existing = occupied ? [addWindow(5, to: fixture.target, fixture)] : []
            let origin = try XCTUnwrap(fixture.dwindle.root(for: fixture.source))
            fixture.manager.withEngineMutationScope(in: fixture.source) {
                XCTAssertTrue(fixture.dwindle.groupWindow(moved[1], into: moved[0], in: fixture.source))
                origin.kind = .split(orientation: .vertical, ratio: 1.3)
            }
            let groups = origin.collectAllLeaves().map { $0.tile?.members.map(\.token) }
            let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")
            let request = IPCWorkspaceRequest.moveWindows(target: .rawID("1"), destination: .rawID("2"))
            XCTAssertEqual(router.handle(request), .executed)
            let root = try XCTUnwrap(fixture.dwindle.root(for: fixture.target))
            let incoming = try XCTUnwrap(occupied ? root.secondChild() : root)
            XCTAssertEqual(incoming.splitOrientation, .vertical)
            XCTAssertEqual(incoming.splitRatio, 1.3)
            XCTAssertEqual(incoming.collectAllLeaves().map { $0.tile?.members.map(\.token) }, groups)
            XCTAssertEqual(fixture.dwindle.windowCount(in: fixture.source), 0)
            XCTAssertEqual(Set(fixture.manager.entries(in: fixture.target).map(\.token)), Set(existing + moved))
            for token in existing + moved {
                XCTAssertNotNil(fixture.dwindle.findNode(for: token, in: fixture.target))
            }
            XCTAssertEqual(router.handle(request), .noChange)
            XCTAssertTrue(fixture.controller.dwindleLayoutHandler.stepLayoutHistory(.undo, in: fixture.source))
            XCTAssertEqual(origin.collectAllLeaves().map { $0.tile?.members.map(\.token) }, groups)
            XCTAssertEqual(origin.splitRatio, 1.3)
            XCTAssertEqual(fixture.manager.entries(in: fixture.target).map(\.token), existing)
        }
    }

    func testWorkspaceMoveKeepsMixedLayoutGroupsTogetherAndInOrder() throws {
        for fromNiri in [true, false] {
            let fixture = try makeFixture(fromNiri ? [.niri, .dwindle] : [.dwindle, .niri])
            let first = addWindow(1, to: fixture.source, fixture)
            let second = addWindow(2, to: fixture.source, fixture)
            let third = addWindow(3, to: fixture.source, fixture)
            let resident = addWindow(4, to: fixture.target, fixture)
            if fromNiri {
                try stack(second, onto: first, in: fixture.source, fixture)
            } else {
                fixture.manager.withEngineMutationScope(in: fixture.source) {
                    XCTAssertTrue(fixture.dwindle.groupWindow(second, into: first, in: fixture.source))
                }
            }
            func tiles(_ id: WorkspaceDescriptor.ID) -> [[WindowToken]] {
                (fixture.dwindle.root(for: id)?.collectAllLeaves() ?? []).compactMap { $0.tile?.members.map(\.token) }
            }
            let original = fromNiri ? fixture.columns(fixture.source) : tiles(fixture.source)
            let expected = [[resident]] + original.map { Array($0.reversed()) }
            XCTAssertEqual(fixture.controller.workspaceNavigationHandler.moveAllWindows(
                from: fixture.source, to: fixture.target
            ), .executed)
            XCTAssertEqual(fromNiri ? tiles(fixture.target) : fixture.columns(fixture.target), expected)
            XCTAssertTrue(fixture.manager.entries(in: fixture.source).isEmpty)

            let controller = fixture.controller
            let undone = fromNiri
                ? controller.niriLayoutHandler.stepLayoutHistory(.undo, in: fixture.source)
                : controller.dwindleLayoutHandler.stepLayoutHistory(.undo, in: fixture.source)
            XCTAssertTrue(undone)
            XCTAssertEqual(fromNiri ? fixture.columns(fixture.source) : tiles(fixture.source), original)
            XCTAssertEqual(fromNiri ? tiles(fixture.target) : fixture.columns(fixture.target), [[resident]])
            XCTAssertEqual(Set(fixture.manager.entries(in: fixture.source).map(\.token)), [first, second, third])
            XCTAssertEqual(fixture.manager.entries(in: fixture.target).map(\.token), [resident])
        }
    }

    func testWorkspaceMoveRefusesNativeTitleBarDragsBeforeLiveMovementStarts() throws {
        let fixture = try makeFixture([.niri, .niri])
        let first = addWindow(1, to: fixture.source, fixture)
        let dragged = addWindow(2, to: fixture.source, fixture)
        let original = fixture.columns(fixture.source)
        let ax = fixture.controller.axManager
        ax.beginNativeTitleBarDrag(for: dragged)
        defer { _ = ax.endNativeTitleBarDrag(for: dragged) }

        XCTAssertEqual(fixture.controller.workspaceNavigationHandler.moveAllWindows(
            from: fixture.source, to: fixture.target
        ), .workspaceStateConflict)
        XCTAssertEqual(fixture.manager.workspace(for: first), fixture.source)
        XCTAssertEqual(fixture.manager.workspace(for: dragged), fixture.source)
        XCTAssertEqual(fixture.columns(fixture.source), original)
        XCTAssertTrue(fixture.manager.entries(in: fixture.target).isEmpty)
    }

    func testWorkspaceMoveAvailabilityExcludesScratchpadsAndIncludesFloatingWindows() throws {
        let fixture = try makeFixture([.niri, .niri])
        let controller = fixture.controller
        let member = addWindow(1, to: fixture.source, fixture)
        XCTAssertTrue(fixture.manager.setScratchpadMembership(member, to: 2))
        XCTAssertEqual(controller.workspaceBarWorkspaceMenuTarget(for: fixture.source)?.hasWindows, false)
        XCTAssertEqual(controller.workspaceNavigationHandler.moveAllWindows(
            from: fixture.source, to: fixture.target
        ), .noChange)

        let other = addWindow(2, to: fixture.source, fixture)
        XCTAssertEqual(controller.workspaceBarWorkspaceMenuTarget(for: fixture.source)?.hasWindows, true)
        XCTAssertTrue(fixture.manager.setWindowMode(.floating, for: other))
        XCTAssertEqual(controller.workspaceBarWorkspaceMenuTarget(for: fixture.source)?.hasWindows, true)
    }

    func testWorkspaceMoveDoesNotPartiallyTransferAnUnavailableWindowSet() throws {
        let fixture = try makeFixture([.niri, .niri])
        let navigation = fixture.controller.workspaceNavigationHandler
        XCTAssertEqual(navigation.moveAllWindows(from: fixture.source, to: fixture.target), .noChange)
        let first = addWindow(1, to: fixture.source, fixture)
        let second = addWindow(2, to: fixture.source, fixture)
        XCTAssertEqual(navigation.moveAllWindows(from: fixture.source, to: fixture.source), .noChange)
        XCTAssertEqual(navigation.moveAllWindows(from: fixture.source, to: WorkspaceDescriptor.ID()), .notFound)
        fixture.manager.setWindowMinimized(true, token: second)
        XCTAssertEqual(navigation.moveAllWindows(from: fixture.source, to: fixture.target), .workspaceStateConflict)
        XCTAssertEqual(fixture.manager.workspace(for: first), fixture.source)
        XCTAssertEqual(fixture.manager.workspace(for: second), fixture.source)
        XCTAssertTrue(fixture.manager.entries(in: fixture.target).isEmpty)
    }
}
