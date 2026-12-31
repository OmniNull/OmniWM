// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class OverviewMoveSessionTests: XCTestCase {
    private let rooms: [OverviewStage.Room] = [
        .niri(windows: 4), .dwindle(windows: 2), .niri(windows: 2), .niri(windows: 0)
    ]

    func testCommandReturnStartsAndEscapeLeavesEverythingAsItWas() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        stage.projection.setSelectedWindowHandle(stage.handles[0][1])
        let sequence = stage.manager.worldSeq

        try press(kVK_Return, .command, on: stage)
        XCTAssertEqual(stage.projection.moving?.handle, stage.handles[0][1])
        XCTAssertNotNil(stage.projection.moving?.place)
        XCTAssertEqual(try stage.layout().dragTarget, stage.projection.moving?.place?.target)
        try type("office", on: stage)
        XCTAssertEqual(stage.projection.moving?.query, "office")
        XCTAssertEqual(stage.input.searchQuery, "")
        XCTAssertTrue(try stage.layout().allWindows.allSatisfy(\.matchesSearch))
        try press(kVK_Escape, on: stage)

        XCTAssertNil(stage.projection.moving)
        XCTAssertNil(try stage.layout().dragTarget)
        XCTAssertEqual(stage.manager.worldSeq, sequence)
        XCTAssertEqual(stage.projection.selectedWindowHandle, stage.handles[0][1])
        guard case .open = stage.overview.state else { return XCTFail("Overview closed") }
    }

    func testTypingANamePlacesTheWindowRightOfItAndUndoBringsItBack() async throws {
        for room in [1, 2] {
            let stage = try OverviewStage(self, rooms: rooms)
            let moved = stage.handles[0][1], anchor = stage.handles[room][0]
            stage.projection.setSelectedWindowHandle(moved)
            let title = try XCTUnwrap(stage.layout().window(for: anchor)).title
            try press(kVK_Return, .command, on: stage)
            try type(title, on: stage)
            let label = try XCTUnwrap(stage.projection.moving?.place).label
            XCTAssertTrue(label.hasPrefix("To \(room + 1), "), label)
            XCTAssertTrue(label.hasSuffix("right of \(title)"), label)
            try press(kVK_Return, on: stage)
            await stage.settle()

            XCTAssertEqual(stage.manager.workspace(for: moved.id), stage.workspaces[room])
            XCTAssertEqual(stage.projection.selectedWindowHandle, moved)
            let layout = try stage.layout()
            let at = try XCTUnwrap(layout.window(for: moved)).overviewFrame
            let beside = try XCTUnwrap(layout.window(for: anchor)).overviewFrame
            XCTAssertGreaterThanOrEqual(at.minX, beside.maxX - 1)

            try press(kVK_ANSI_Z, .command, characters: "z", on: stage)
            await stage.settle()
            XCTAssertEqual(stage.manager.workspace(for: moved.id), stage.workspaces[0])
            XCTAssertEqual(stage.projection.selectedWindowHandle, moved)
        }
    }

    func testANumberMeansTheWorkspaceEvenWhenATitleContainsIt() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        stage.projection.setSelectedWindowHandle(stage.handles[0][0])
        try press(kVK_Return, .command, on: stage)
        for (room, target) in [
            (2, OverviewDragTarget.workspaceMove(workspaceId: stage.workspaces[1])),
            (4, .workspaceMove(workspaceId: stage.workspaces[3]))
        ] {
            XCTAssertTrue(try stage.layout().allWindows.contains { $0.title.contains("\(room)") } || room == 4)
            try type("\(room)", on: stage)
            XCTAssertEqual(stage.projection.moving?.place?.target, target)
            try press(kVK_Delete, on: stage)
        }
        XCTAssertEqual(stage.projection.moving?.query, "")
        XCTAssertNotNil(stage.projection.moving?.place)
    }

    func testNoMatchHasNoPlaceAndReturnThenMovesNothing() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        stage.projection.setSelectedWindowHandle(stage.handles[0][0])
        let sequence = stage.manager.worldSeq
        try press(kVK_Return, .command, on: stage)
        try type("nothing like this", on: stage)
        XCTAssertNil(stage.projection.moving?.place)
        XCTAssertNil(try stage.layout().dragTarget)
        try press(kVK_Return, on: stage)

        XCTAssertNil(stage.projection.moving)
        XCTAssertEqual(stage.manager.worldSeq, sequence)
    }

    func testMoveCannotPickUpAnUnrelatedWindowFromAnEmptySearchResult() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        stage.projection.setSelectedWindowHandle(stage.handles[0][0])
        let query = "nothing like this"
        try type(query, on: stage)
        XCTAssertNil(stage.projection.selectedWindowHandle)
        try press(kVK_Return, .command, on: stage)
        XCTAssertNil(stage.projection.moving?.handle)
        XCTAssertEqual(stage.input.searchQuery, query)
        XCTAssertNil(stage.projection.selection)
    }

    func testSearchingFirstKeepsTheFoundWindowAsTheOneToMove() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let wanted = stage.handles[2][1]
        stage.projection.setSelectedWindowHandle(stage.handles[0][0])
        try type("Window \(wanted.id.windowId)", on: stage)
        XCTAssertEqual(stage.projection.selectedWindowHandle, wanted)
        try press(kVK_Return, .command, on: stage)

        XCTAssertEqual(stage.projection.moving?.handle, wanted)
        XCTAssertEqual(stage.input.searchQuery, "")
    }

    func testAnEmptyWorkspaceCannotBeMoved() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        stage.projection.selection = .workspace(stage.workspaces[3])
        try press(kVK_Return, .command, on: stage)

        XCTAssertNil(stage.projection.moving)
        guard case .open = stage.overview.state else { return XCTFail("Overview closed") }
    }

    func testTheMouseCanChooseThePlaceToo() async throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let moved = stage.handles[0][0], monitor = stage.monitors[0].id
        stage.projection.setSelectedWindowHandle(moved)
        stage.input.press(.move, on: monitor)
        let empty = try stage.viewPoint(stage.section(3).sectionFrame.center)
        stage.overview.move.point(at: empty, on: monitor)
        XCTAssertEqual(
            stage.projection.moving?.place?.target, .workspaceMove(workspaceId: stage.workspaces[3])
        )
        XCTAssertEqual(stage.manager.workspace(for: moved.id), stage.workspaces[0])
        stage.overview.move.press(at: empty, on: monitor)
        await stage.settle()

        XCTAssertNil(stage.projection.moving)
        XCTAssertEqual(stage.manager.workspace(for: moved.id), stage.workspaces[3])
    }

    func testZoomingWhileMovingKeepsThePlaceWhereItBelongs() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let monitor = stage.monitors[0].id
        stage.projection.setSelectedWindowHandle(stage.handles[0][1])
        try press(kVK_Return, .command, on: stage)
        try type("Window \(stage.handles[1][1].id.windowId)", on: stage)
        let target = try XCTUnwrap(stage.projection.moving?.place).target
        for change in [
            { stage.input.zoom(.closer, on: monitor) }, { stage.input.visit(stage.workspaces[1], on: monitor) },
            { stage.input.magnify(.changed(magnification: 0.5), at: stage.monitors[0].frame.center, on: monitor) },
            { stage.input.zoom(.everything, on: monitor) }
        ] {
            change()
            let layout = try stage.layout()
            XCTAssertEqual(stage.projection.moving?.place?.target, target)
            XCTAssertEqual(stage.projection.moving?.place?.frame, layout.dropMark(for: target)?.frame)
            XCTAssertEqual(layout.dragTarget, target)
        }
    }

    func testCancelAcrossDisplaysReturnsToTheSourceForTheNextMove() throws {
        let stage = try OverviewStage(
            self, rooms: [.niri(windows: 3), .dwindle(windows: 1, display: 1)], displays: OverviewStage.twoDisplays
        )
        let source = stage.monitors[0].id
        let handle = stage.handles[0][0]
        stage.projection.activeInteractionMonitorId = source
        stage.projection.setSelectedWindowHandle(handle)
        try press(kVK_Return, .command, on: stage)
        stage.overview.move.goToDisplay(stage.monitors[1].id)
        try press(kVK_Escape, on: stage)
        XCTAssertEqual(stage.projection.activeInteractionMonitorId, source)
        try press(kVK_Return, .command, on: stage)
        XCTAssertEqual(stage.projection.moving?.handle, handle)
        let number = try stage.section(1, on: 1).number
        XCTAssertTrue(try stage.layout().allWindows.contains { $0.title.contains(number) })
        try type(number, on: stage)
        XCTAssertEqual(stage.projection.moving?.place?.target, .workspaceMove(workspaceId: stage.workspaces[1]))
    }

    func testAWorkspacesExactNameWinsOverTitlesOnEveryDisplay() throws {
        let stage = try OverviewStage(
            self, rooms: [.niri(windows: 3), .dwindle(windows: 1, display: 1)], displays: OverviewStage.twoDisplays
        )
        let title = try XCTUnwrap(stage.layout().window(for: stage.handles[0][1])).title
        stage.controller.settings.workspaces.configurations[1].displayName = title
        stage.overview.prepareOpenState()
        stage.overview.onAnimationComplete(state: .open)
        stage.projection.activeInteractionMonitorId = stage.monitors[0].id
        stage.projection.setSelectedWindowHandle(stage.handles[0][0])
        try press(kVK_Return, .command, on: stage)
        try type(title.uppercased(), on: stage)
        XCTAssertEqual(stage.projection.moving?.place?.target, .workspaceMove(workspaceId: stage.workspaces[1]))
        XCTAssertEqual(stage.projection.moving?.monitorId, stage.monitors[1].id)
    }

    func testPinchOverADestinationKeepsMoveOpen() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let monitor = stage.monitors[0].id
        let source = stage.handles[0][0]
        let target = stage.handles[1][0]
        stage.projection.activeInteractionMonitorId = monitor
        stage.projection.selectedWindowHandle = source
        stage.overview.onActivateWindow = { _, _ in XCTFail("Opened the target while moving") }
        stage.overview.move.toggle()
        let layout = try stage.layout()
        let pointer = try stage.viewPoint(XCTUnwrap(layout.window(for: target)).overviewFrame.center)
        stage.input.magnify(.began(pointer, magnification: 0), at: pointer, on: monitor)
        stage.input.magnify(.changed(magnification: layout.closestZoom / layout.zoom - 1), at: pointer, on: monitor)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(stage.layout().workspaceSection(at: pointer)).contentScale, 1)
        XCTAssertEqual(try stage.layout().windowAt(point: pointer)?.handle, target)
        stage.input.magnify(.ended(pointer, magnification: 0), at: pointer, on: monitor)
        XCTAssertEqual(stage.projection.moving?.handle, source)
        guard case .open = stage.overview.state else { return XCTFail("Overview closed") }
    }

    func testChangingOnlyTheDropTargetLeavesPreviewCaptureAlone() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let monitor = stage.monitors[0].id
        let handle = stage.handles[0][0]
        stage.projection.activeInteractionMonitorId = monitor
        stage.projection.selectedWindowHandle = handle
        let empty = try stage.viewPoint(stage.section(3).sectionFrame.center)
        let target = OverviewDragTarget.workspaceMove(workspaceId: stage.workspaces[3])
        var refreshes = 0
        stage.overview.windowSession.onLayoutsUpdated = { refreshes += 1 }
        stage.overview.move.toggle()
        let started = refreshes
        XCTAssertGreaterThan(started, 0)
        stage.overview.move.point(at: empty, on: monitor)
        XCTAssertEqual(try stage.layout().dragTarget, target)
        XCTAssertEqual(refreshes, started)
        stage.overview.move.cancel()
        stage.overview.drag.beginDrag(on: monitor, handle: handle, startPoint: .zero)
        let pickedUp = refreshes
        stage.overview.drag.updateDrag(on: monitor, at: empty)
        XCTAssertEqual(try stage.layout().dragTarget, target)
        XCTAssertEqual(refreshes, pickedUp)
        stage.overview.drag.cancelDrag()
    }

    func testMovingWorksAcrossDisplays() async throws {
        let stage = try OverviewStage(
            self, rooms: [.niri(windows: 2), .niri(windows: 1, display: 1)], displays: OverviewStage.twoDisplays
        )
        let moved = stage.handles[0][1]
        stage.projection.activeInteractionMonitorId = stage.monitors[0].id
        stage.projection.setSelectedWindowHandle(moved)
        try press(kVK_Return, .command, on: stage)
        try type("2", on: stage)
        XCTAssertEqual(stage.projection.moving?.monitorId, stage.monitors[1].id)
        XCTAssertNotNil(try stage.layout(on: 1).dragTarget)
        XCTAssertNil(try stage.layout(on: 0).dragTarget)
        try press(kVK_Return, on: stage)
        await stage.settle()

        XCTAssertEqual(stage.manager.workspace(for: moved.id), stage.workspaces[1])
    }

    func testClosingTheWindowEndsTheMove() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let moved = stage.handles[0][3]
        stage.projection.setSelectedWindowHandle(moved)
        try press(kVK_Return, .command, on: stage)
        let entry = try XCTUnwrap(stage.manager.entry(for: moved))
        _ = stage.manager.removeWindow(pid: moved.id.pid, windowId: moved.id.windowId)
        stage.overview.handleManagedWindowRemoved(entry)

        XCTAssertNil(stage.projection.moving)
        XCTAssertNil(try stage.layout().dragTarget)
    }

    func testArrowsReachEveryPlace() throws {
        var fixture = OverviewMapFixture()
        let source = fixture.addNiri("Code", shares: Array(repeating: 0.5, count: 8), rows: [1, 2, 1, 3, 1, 2])
        fixture.addDwindle("Design", tiles: [
            CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
            CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        ])
        fixture.addNiri("Office", shares: [0.5, 0.35, 0.5], rows: [1, 2, 1])
        fixture.addEmpty()
        let layout = fixture.layout()
        let places = OverviewPlacements(
            layout: layout, draggedHandle: fixture.allHandles[2], sourceWorkspaceId: source
        ).places.filter(\.isStop)
        XCTAssertEqual(Set(places.map { "\($0.frame.center)" }).count, places.count)
        var reached: Set<OverviewDragTarget> = [places[0].target]
        var open = [places[0]]
        while let place = open.popLast() {
            for direction in [Direction.left, .right, .up, .down] {
                guard let next = OverviewPlaceFinder.next(from: place, direction: direction, in: places),
                      reached.insert(next.target).inserted else { continue }
                open.append(next)
            }
        }
        XCTAssertEqual(
            places.filter { !reached.contains($0.target) }.map(\.label), [], "\(reached.count) of \(places.count)"
        )
    }

    private func type(_ text: String, on stage: OverviewStage) throws {
        for character in text { try press(0, characters: String(character), on: stage) }
    }

    private func press(
        _ code: Int, _ modifiers: NSEvent.ModifierFlags = [], characters: String = "", on stage: OverviewStage
    ) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)
        ))
        XCTAssertTrue(stage.input.handleKeyDown(event))
    }
}
