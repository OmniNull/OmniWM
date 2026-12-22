// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class WindowProjectionExclusionTests: XCTestCase {
    private func fixture() throws -> NiriGatherFixture {
        let display = NiriGatherFixture.monitor(displayId: 1)
        return try NiriGatherFixture(
            prefix: "ProjectionExclusions", monitors: [display],
            workspaces: [
                .init(name: "1", monitor: display),
                .init(name: "2", layoutType: .dwindle, monitor: display)
            ]
        )
    }

    func testHiddenAndSuppressedTilesDriveBothProjectionsWithoutClearingForeignExclusions() throws {
        let fixture = try fixture()
        let manager = fixture.manager
        let source = fixture.workspace("1")
        let dwindle = try XCTUnwrap(fixture.controller.dwindleEngine)
        fixture.add([1, 2], to: source)
        let app = fixture.token(1)
        let minimized = fixture.token(2)
        let foreign = fixture.token(3)
        func check(_ expected: Set<WindowToken>, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(fixture.engine.projectionExclusions(in: source), expected, file: file, line: line)
            XCTAssertEqual(dwindle.excludedTokens(in: source), expected.union([foreign]), file: file, line: line)
        }
        manager.withEngineMutationScope(in: source) {
            dwindle.setExcludedTokens([foreign, minimized], in: source)
        }
        manager.setAppHidden(true, pid: app.pid, source: .ax)
        check([app])
        XCTAssertTrue(manager.setWindowMinimized(true, token: minimized))
        check([app, minimized])
        manager.setAppHidden(false, pid: app.pid, source: .ax)
        check([minimized])
        XCTAssertTrue(manager.setWindowMinimized(false, token: minimized))
        check([])
        XCTAssertTrue(manager.setWindowNativeWithdrawn(true, token: app))
        check([app])
        XCTAssertTrue(manager.setWindowNativeWithdrawn(false, token: app))
        check([])
    }

    func testRetilingAndMovingAHiddenWindowUseTheCurrentWorkspaceAndMode() throws {
        let fixture = try fixture()
        let manager = fixture.manager
        let source = fixture.workspace("1")
        let destination = fixture.workspace("2")
        let dwindle = try XCTUnwrap(fixture.controller.dwindleEngine)
        fixture.add([1, 2], to: source)
        let moving = fixture.token(1)
        XCTAssertTrue(manager.setWindowMode(.floating, for: moving))
        manager.setAppHidden(true, pid: moving.pid, source: .ax)
        XCTAssertTrue(fixture.engine.projectionExclusions(in: source).isEmpty)
        XCTAssertTrue(dwindle.excludedTokens(in: source).isEmpty)
        XCTAssertTrue(manager.setWindowMode(.tiling, for: moving))
        XCTAssertEqual(fixture.engine.projectionExclusions(in: source), [moving])
        XCTAssertEqual(dwindle.excludedTokens(in: source), [moving])
        manager.setWorkspace(for: moving, to: destination)
        XCTAssertEqual(manager.workspace(for: moving), destination)
        XCTAssertEqual(fixture.engine.projectionExclusions(in: destination), [moving])
        XCTAssertEqual(dwindle.excludedTokens(in: destination), [moving])
        manager.setAppHidden(false, pid: moving.pid, source: .ax)
        XCTAssertTrue(fixture.engine.projectionExclusions(in: destination).isEmpty)
        XCTAssertTrue(dwindle.excludedTokens(in: destination).isEmpty)
    }
}
