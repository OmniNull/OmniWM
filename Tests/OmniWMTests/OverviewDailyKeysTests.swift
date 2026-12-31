// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewDailyKeysTests: XCTestCase {
    func testMoveKeysGroupAndSwapTheChosenDwindleWindowAsTheyDoOutside() async throws {
        let stage = try OverviewStage(self, rooms: [.niri(windows: 1), .dwindle(windows: 2)])
        let engine = try XCTUnwrap(stage.controller.dwindleEngine)
        let workspace = stage.workspaces[1], chosen = stage.handles[1][0], other = stage.handles[1][1]
        func frame(_ handle: WindowHandle) throws -> CGRect {
            try XCTUnwrap(engine.tileFrame(for: handle.id, in: workspace))
        }
        stage.controller.layoutRefreshController.requestImmediateRelayout(
            reason: .overviewMutation, affectedWorkspaceIds: [workspace]
        )
        await stage.settle()
        let before = try (chosen: frame(chosen), other: frame(other))
        let direction: Direction = before.chosen.midX < before.other.midX ? .right : .left
        stage.projection.setSelectedWindowHandle(chosen)

        XCTAssertEqual(stage.input.handleHotkeyCommand(.moveColumn(direction)), .handled)
        await stage.settle()
        XCTAssertEqual(try frame(chosen), before.other)
        XCTAssertEqual(try frame(other), before.chosen)
        stage.overview.stepBack(redo: false)
        await stage.settle()
        XCTAssertEqual(try frame(chosen), before.chosen)

        XCTAssertEqual(stage.input.handleHotkeyCommand(.move(direction)), .handled)
        await stage.settle()
        XCTAssertEqual(engine.tileSnapshot(for: chosen.id, in: workspace)?.members.count, 2)
        XCTAssertEqual(stage.projection.selectedWindowHandle, chosen)
        XCTAssertEqual(try stage.layout().tabMembers(for: chosen).count, 2)
        stage.overview.stepBack(redo: false)
        await stage.settle()
        XCTAssertEqual(engine.tileSnapshot(for: chosen.id, in: workspace)?.members.count, 1)
        XCTAssertEqual(try frame(chosen), before.chosen)
        guard case .open = stage.overview.state else { return XCTFail("Overview closed") }
    }

    func testAKeyThatMovesNothingLeavesNothingToTakeBack() async throws {
        let stage = try OverviewStage(self, rooms: [.dwindle(windows: 1)])
        stage.projection.setSelectedWindowHandle(stage.handles[0][0])
        for command in [HotkeyCommand.move(.right), .moveColumn(.right)] {
            XCTAssertEqual(stage.input.handleHotkeyCommand(command), .handled)
            await stage.settle()
        }
        XCTAssertNil(stage.overview.stepPlacementHistory(redo: false))
    }

    func testAWindowGoesToAnotherWorkspaceAndBackWithTheUsualKeys() async throws {
        let stage = try OverviewStage(self, rooms: [.niri(windows: 2), .dwindle(windows: 1), .niri(windows: 0)])
        let chosen = stage.handles[0][1]
        stage.projection.setSelectedWindowHandle(chosen)
        for (key, room) in [(1, 1), (2, 2)] {
            XCTAssertEqual(stage.input.handleHotkeyCommand(.workspace(.moveTo(key))), .handled)
            await stage.settle()
            XCTAssertEqual(stage.manager.workspace(for: chosen.id), stage.workspaces[room])
            XCTAssertEqual(stage.projection.selectedWindowHandle, chosen)
        }
        for room in [1, 0] {
            stage.overview.stepBack(redo: false)
            await stage.settle()
            XCTAssertEqual(stage.manager.workspace(for: chosen.id), stage.workspaces[room])
        }
    }
}
