// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewMapCameraTests: XCTestCase {
    private let rooms: [OverviewStage.Room] = [
        .niri(windows: 12), .dwindle(windows: 2), .niri(windows: 4), .niri(windows: 0)
    ]

    func testOverviewOpensWithEverythingInSight() throws {
        let stage = try OverviewStage(self, rooms: rooms)

        XCTAssertTrue(try stage.layout().showsEverything)
        XCTAssertEqual(try stage.layout().scrollOffset, .zero)
    }

    func testZoomingKeepsWhatIsUnderThePointerThere() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let monitor = stage.monitors[0].id
        for room in 0 ..< 3 {
            for handle in [stage.handles[room].first, stage.handles[room].last].compactMap({ $0 }) {
                stage.projection.setZoom(OverviewLayoutCalculator.everythingZoom, on: monitor)
                let pointer = try stage.viewPoint(XCTUnwrap(stage.layout().window(for: handle)).overviewFrame.center)
                for zoom: CGFloat in [2, 3.5, 5] {
                    stage.projection.setZoom(zoom, around: pointer, on: monitor)
                    XCTAssertEqual(try stage.layout().windowAt(point: pointer)?.handle, handle)
                }
                stage.projection.setZoom(OverviewLayoutCalculator.everythingZoom, around: pointer, on: monitor)
                XCTAssertEqual(try stage.layout().scrollOffset, .zero)
            }
        }
    }

    func testAWindowCanAlwaysBeSeenInItsRealSize() throws {
        let stage = try OverviewStage(self, rooms: [.niri(windows: 40), .niri(windows: 1)])

        stage.projection.setZoom(.greatestFiniteMagnitude, on: stage.monitors[0].id)

        for room in 0 ... 1 { XCTAssertGreaterThanOrEqual(try stage.section(room).contentScale, 1 - .ulpOfOne * 8) }
    }

    func testTheViewNeverLeavesTheWorkspaces() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let monitor = stage.monitors[0].id
        stage.projection.setZoom(4, on: monitor)
        for (dx, dy) in [(-1, 1), (1, 1), (1, -1), (-1, -1)] {
            let far = CGFloat(1_000_000)
            stage.projection.adjustScrollOffset(by: CGVector(dx: CGFloat(dx) * far, dy: CGFloat(dy) * far), on: monitor)
            let layout = try stage.layout()
            let shown = layout.areaFrame.offsetBy(dx: layout.scrollOffset.x, dy: layout.scrollOffset.y)
            XCTAssertTrue(shown.intersects(layout.contentFrame))
            XCTAssertEqual(
                dx < 0 ? shown.minX : shown.maxX,
                dx < 0 ? layout.contentFrame.minX : layout.contentFrame.maxX
            )
            XCTAssertEqual(
                dy < 0 ? shown.minY : shown.maxY,
                dy < 0 ? layout.contentFrame.minY : layout.contentFrame.maxY
            )
        }
    }

    func testANameBringsItsWorkspaceCloserWithoutLeavingOverview() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let before = stage.manager.activeWorkspace(on: stage.monitors[0].id)?.id

        stage.input.visit(stage.workspaces[2], on: stage.monitors[0].id)

        let layout = try stage.layout()
        let shown = layout.areaFrame.offsetBy(dx: layout.scrollOffset.x, dy: layout.scrollOffset.y)
        XCTAssertFalse(layout.showsEverything)
        XCTAssertTrue(shown.contains(try stage.section(2).visibleFrame.center))
        XCTAssertEqual(stage.manager.activeWorkspace(on: stage.monitors[0].id)?.id, before)
        guard case .open = stage.overview.state else { return XCTFail("Overview closed") }
    }

    func testZoomKeysGoCloserFartherAndBackToEverything() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        func press(_ character: String) throws {
            XCTAssertTrue(stage.input.handleKeyDown(try keyEvent(character, .command)))
        }

        try press("+")
        let closer = try stage.layout().zoom
        XCTAssertGreaterThan(closer, OverviewLayoutCalculator.everythingZoom)
        try press("=")
        XCTAssertGreaterThan(try stage.layout().zoom, closer)
        try press("-")
        XCTAssertEqual(try stage.layout().zoom, closer, accuracy: .rounding(operations: 8, at: closer))
        try press("0")
        XCTAssertTrue(try stage.layout().showsEverything)
        XCTAssertEqual(stage.input.searchQuery, "")
    }

    func testEscapeEndsTheSearchFirstAndBringsTheOldViewBack() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let monitor = stage.monitors[0].id
        stage.projection.setSelectedWindowHandle(stage.handles[2][1])
        stage.projection.setZoom(3, on: monitor)
        stage.projection.adjustScrollOffset(by: CGVector(dx: 200, dy: -200), on: monitor)
        let before = try stage.layout()
        let wanted = try XCTUnwrap(stage.handles[0].last)

        stage.input.updateSearchQuery("Window \(wanted.id.windowId)")
        XCTAssertEqual(stage.projection.selectedWindowHandle, wanted)
        XCTAssertTrue(stage.input.handleKeyDown(try keyEvent("\u{1b}", [], code: 53)))

        XCTAssertEqual(stage.input.searchQuery, "")
        XCTAssertEqual(stage.projection.selectedWindowHandle, stage.handles[2][1])
        XCTAssertEqual(try stage.layout().zoom, before.zoom)
        XCTAssertEqual(try stage.layout().scrollOffset, before.scrollOffset)
        guard case .open = stage.overview.state else { return XCTFail("Overview closed") }

        XCTAssertTrue(stage.input.handleKeyDown(try keyEvent("\u{1b}", [], code: 53)))
        guard case .closed = stage.overview.state else { return XCTFail("Overview stayed open") }
    }

    func testPinchingAWindowUpToItsRealSizeOpensIt() throws {
        for (magnification, opens) in [(CGFloat(0.2), false), (30, true)] {
            let stage = try OverviewStage(self, rooms: rooms)
            let monitor = stage.monitors[0].id
            let handle = stage.handles[1][1]
            var opened: [WindowHandle] = []
            stage.overview.onActivateWindow = { handle, _ in opened.append(handle) }
            let pointer = try XCTUnwrap(stage.layout().window(for: handle)).overviewFrame.center

            stage.input.magnify(.began(pointer, magnification: 0), at: pointer, on: monitor)
            stage.input.magnify(.changed(magnification: magnification), at: pointer, on: monitor)
            XCTAssertTrue(opened.isEmpty)
            stage.input.magnify(.ended(pointer, magnification: 0), at: pointer, on: monitor)

            XCTAssertEqual(opened, opens ? [handle] : [])
        }
    }

    func testACancelledPinchOpensNothing() throws {
        let stage = try OverviewStage(self, rooms: rooms)
        let monitor = stage.monitors[0].id
        let pointer = try XCTUnwrap(stage.layout().window(for: stage.handles[1][1])).overviewFrame.center

        stage.input.magnify(.changed(magnification: 30), at: pointer, on: monitor)
        stage.input.magnify(.cancelled, at: pointer, on: monitor)

        guard case .open = stage.overview.state else { return XCTFail("Overview closed") }
    }

    func testLookingAroundMovesNoWindowAndNoRow() throws {
        let stage = try OverviewStage(self, rooms: rooms, displays: OverviewStage.twoDisplays)
        let states = stage.workspaces.map { stage.manager.niriViewportState(for: $0) }
        let sequence = stage.manager.worldSeq

        stage.projection.setZoom(4, on: stage.monitors[0].id)
        stage.input.adjustScrollOffset(by: CGVector(dx: 500, dy: -300), on: stage.monitors[0].id)
        stage.input.visit(stage.workspaces[0], on: stage.monitors[0].id)
        stage.overview.dismiss(animated: false)

        XCTAssertEqual(stage.workspaces.map { stage.manager.niriViewportState(for: $0) }, states)
        XCTAssertEqual(stage.manager.worldSeq, sequence)
    }

    func testEveryDisplayZoomsAndMovesOnItsOwn() throws {
        let rooms: [OverviewStage.Room] = [.niri(windows: 6), .niri(windows: 6, display: 1)]
        let stage = try OverviewStage(self, rooms: rooms, displays: OverviewStage.twoDisplays)
        let other = try stage.layout(on: 1)

        stage.projection.setZoom(3, on: stage.monitors[0].id)
        stage.projection.adjustScrollOffset(by: CGVector(dx: 300, dy: 0), on: stage.monitors[0].id)

        XCTAssertEqual(try stage.layout(on: 1).zoom, other.zoom)
        XCTAssertEqual(try stage.layout(on: 1).scrollOffset, other.scrollOffset)
        XCTAssertEqual(try stage.layout(on: 1).workspaceSections.map(\.workspaceId), [stage.workspaces[1]])
    }

    func testNothingMovesAtTheEdgesWhileEverythingIsInSight() throws {
        let layout = try OverviewStage(self, rooms: rooms).layout()
        let screen = layout.viewportFrame
        for point in [
            CGPoint(x: screen.minX, y: screen.minY), CGPoint(x: screen.maxX, y: screen.minY),
            CGPoint(x: screen.maxX, y: screen.maxY), screen.center
        ] {
            XCTAssertEqual(OverviewLayoutCalculator.dragAutoScrollVelocity(pointer: point, layout: layout), .zero)
        }
    }

    func testDraggingToAnEdgeMovesTheViewAndFindsThePlaceUnderThePointer() throws {
        let displayId = try XCTUnwrap(NSScreen.screens.first?.displayId)
        let stage = try OverviewStage(self, rooms: rooms, firstDisplayId: displayId)
        let monitor = stage.monitors[0].id
        stage.projection.setZoom(4, on: monitor)
        stage.projection.adjustScrollOffset(by: CGVector(dx: -100_000, dy: 100_000), on: monitor)
        let layout = try stage.layout()
        let pointer = try CGPoint(
            x: layout.viewportFrame.maxX - 1, y: stage.viewPoint(stage.section(0).contentFrame.center).y
        )
        stage.overview.drag.beginDrag(on: monitor, handle: stage.handles[1][0], startPoint: .zero)
        defer { stage.overview.drag.cancelDrag() }

        stage.overview.drag.updateDrag(on: monitor, at: pointer)
        let velocity = stage.overview.drag.autoScroll.velocity
        XCTAssertGreaterThan(velocity.dx, 0)
        XCTAssertEqual(velocity.dy, 0)
        let travel = layout.contentFrame.maxX - layout.areaFrame.maxX
        stage.overview.drag.autoScroll.advance(by: travel / velocity.dx)

        XCTAssertEqual(try stage.layout().scrollOffset.x, travel, accuracy: .rounding(operations: 8, at: travel))
        guard case let .niriColumnInsert(workspace, index) = try stage.layout().dragTarget else {
            return XCTFail("Expected the end of the row")
        }
        XCTAssertEqual(workspace, stage.workspaces[0])
        XCTAssertEqual(index, stage.handles[0].count)
    }

    private func keyEvent(
        _ characters: String, _ modifiers: NSEvent.ModifierFlags, code: UInt16 = 0
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
    }
}
