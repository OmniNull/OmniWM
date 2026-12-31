// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class BarEditIdleTests: XCTestCase {
    private typealias Slot = WorkspaceBarShellWidget
    private let order = BarOrder(ShellBarLayout(
        leading: ["workspaces"], center: ["battery", "media", "clock"], trailing: ["privacy", "battery-details"],
        widgets: [], profile: "test", customized: false
    ))
    private let screen = CGRect(x: 40000, y: 40000, width: 1600, height: 1000)
    private let size = CGSize(width: 120, height: 28)

    private var live: [Slot] {
        [
            Slot(id: "workspaces", size: size, lane: .leading),
            Slot(id: "clock", size: size, lane: .center),
            Slot(id: "privacy", size: size, lane: .trailing, priority: .min)
        ]
    }

    private func input(
        _ slots: [Slot], split: Bool = false, vertical: Bool = false, length: CGFloat? = nil, missing: [String] = []
    ) -> BarEditIdle.Input {
        .init(
            order: order, slots: slots, missing: missing, failures: [], split: split, vertical: vertical,
            length: length ?? screen.width, thickness: size.height, dark: true, revision: 0
        )
    }

    private func make(_ name: String, slice: WorkspaceBarIslandSlice) -> BarIdleWidget {
        BarIdleWidget(title: ShellBarLayout.title(of: name), symbol: "play.circle", slice: slice, ink: .white)
    }

    func testLiveSlotTakesOverAtTheSamePositionAndReturnsToIdle() throws {
        var idle = BarEditIdle()
        let start = idle.update(input(live), make: make)
        XCTAssertEqual(start.map(\.id), ShellLane.allCases.flatMap { order[$0] })
        let media = try XCTUnwrap(idle.view("media", on: .all))
        let battery = try XCTUnwrap(idle.view("battery", on: .all))
        XCTAssertTrue(media.explanation.contains(ShellBarLayout.title(of: "media")))
        XCTAssertEqual(start.first { $0.id == "battery" }?.size.width, battery.width)
        XCTAssertEqual(idle.update(input(live), make: { _, _ in
            XCTFail("An unchanged bar rebuilt its idle widgets")
            return media
        }), start)
        let playing = Slot(id: "media", size: size, lane: .center)
        var visible = live
        let clock = try XCTUnwrap(visible.firstIndex { $0.id == "clock" })
        visible.insert(playing, at: clock)
        let next = idle.update(input(visible), make: make)
        XCTAssertEqual(next.map(\.id), start.map(\.id))
        XCTAssertEqual(next.first { $0.id == "media" }, playing)
        XCTAssertNil(idle.view("media", on: .all))
        XCTAssertTrue(idle.view("battery", on: .all) === battery)
        XCTAssertEqual(idle.update(input(live), make: make), start)
    }

    func testAnEntirelyIdleCenterStaysBetweenLeadingAndTrailing() {
        var idle = BarEditIdle()
        let slots = idle.update(input(live.filter { $0.lane != .center }), make: make)
        XCTAssertEqual(slots.map(\.id), ShellLane.allCases.flatMap { order[$0] })
        XCTAssertEqual(slots.filter { $0.lane == .center }.map(\.id), order[.center])
    }

    func testAnEmptySideAndAnIndicatorOnTheOtherSideOfTheNotch() throws {
        var idle = BarEditIdle()
        var active = live
        for index in active.indices { active[index].island = .active }
        let slots = idle.update(input(active, split: true, missing: ["media"]), make: make)
        XCTAssertEqual(slots.filter { $0.island == .secondary }.map(\.id), ["battery-details"])
        XCTAssertNotNil(idle.view("battery", on: .active))
        XCTAssertNil(idle.view("battery", on: .secondary))
        XCTAssertNil(idle.view("media", on: .active))
        XCTAssertNil(idle.view("privacy", on: .secondary))
        XCTAssertEqual(slots.filter { $0.id == "privacy" }, active.filter { $0.id == "privacy" })
    }

    func testCrowdingUsesSymbolsAndProtectsTheLights() throws {
        var idle = BarEditIdle()
        let horizontal = idle.update(input(live), make: make)
        let vertical = idle.update(input(live, vertical: true), make: make)
        let icons = vertical.filter { idle.view($0.id, on: .all) != nil }
        let length = live.reduce(CGFloat.zero) { $0 + $1.size.width }
            + icons.reduce(CGFloat.zero) { $0 + $1.size.height }
            + WorkspaceBarZoneLayout.edgeInset * 2
            + WorkspaceBarZoneLayout.tightSpacing * CGFloat(horizontal.count - 1)
        let small = idle.update(input(live, length: length), make: make)
        let items = small.map {
            WorkspaceBarZoneLayout.Item(lane: $0.lane, length: $0.size.width, priority: $0.priority, stops: $0.stops)
        }
        let spans = WorkspaceBarZoneLayout.spans(
            of: items, length: length, zones: WorkspaceBarZones(notch: nil, mode: .off),
            spacing: WorkspaceBarZoneLayout.slotSpacing, inset: WorkspaceBarZoneLayout.edgeInset
        )
        for (i, slot) in small.enumerated() {
            XCTAssertEqual(spans[i].length, slot.size.width)
            if idle.view(slot.id, on: .all) != nil {
                XCTAssertLessThan(slot.size.width, horizontal[i].size.width)
                XCTAssertEqual(slot.size.width, vertical[i].size.height)
                XCTAssertLessThanOrEqual(vertical[i].size.width, size.height)
            }
        }
        let lights = try XCTUnwrap(small.first { $0.id == "privacy" })
        XCTAssertEqual(lights.priority, .min)
    }

    func testIdleSlotsCanBeOpenedRemovedAndMovedOnTheBar() throws {
        var idle = BarEditIdle()
        let slots = idle.update(input(live), make: make)
        let monitor = Monitor(
            id: .init(displayId: 1), displayId: 1, frame: screen, visibleFrame: screen, hasNotch: false, name: "Test"
        )
        let snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []), backgroundOpacity: 1,
            barHeight: size.height,
            shellWidgets: slots
        )
        let model = WorkspaceBarModel(snapshot: snapshot)
        model.zones = WorkspaceBarZones(notch: nil, mode: .off)
        let host = WorkspaceBarView(
            model: model, motionPolicy: MotionPolicy(animationsEnabled: false),
            shellSurface: { [idle] in idle.view($0, on: .all) }
        )
        let panel = WorkspaceBarPanel.defaultPanel()
        panel.setFrame(
            CGRect(origin: screen.origin, size: CGSize(width: screen.width, height: size.height)),
            display: false
        )
        defer { panel.contentView = nil }
        let island = WorkspaceBarIslandPanel(
            panel: panel, rootView: host, resolved: WorkspaceBarSettings().resolved(for: monitor),
            monitor: monitor, appearance: nil
        )
        island.hostingView.layoutSubtreeIfNeeded()
        let overlay = BarEditOverlay(island: island, edge: .below, lanes: ShellLane.allCases)
        let track = overlay.track(order: order)
        let drawing = BarEditDrawing(track: track, selected: nil)
        let slot = try XCTUnwrap(track.slots.first { $0.name == "battery" })
        let hosted = try XCTUnwrap(idle.view(slot.name, on: .all))
        XCTAssertTrue(hosted.window === island.panel)
        XCTAssertTrue(hosted.explanation.contains(ShellBarLayout.title(of: slot.name)))
        XCTAssertEqual(drawing.action(at: slot.frame.center), .widget(slot.name))
        XCTAssertTrue((Int(slot.frame.minX) ..< Int(slot.frame.maxX)).contains { x in
            drawing.action(at: CGPoint(x: CGFloat(x), y: slot.frame.minY)) == .remove(slot.name)
        })
        let targets = BarEditTargets(tracks: [track], order: order, source: slot.place)
        let workspace = try XCTUnwrap(track.slots.first { $0.name == "workspaces" })
        XCTAssertEqual(targets.drop(at: workspace.frame.center, current: order), BarPlace(lane: .leading, index: 1))
    }
}
