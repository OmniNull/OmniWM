// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewPlacesTests: XCTestCase {
    func testTheWordsSayExactlyWhereAWindowGoes() throws {
        for vertical in [false, true] {
            var fixture = OverviewMapFixture(orientation: vertical ? .vertical : .horizontal)
            let trip = fixture.addNiri("Trip", shares: [0.5, 0.5])
            let design = fixture.addDwindle("Design", tiles: [CGRect(x: 0, y: 0, width: 1, height: 1)])
            let empty = fixture.addEmpty()
            let source = fixture.addNiri("Code", shares: [0.5])
            let layout = fixture.layout()
            let dragged = try XCTUnwrap(fixture.allHandles.last)
            let monitorId = try XCTUnwrap(fixture.monitorId)
            let places = OverviewPlacements(layout: layout, draggedHandle: dragged, sourceWorkspaceId: source)
            let lisbon = fixture.allHandles[0], ideas = fixture.allHandles[2]
            let expected: [(OverviewDragTarget, String)] = [
                (.niriColumnInsert(workspaceId: trip, insertIndex: 0), "To 1 Trip, new column left of Window 1"),
                (.niriColumnInsert(workspaceId: trip, insertIndex: 1), "To 1 Trip, new column right of Window 1"),
                (.niriColumnInsert(workspaceId: trip, insertIndex: 2), "To 1 Trip, new column right of Window 2"),
                (
                    .niriWindowInsert(workspaceId: trip, targetHandle: lisbon, position: .before),
                    "To 1 Trip, above Window 1"
                ),
                (
                    .niriWindowInsert(workspaceId: trip, targetHandle: lisbon, position: .after),
                    "To 1 Trip, below Window 1"
                ),
                (
                    .dwindleInsert(workspaceId: design, targetHandle: ideas, direction: .left),
                    "To 2 Design, left of Window 3"
                ),
                (
                    .dwindleInsert(workspaceId: design, targetHandle: ideas, direction: .up),
                    "To 2 Design, above Window 3"
                ),
                (.workspaceMove(workspaceId: trip), "To 1 Trip"), (.workspaceMove(workspaceId: empty), "To 3"),
                (.newWorkspace(monitorId: monitorId), "To a new workspace")
            ]
            for (target, words) in expected {
                let place = try XCTUnwrap(places[target], words)
                XCTAssertEqual(place.label, vertical ? Self.turned(words) : words)
                XCTAssertEqual(places.resolution(for: target).label, place.label)
            }
            XCTAssertNil(places[.workspaceMove(workspaceId: source)])
            XCTAssertEqual(places[.workspaceMove(workspaceId: trip)]?.isStop, false)
            XCTAssertEqual(places[.workspaceMove(workspaceId: empty)]?.isStop, true)
        }
    }

    func testTheKeysStopOncePerGapInAStack() throws {
        var fixture = OverviewMapFixture()
        let stack = fixture.addNiri(shares: [0.5], rows: [3])
        let source = fixture.addNiri(shares: [0.5])
        let layout = fixture.layout()
        let places = OverviewPlacements(
            layout: layout, draggedHandle: try XCTUnwrap(fixture.allHandles.last), sourceWorkspaceId: source
        )
        let stops = places.places.filter(\.isStop).compactMap { place -> String? in
            guard case let .niriWindowInsert(workspace, handle, position) = place.target, workspace == stack
            else { return nil }
            return "\(position == .before ? "above" : "below") \(handle.id.windowId)"
        }
        XCTAssertEqual(stops, ["above 1", "below 1", "below 2", "below 3"])
        for handle in fixture.allHandles.prefix(3) {
            for position in [InsertPosition.before, .after] {
                XCTAssertTrue(places.contains(
                    .niriWindowInsert(workspaceId: stack, targetHandle: handle, position: position)
                ))
            }
        }
    }

    private static func turned(_ words: String) -> String {
        guard words.contains("Trip,") else { return words }
        let turns = ["left of": "below", "right of": "above", "above": "right of", "below": "left of"]
        return turns.first { words.contains(", \($0.key)") || words.contains("column \($0.key)") }
            .map { words.replacingOccurrences(of: $0.key, with: $0.value) } ?? words
    }

    func testThePointerFindsEveryPlaceTheKeyboardOffers() throws {
        for vertical in [false, true] {
            var fixture = OverviewMapFixture(
                screen: vertical ? OverviewMapFixture.portraitDisplay : OverviewMapFixture.display,
                orientation: vertical ? .vertical : .horizontal
            )
            let source = fixture.addNiri("Code", shares: Array(repeating: 0.5, count: 5), rows: [1, 3, 2])
            fixture.addDwindle("Design", tiles: [
                CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
            ])
            fixture.addNiri("Office", shares: [0.3, 0.5], rows: [2, 1])
            fixture.addEmpty()
            for zoom: CGFloat in [1, 1.7] {
                let layout = fixture.layout(zoom: zoom)
                for dragged in [fixture.allHandles[1], fixture.allHandles[4]] {
                    let places = OverviewPlacements(layout: layout, draggedHandle: dragged, sourceWorkspaceId: source)
                    XCTAssertGreaterThan(places.places.count, fixture.allHandles.count)
                    for place in places.places {
                        let point = try pointer(for: place, in: layout)
                        guard layout.areaFrame.contains(point) else { continue }
                        XCTAssertEqual(layout.placementTarget(at: point, excluding: dragged), place.target, place.label)
                    }
                }
            }
        }
    }

    private func pointer(for place: OverviewPlace, in layout: OverviewLayout) throws -> CGPoint {
        guard case let .niriWindowInsert(_, handle, _) = place.target else { return place.frame.center }
        let window = try XCTUnwrap(layout.window(for: handle)).overviewFrame
        return CGPoint(
            x: (place.frame.midX * 3 + window.midX) / 4, y: (place.frame.midY * 3 + window.midY) / 4
        )
    }

    func testDroppingAWindowOnItselfPutsItBack() throws {
        var fixture = OverviewMapFixture()
        let source = fixture.addNiri(shares: [0.5, 0.5, 0.5], rows: [1, 2, 1])
        fixture.addDwindle(tiles: [CGRect(x: 0, y: 0, width: 1, height: 1)])
        let layout = fixture.layout()
        for dragged in fixture.allHandles.prefix(4) {
            let places = OverviewPlacements(layout: layout, draggedHandle: dragged, sourceWorkspaceId: source)
            let center = try XCTUnwrap(layout.window(for: dragged)).overviewFrame.center
            let target = layout.resolveTiledDrop(at: center, draggedHandle: dragged, placements: places)
            XCTAssertNil(target)
            XCTAssertEqual(places.resolution(for: target).label, "Let go to put it back")
        }
    }

    func testWorkspaceButtonsAndNamesTakeADropOnceCloser() throws {
        var fixture = OverviewMapFixture()
        let source = fixture.addNiri("Code", shares: [0.5, 0.5])
        let design = fixture.addNiri("Design", shares: [0.5])
        let layout = fixture.layout(zoom: 2)
        let dragged = fixture.allHandles[0]
        let places = OverviewPlacements(layout: layout, draggedHandle: dragged, sourceWorkspaceId: source)
        for item in layout.controls.items {
            let expected: OverviewDragTarget? = switch item.control {
            case .workspace(design): .workspaceMove(workspaceId: design)
            case let .newWorkspace(monitorId): .newWorkspace(monitorId: monitorId)
            default: nil
            }
            XCTAssertEqual(
                layout.resolveTiledDrop(at: item.frame.center, draggedHandle: dragged, placements: places), expected
            )
        }
        let everything = fixture.layout()
        let strip = try XCTUnwrap(everything.workspaceSections.last).labelFrame
        XCTAssertEqual(
            everything.placementTarget(at: strip.center, excluding: dragged), .workspaceMove(workspaceId: design)
        )
    }

    func testFloatingWindowsDoNotHideTheTilesBelowThem() throws {
        for dwindle in [false, true] {
            var fixture = OverviewMapFixture()
            let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
            let target = dwindle ? fixture.addDwindle(tiles: [whole]) : fixture.addNiri(shares: [1])
            let tile = fixture.allHandles[0]
            let floating = fixture.addWindow(
                to: target, frame: CGRect(x: 400, y: 250, width: 800, height: 500),
                floating: CGRect(x: 400, y: 250, width: 800, height: 500)
            )
            fixture.windows[floating]?.isFloating = true
            fixture.addNiri(shares: [0.5])
            let layout = fixture.layout()
            let point = try XCTUnwrap(layout.window(for: floating)).overviewFrame.center
            switch layout.placementTarget(at: point, excluding: fixture.allHandles.last) {
            case let .dwindleInsert(_, handle, _),
                 let .niriWindowInsert(_, handle, _): XCTAssertEqual(handle, tile)
            default: XCTFail("Expected the tile below")
            }
        }
    }

    func testTheGapOfAHiddenColumnIsOnePlaceFromBothSides() throws {
        var fixture = OverviewMapFixture()
        let trip = fixture.addNiri("Trip", shares: [0.5, 0.5, 0.5])
        let source = fixture.addNiri(shares: [0.5])
        let hidden = fixture.allHandles[1]
        fixture.windows.removeValue(forKey: hidden)
        let layout = fixture.layout()
        let columns = try XCTUnwrap(layout.niriColumnsByWorkspace[trip])
        XCTAssertEqual(columns.map(\.columnIndex), [0, 2])
        let dragged = try XCTUnwrap(fixture.allHandles.last)
        let places = OverviewPlacements(layout: layout, draggedHandle: dragged, sourceWorkspaceId: source)
        let target = OverviewDragTarget.niriColumnInsert(workspaceId: trip, insertIndex: 2)
        XCTAssertEqual(places[target]?.label, "To 1 Trip, new column right of Window 1")
        let left = columns[0].frame, right = columns[1].frame
        for x in [left.maxX - 1, (left.maxX + right.minX) / 2, right.minX + 1] {
            XCTAssertEqual(
                layout.resolveTiledDrop(
                    at: CGPoint(x: x, y: left.midY), draggedHandle: dragged, placements: places
                ), target
            )
        }
    }
}
