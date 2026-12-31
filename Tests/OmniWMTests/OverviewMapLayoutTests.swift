// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewMapLayoutTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    private static let halves = [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]

    private func everyKind(_ screen: CGRect = Fixture.display, vertical: Bool = false) -> OverviewMapFixture {
        var fixture = Fixture(screen: screen, orientation: vertical ? .vertical : .horizontal)
        fixture.addNiri("Code", shares: Array(repeating: 0.5, count: 12), rows: [1, 2, 1, 3], scrolledBy: 2)
        fixture.addDwindle("Design", tiles: Self.halves)
        fixture.addNiri("Office", shares: [0.5, 0.35, 0.5, 0.5, 0.5])
        fixture.addNiri("Trip", shares: [0.6, 0.4])
        fixture.addEmpty()
        return fixture
    }

    func testEverythingIsInSightWhenOverviewOpens() throws {
        for (screen, vertical) in [
            (Fixture.display, false),
            (Fixture.portraitDisplay, false),
            (Fixture.portraitDisplay, true)
        ] {
            let layout = everyKind(screen, vertical: vertical).layout()
            let area = layout.areaFrame.insetBy(dx: -rounding, dy: -rounding)
            let target = try XCTUnwrap(layout.newWorkspaceTarget)

            XCTAssertTrue(layout.showsEverything)
            XCTAssertTrue(area.contains(target.frame))
            for section in layout.workspaceSections {
                XCTAssertTrue(area.contains(section.sectionFrame))
                for window in section.windows {
                    XCTAssertTrue(
                        section.contentFrame.insetBy(dx: -rounding, dy: -rounding).contains(window.overviewFrame)
                    )
                }
            }
        }
    }

    func testBlocksNeverOverlapAndReadInNumberOrder() throws {
        for zoom in [OverviewLayoutCalculator.everythingZoom, OverviewLayoutCalculator.closestZoom] {
            let layout = everyKind().layout(zoom: zoom)
            let frames = layout.workspaceSections.map(\.sectionFrame) + [try XCTUnwrap(layout.newWorkspaceTarget).frame]
            for (index, frame) in frames.enumerated() {
                for other in frames.dropFirst(index + 1) {
                    XCTAssertFalse(frame.intersects(other))
                    let isBelow = other.maxY <= frame.minY
                    let isBeside = other.minX >= frame.maxX && abs(other.maxY - frame.maxY) < rounding
                    XCTAssertTrue(isBelow || isBeside)
                }
            }
            XCTAssertEqual(layout.workspaceSections.map(\.number), ["1", "2", "3", "4", "5"])
        }
    }

    func testANewWorkspaceOnItsOwnLineStaysThereDuringSearch() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 1, count: 3))
        let opened = fixture.layout()
        let starts = OverviewLineMemory(starts: opened.lineStarts, isOpen: true)
        let searched = fixture.layout(query: "App", lines: starts)
        XCTAssertEqual(opened.newWorkspaceTarget?.frame, searched.newWorkspaceTarget?.frame)
        XCTAssertEqual(opened.workspaceSections.first?.sectionFrame, searched.workspaceSections.first?.sectionFrame)
    }

    func testZoomPreservesTheRowsOfEmptyTiles() throws {
        for count in 1 ... 20 {
            var fixture = Fixture(screen: CGRect(x: 0, y: 0, width: 1280, height: 800))
            fixture.addNiri(shares: [1])
            for _ in 1 ..< count { fixture.addEmpty() }
            let first = fixture.layout()
            let memory = OverviewLineMemory(starts: first.lineStarts, isOpen: true)
            let closer = fixture.layout(zoom: OverviewLayoutCalculator.closestZoom, lines: memory)
            func rows(_ layout: OverviewLayout) throws -> [Bool] {
                let tiles = layout.workspaceSections
                    .map(\.sectionFrame) + [try XCTUnwrap(layout.newWorkspaceTarget).frame]
                return zip(tiles, tiles.dropFirst()).map { abs($0.maxY - $1.maxY) < rounding }
            }
            XCTAssertEqual(try rows(closer), try rows(first), "Workspaces \(count)")
        }
    }

    func testWorkspacesInOneLineShareTheirScale() {
        let layout = everyKind().layout()
        let lines = Dictionary(grouping: layout.workspaceSections.filter { !$0.isEmpty }) {
            $0.sectionFrame.maxY.rounded()
        }

        for sections in lines.values {
            for section in sections {
                XCTAssertEqual(section.contentScale, sections[0].contentScale, accuracy: rounding)
                XCTAssertEqual(section.sectionFrame.height, sections[0].sectionFrame.height, accuracy: rounding)
            }
        }
    }

    func testWindowsStandAsTheyDoOnTheDisplayWithEqualDistances() throws {
        for vertical in [false, true] {
            let fixture = everyKind(vertical ? Fixture.portraitDisplay : Fixture.display, vertical: vertical)
            for zoom: CGFloat in [1, 2.5] {
                let layout = fixture.layout(zoom: zoom)
                let distance = layout.metrics.spacing / 2
                for section in layout.workspaceSections where !section.isEmpty {
                    let anchor = try XCTUnwrap(OverviewRenderGeometry.restAnchor(for: section))
                    for window in section.windows {
                        assertEqual(
                            OverviewRenderGeometry.restFrame(
                                for: window.overviewFrame.insetBy(dx: -distance, dy: -distance), anchor: anchor
                            ),
                            try XCTUnwrap(fixture.windows[window.handle]).frame
                        )
                    }
                }
            }
        }
    }

    func testRealGapsDisappearInOneEvenDistanceAndEdgesLineUp() {
        let gap: CGFloat = 12
        let geometry = OverviewLayoutGeometry(screenFrame: Fixture.display, zoom: 1)
        let block = CGRect(x: 100, y: 100, width: 700, height: 480)
        let extent = geometry.extent(of: [Fixture.display], workingFrame: Fixture.display)
        let content = geometry.placement(in: block, extent: extent, scale: 1).content
        let scale = min(content.width / Fixture.display.width, content.height / Fixture.display.height)
        let shown = CGRect(origin: content.origin, size: CGSize(
            width: Fixture.display.width * scale, height: Fixture.display.height * scale
        ))
        let placement = OverviewBlockPlacement(block: block, content: shown, visible: shown, scale: scale, gap: gap)
        let half = (Fixture.display.width - gap * 3) / 2
        let height = Fixture.display.height - gap * 2
        let left = geometry.card(CGRect(x: gap, y: gap, width: half, height: height), into: placement)
        let right = geometry.card(CGRect(x: gap * 2 + half, y: gap, width: half, height: height), into: placement)
        let alone = geometry.card(Fixture.display, into: placement)

        XCTAssertEqual(right.minX - left.maxX, geometry.metrics.spacing, accuracy: rounding)
        XCTAssertEqual(left.union(right).minX, alone.minX, accuracy: rounding)
        XCTAssertEqual(left.union(right).maxX, alone.maxX, accuracy: rounding)
        for card in [left, right] {
            XCTAssertEqual(card.minY, alone.minY, accuracy: rounding)
            XCTAssertEqual(card.maxY, alone.maxY, accuracy: rounding)
        }
    }

    func testTheBlockMarksWhichPartTheDisplayShows() throws {
        var fixture = Fixture()
        let workspace = fixture.addNiri(shares: [0.5, 0.5, 0.5, 0.5], scrolledBy: 0.5)
        let layout = fixture.layout()
        let section = try XCTUnwrap(layout.workspaceSections.first)
        let windows = section.windows
        let shown = windows
            .filter { section.visibleFrame.insetBy(dx: -rounding, dy: -rounding).contains($0.overviewFrame) }

        XCTAssertEqual(section.workspaceId, workspace)
        XCTAssertTrue(section.extendsBeyondDisplay)
        XCTAssertEqual(shown.map(\.handle), Array(fixture.allHandles[1 ... 2]))
        XCTAssertEqual(section.contentFrame.width, section.visibleFrame.width * 2, accuracy: rounding)
    }

    func testAWorkspaceThatFitsItsDisplayHasNoExtraMark() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: [0.5, 0.5])
        fixture.addDwindle(tiles: Self.halves)
        fixture.addEmpty()

        XCTAssertTrue(fixture.layout().workspaceSections.allSatisfy { !$0.extendsBeyondDisplay })
    }

    func testEmptyWorkspacesAreSmallTilesInNumberOrder() throws {
        for count in 1 ... 9 {
            var fixture = Fixture()
            fixture.addNiri(shares: Array(repeating: 1, count: 3))
            for _ in 0 ..< count { fixture.addEmpty() }
            let layout = fixture.layout()
            let tiles = layout.workspaceSections.dropFirst().map(\.sectionFrame)
                + [try XCTUnwrap(layout.newWorkspaceTarget).frame]
            for (before, after) in zip(tiles, tiles.dropFirst()) {
                let isBeside = after.minX > before.maxX && abs(after.maxY - before.maxY) < rounding
                XCTAssertTrue(isBeside || after.maxY < before.minY)
            }
            for tile in tiles {
                XCTAssertGreaterThanOrEqual(tile.width, layout.metrics.emptyLength - rounding)
                XCTAssertGreaterThanOrEqual(tile.height, layout.metrics.smallestEmptyBreadth - rounding)
            }
        }
    }

    func testTheLastLineEndsWhereTheLongestLineEnds() throws {
        let layout = everyKind().layout()
        let end = try XCTUnwrap(layout.workspaceSections.map(\.sectionFrame.maxX).max())
        XCTAssertEqual(try XCTUnwrap(layout.newWorkspaceTarget).frame.maxX, end, accuracy: rounding)
    }

    func testEmptyWorkspacesTakeADropAnywhere() throws {
        let layout = everyKind().layout()
        let empty = try XCTUnwrap(layout.workspaceSections.last)

        XCTAssertTrue(empty.isEmpty)
        for point in [empty.sectionFrame.center, empty.labelFrame.center] {
            XCTAssertEqual(
                layout.placementTarget(at: point, excluding: nil), .workspaceMove(workspaceId: empty.workspaceId)
            )
        }
    }

    func testFloatingWindowsStandWhereTheyFloatNotWhereTheyAreParked() throws {
        var fixture = Fixture()
        let workspace = fixture.addNiri(shares: [0.5])
        let parked = CGRect(x: -20_000, y: 100, width: 400, height: 300)
        let visible = CGRect(x: 900, y: 200, width: 400, height: 300)
        let handle = fixture.addWindow(to: workspace, frame: parked, floating: visible)
        let layout = fixture.layout()
        let section = try XCTUnwrap(layout.workspaceSections.first)
        let anchor = try XCTUnwrap(OverviewRenderGeometry.restAnchor(for: section))
        let window = try XCTUnwrap(layout.window(for: handle))

        assertEqual(OverviewRenderGeometry.restFrame(for: window.overviewFrame, anchor: anchor), visible)
        XCTAssertEqual(window.originalFrame, parked)
        XCTAssertFalse(window.isTiled)
        XCTAssertEqual(section.windows.last?.handle, handle)
    }

    func testSearchingMovesNothing() {
        let fixture = everyKind()
        let before = fixture.layout()
        for query in ["Window 1", "Missing"] {
            let found = fixture.layout(query: query)
            XCTAssertEqual(found.workspaceSections.map(\.sectionFrame), before.workspaceSections.map(\.sectionFrame))
            XCTAssertEqual(found.allWindows.map(\.overviewFrame), before.allWindows.map(\.overviewFrame))
            XCTAssertEqual(found.searchBarFrame, before.searchBarFrame)
        }
    }

    func testNotchedDisplayKeepsSearchAndWindowsBelowItsSafeArea() {
        let inset: CGFloat = 32
        for zoom: CGFloat in [1, 3] {
            let plain = everyKind().layout(zoom: zoom)
            let notched = everyKind().layout(zoom: zoom, topInset: inset)

            XCTAssertEqual(notched.searchBarFrame, plain.searchBarFrame.offsetBy(dx: 0, dy: -inset))
            XCTAssertEqual(notched.areaFrame.maxY, plain.areaFrame.maxY - inset)
            XCTAssertLessThan(notched.areaFrame.maxY, notched.searchBarFrame.minY)
            XCTAssertLessThanOrEqual(notched.contentFrame.maxY, notched.areaFrame.maxY + rounding)
        }
    }

    func testOpeningAgainKeepsEveryWorkspaceInItsLine() {
        var fixture = everyKind()
        let first = fixture.layout()
        fixture.addWindow(to: fixture.items[4].id, frame: Fixture.display)
        let again = fixture.layout(lines: OverviewLineMemory(starts: first.lineStarts, isOpen: true))

        XCTAssertEqual(again.lineStarts, first.lineStarts)
    }

    private var rounding: CGFloat {
        CGFloat.rounding(operations: 32, at: Fixture.portraitDisplay.height * 10)
    }

    private func assertEqual(_ actual: CGRect, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let bound = CGFloat.rounding(operations: 32, at: Fixture.portraitDisplay.height * 100)
        XCTAssertEqual(actual.minX, expected.minX, accuracy: bound, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: bound, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: bound, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: bound, file: file, line: line)
    }
}
