// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewMapNavigationTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    func testDownFromATallWindowGoesToTheNextLineNotToALowerNeighbor() throws {
        var fixture = Fixture()
        let first = fixture.addNiri(shares: Array(repeating: 0.5, count: 8), rows: [1, 2, 1, 2, 1, 2, 1, 2])
        let second = fixture.addNiri(shares: Array(repeating: 0.5, count: 8))
        let layout = fixture.layout()
        let tall = try XCTUnwrap(layout.niriColumnsByWorkspace[first]?.filter { $0.windowHandles.count == 1 })

        for column in tall {
            let below = try next(.down, from: column.windowHandles[0], in: layout)
            XCTAssertEqual(layout.window(for: below)?.workspaceId, second)
            XCTAssertEqual(layout.window(for: try next(.up, from: below, in: layout))?.workspaceId, first)
        }
    }

    func testUpAndDownWalkAStackBeforeLeavingIt() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: [0.5, 0.5], rows: [3, 1])
        fixture.addNiri(shares: [1, 1, 1, 1])
        let layout = fixture.layout()
        let stack = Array(fixture.allHandles[0 ..< 3])

        XCTAssertEqual(try next(.down, from: stack[0], in: layout), stack[1])
        XCTAssertEqual(try next(.down, from: stack[1], in: layout), stack[2])
        XCTAssertEqual(try next(.up, from: stack[2], in: layout), stack[1])
        let below = try next(.down, from: stack[2], in: layout)
        XCTAssertEqual(layout.window(for: below)?.workspaceId, fixture.items[1].id)
    }

    func testUpAndDownAlwaysGoToAWindowEntirelyAboveOrBelow() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 10), rows: [1, 3, 2, 1])
        fixture.addDwindle(tiles: [
            CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
            CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        ])
        fixture.addNiri(shares: [0.5, 0.3, 0.9], rows: [2, 1, 1])
        for vertical in [Direction.up, .down] {
            let layout = fixture.layout()
            for handle in fixture.allHandles {
                let from = try XCTUnwrap(layout.window(for: handle)).overviewFrame
                guard let found = OverviewNavigation.findNextWindow(in: layout, from: handle, direction: vertical),
                      let to = layout.window(for: found)?.overviewFrame else { continue }
                XCTAssertTrue(vertical == .up ? to.midY > from.midY : to.midY < from.midY)
                XCTAssertTrue(from.insetBy(dx: 0, dy: 1).intersection(to).height <= 0)
            }
        }
    }

    func testLeftAndRightStayInTheirWorkspaceWhileTabGoesOn() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: [0.5, 0.5])
        fixture.addNiri(shares: [0.5, 0.5])
        let layout = fixture.layout()
        let handles = fixture.allHandles

        XCTAssertEqual(try next(.right, from: handles[0], in: layout), handles[1])
        XCTAssertEqual(try next(.right, from: handles[1], in: layout), handles[1])
        XCTAssertEqual(try next(.left, from: handles[2], in: layout), handles[2])
        XCTAssertEqual(
            OverviewNavigation.cycledSelection(
                in: layout, from: .window(handles[1]), forward: true, searching: false
            ),
            .window(handles[2])
        )
    }

    func testEmptyWorkspacesAndTheNewOneCanBeReachedByKeys() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: [0.5, 0.5])
        let empty = fixture.addEmpty()
        let layout = fixture.layout()
        let monitor = try XCTUnwrap(fixture.monitorId)
        let last = OverviewSelection.window(try XCTUnwrap(fixture.allHandles.last))
        func following(_ selection: OverviewSelection) -> OverviewSelection? {
            OverviewNavigation.cycledSelection(in: layout, from: selection, forward: true, searching: false)
        }

        XCTAssertEqual(following(last), .workspace(empty))
        XCTAssertEqual(following(.workspace(empty)), .newWorkspace(monitor))
        XCTAssertEqual(following(.newWorkspace(monitor)), .newWorkspace(monitor))
    }

    func testRevealingMovesTheViewOnlyAsFarAsNeeded() throws {
        var fixture = Fixture()
        for _ in 0 ..< 3 { fixture.addNiri(shares: Array(repeating: 0.5, count: 6)) }
        for zoom: CGFloat in [1, 2, 4] {
            var layout = fixture.layout(zoom: zoom)
            for handle in fixture.allHandles + fixture.allHandles.reversed() {
                let frame = try XCTUnwrap(layout.window(for: handle)).overviewFrame
                guard frame.width <= layout.areaFrame.width, frame.height <= layout.areaFrame.height else { continue }
                let before = layout.scrollOffset
                let wasVisible = shown(layout).contains(frame)
                layout.scrollOffset = OverviewLayoutCalculator.scrollOffsetRevealing(frame, layout: layout)
                let slack = CGFloat.rounding(operations: 16, at: layout.contentFrame.width)
                XCTAssertTrue(shown(layout).insetBy(dx: -slack, dy: -slack).contains(frame))
                if wasVisible { XCTAssertEqual(layout.scrollOffset, before) }
                XCTAssertEqual(
                    layout.scrollOffset, OverviewLayoutCalculator.clampedScrollOffset(
                        layout.scrollOffset,
                        layout: layout
                    )
                )
            }
        }
    }

    private func shown(_ layout: OverviewLayout) -> CGRect {
        layout.areaFrame.offsetBy(dx: layout.scrollOffset.x, dy: layout.scrollOffset.y)
    }

    private func next(
        _ direction: Direction,
        from handle: WindowHandle,
        in layout: OverviewLayout
    ) throws -> WindowHandle {
        try XCTUnwrap(OverviewNavigation.findNextWindow(in: layout, from: handle, direction: direction))
    }
}
