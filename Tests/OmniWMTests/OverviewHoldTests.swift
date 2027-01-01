// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewHoldTests: XCTestCase {
    private final class Holds {
        var pending: [Int: @MainActor () -> Void] = [:]
        private var last = 0

        func schedule(_ action: @escaping @MainActor () -> Void) -> () -> Void {
            last += 1
            let id = last
            pending[id] = action
            return { [weak self] in self?.pending[id] = nil }
        }

        @MainActor
        func fire() {
            let actions = pending.sorted { $0.key < $1.key }.map(\.value)
            pending = [:]
            for action in actions { action() }
        }
    }

    private func stage() throws -> (OverviewStage, Holds) {
        let stage = try OverviewStage(self, rooms: [
            .niri(windows: 12), .dwindle(windows: 3), .niri(windows: 4), .niri(windows: 0)
        ])
        let holds = Holds()
        stage.overview.drag.scheduleHold = holds.schedule
        return (stage, holds)
    }

    func testHoldingOverANameComesCloserAndLettingGoReturnsToTheOldView() async throws {
        let (stage, holds) = try stage()
        let monitor = stage.monitors[0].id, moved = stage.handles[0][2]
        let name = try stage.section(2).labelFrame.center
        stage.overview.drag.beginDrag(on: monitor, handle: moved, startPoint: .zero)
        stage.overview.drag.updateDrag(on: monitor, at: name)
        XCTAssertTrue(try stage.layout().showsEverything)
        XCTAssertEqual(holds.pending.count, 1)
        stage.overview.drag.updateDrag(on: monitor, at: CGPoint(x: name.x + 2, y: name.y))
        XCTAssertEqual(holds.pending.count, 1)

        holds.fire()
        XCTAssertFalse(try stage.layout().showsEverything)
        let target = try XCTUnwrap(stage.layout().window(for: stage.handles[2][1])).overviewFrame
        let point = try stage.viewPoint(CGPoint(x: target.maxX - 2, y: target.midY))
        stage.overview.drag.updateDrag(on: monitor, at: point)
        XCTAssertEqual(
            try stage.layout().dragTarget, .niriColumnInsert(workspaceId: stage.workspaces[2], insertIndex: 2)
        )
        stage.overview.drag.endDrag(on: monitor, at: point)
        await stage.settle()

        XCTAssertTrue(try stage.layout().showsEverything)
        XCTAssertEqual(stage.manager.workspace(for: moved.id), stage.workspaces[2])
        XCTAssertEqual(stage.projection.selectedWindowHandle, moved)
    }

    func testPassingOverANameDoesNotComeCloser() throws {
        let (stage, holds) = try stage()
        let monitor = stage.monitors[0].id
        stage.overview.drag.beginDrag(on: monitor, handle: stage.handles[0][2], startPoint: .zero)
        stage.overview.drag.updateDrag(on: monitor, at: try stage.section(2).labelFrame.center)
        stage.overview.drag.updateDrag(on: monitor, at: try stage.section(2).contentFrame.center)
        XCTAssertTrue(holds.pending.isEmpty)
        holds.fire()
        XCTAssertTrue(try stage.layout().showsEverything)

        stage.overview.drag.updateDrag(on: monitor, at: try stage.section(3).labelFrame.center)
        XCTAssertTrue(holds.pending.isEmpty)
        stage.overview.drag.updateDrag(on: monitor, at: try stage.section(1).labelFrame.center)
        stage.overview.drag.cancelDrag()
        XCTAssertTrue(holds.pending.isEmpty)
    }

    func testCancellingAfterComingCloserReturnsToTheOldView() throws {
        let (stage, holds) = try stage()
        let monitor = stage.monitors[0].id
        stage.projection.setZoom(1.4, on: monitor)
        let before = try stage.layout()
        stage.overview.drag.beginDrag(on: monitor, handle: stage.handles[0][2], startPoint: .zero)
        let chip = try XCTUnwrap(before.controls.items.first { $0.control == .workspace(stage.workspaces[1]) })
        stage.overview.drag.updateDrag(on: monitor, at: chip.frame.center)
        XCTAssertEqual(try stage.layout().dragTarget, .workspaceMove(workspaceId: stage.workspaces[1]))
        holds.fire()
        XCTAssertNotEqual(try stage.layout().zoom, before.zoom)
        stage.overview.drag.cancelDrag()

        XCTAssertEqual(try stage.layout().zoom, before.zoom)
        XCTAssertEqual(try stage.layout().scrollOffset, before.scrollOffset)
        XCTAssertEqual(stage.manager.workspace(for: stage.handles[0][2].id), stage.workspaces[0])
    }
}
