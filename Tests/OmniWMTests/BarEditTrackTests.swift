// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class BarEditTrackTests: XCTestCase {
    private let order = BarOrder(ShellBarLayout(
        leading: ["workspaces", "hidden", "clock@home"], center: ["title"], trailing: ["privacy", "clock@away"],
        widgets: [], profile: "test", customized: false
    ))
    private let unit: CGFloat = 48
    private let thickness: CGFloat = 28
    private let screen = CGRect(x: -1280, y: -300, width: 1280, height: 800)
    private let edges: [PopupAttachment.Edge] = [.above, .below, .left, .right]

    private func axis(_ edge: PopupAttachment.Edge) -> BarEditTrack.Axis {
        let boundary: CGRectEdge = switch edge {
        case .below: .maxYEdge
        case .above: .minYEdge
        case .left: .maxXEdge
        case .right: .minXEdge
        }
        return .init(bar: screen.divided(atDistance: thickness, from: boundary).slice, edge: edge)
    }

    private func track(_ edge: PopupAttachment.Edge, notch: ClosedRange<CGFloat>? = nil) throws -> BarEditTrack {
        let axis = axis(edge)
        let positions = [
            ("workspaces", CGFloat.zero), ("clock@home", unit), ("title", (axis.length - unit) / 2),
            ("privacy", axis.length - unit * 2), ("clock@away", axis.length - unit)
        ]
        let slots = try positions.map { name, start in
            try BarEditTrack.Slot(
                name: name, frame: axis.rect(start, 0, unit, thickness), place: XCTUnwrap(order.place(of: name))
            )
        }
        return BarEditTrack(axis: axis, slots: slots, lanes: ShellLane.allCases, order: order, notch: notch)
    }

    func testSlotHitsUseTheWholeNameOnEveryEdge() throws {
        for edge in edges {
            let track = try track(edge)
            let drawing = BarEditDrawing(track: track, selected: nil)
            for slot in track.slots {
                let point = slot.frame.center
                XCTAssertEqual(drawing.action(at: point), .widget(slot.name))
                XCTAssertEqual(track.destination(at: point, removing: slot.place), slot.place)
            }
            let room = BarEditDrag.room(in: screen, beside: track.axis)
            XCTAssertFalse(room.intersects(track.frame))
            XCTAssertNil(track.destination(at: room.center, removing: nil))
        }
    }

    func testRemovalAndHiddenNamesCountInTheConfiguredLane() throws {
        for edge in edges {
            let track = try track(edge)
            let clock = try XCTUnwrap(track.slots.first { $0.name == "clock@home" })
            let after = track.axis.rect(track.axis.end(of: clock.frame), 0, unit, thickness).center
            let source = try XCTUnwrap(order.place(of: "workspaces"))
            let add = try XCTUnwrap(track.destination(at: after, removing: nil))
            let move = try XCTUnwrap(track.destination(at: after, removing: source))
            XCTAssertEqual(add, BarPlace(lane: .leading, index: order[.leading].count))
            var saved = order
            saved.put("workspaces", at: move)
            XCTAssertEqual(saved[.leading], ["hidden", "clock@home", "workspaces"])
            XCTAssertEqual(track.destination(at: after, removing: order.place(of: "title")), add)
        }
    }

    func testNotchAndSplitPanels() throws {
        let middle = screen.width / 2
        let notch = (middle - unit) ... (middle + unit)
        let track = try track(.below, notch: notch)
        XCTAssertNil(track.destination(at: track.axis.bar.center, removing: nil))
        let left = screen.divided(atDistance: notch.lowerBound, from: .minXEdge).slice
        let right = screen.divided(atDistance: screen.width - notch.upperBound, from: .maxXEdge).slice
        let primary = BarEditTrack(
            axis: .init(bar: left, edge: .below), slots: [], lanes: [.leading, .center], order: order, notch: nil
        )
        let secondary = BarEditTrack(
            axis: .init(bar: right, edge: .below), slots: [], lanes: [.trailing], order: order, notch: nil
        )
        XCTAssertNil(primary.destination(at: right.center, removing: nil))
        XCTAssertNil(secondary.destination(at: left.center, removing: nil))
        XCTAssertEqual(secondary.destination(at: right.center, removing: nil), BarPlace(lane: .trailing, index: 0))
        let empty = CGPoint(x: left.maxX - unit, y: left.midY)
        XCTAssertEqual(primary.destination(at: empty, removing: nil)?.lane, .center)
    }

    func testGapUsesNextVisibleWidgetAndKeepsIndicators() throws {
        let lane = ShellLane.trailing
        let track = try track(.below)
        let source = try XCTUnwrap(order.place(of: "clock@away"))
        let size = CGSize(width: unit, height: thickness)
        let widgets = order[lane].map { WorkspaceBarShellWidget(id: $0, size: size, lane: lane) }
        for name in ["privacy", "apple-menu@main"] {
            var slots = [WorkspaceBarShellWidget(id: name, size: size, lane: lane), widgets[source.index]]
            let gap = BarEditGap(name: name, size: size, place: source, order: order)
            gap.project(&slots, in: lane)
            XCTAssertEqual(slots.map(\.id), [name, BarEditGap.slot, "clock@away"])
        }
        var other = widgets
        BarEditGap(name: "clock@away", size: size, place: nil, order: order).project(&other, in: lane)
        XCTAssertEqual(other.map(\.id), ["privacy"])
        let leading = track.slots.filter { $0.place.lane == .leading }
        var visible = leading.map { WorkspaceBarShellWidget(id: $0.name, size: size, lane: .leading) }
        let beforeHidden = try XCTUnwrap(order.place(of: "hidden"))
        BarEditGap(name: "clock@away", size: size, place: beforeHidden, order: order).project(&visible, in: .leading)
        XCTAssertEqual(visible.map(\.id), ["workspaces", BarEditGap.slot, "clock@home"])
    }

    private func island() -> WorkspaceBarIslandPanel {
        let fixtureDisplay: CGDirectDisplayID = 47
        let monitor = Monitor(
            id: .init(displayId: fixtureDisplay), displayId: fixtureDisplay,
            frame: screen, visibleFrame: screen, hasNotch: false, name: "Test"
        )
        let size = CGSize(width: unit, height: thickness)
        let slots = ["workspaces", "clock@home"].map {
            WorkspaceBarShellWidget(id: $0, size: size, lane: .leading)
        }
        let snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []), backgroundOpacity: 1, barHeight: thickness,
            shellWidgets: slots
        )
        let model = WorkspaceBarModel(snapshot: snapshot)
        model.zones = WorkspaceBarZones(notch: nil, mode: .off)
        let host = WorkspaceBarView(model: model, motionPolicy: MotionPolicy(animationsEnabled: false))
        let panel = WorkspaceBarPanel.defaultPanel()
        panel.setContentSize(CGSize(width: screen.width, height: thickness))
        return WorkspaceBarIslandPanel(
            panel: panel, rootView: host, resolved: WorkspaceBarSettings().resolved(for: monitor),
            monitor: monitor, appearance: nil
        )
    }

    func testInstallingTheTransparentCoverTurnsOffMousePassthrough() {
        let island = island()
        let view = BarEditOverlay(island: island, edge: .below, lanes: ShellLane.allCases)
        let registry = OwnedWindowRegistry()
        let panel = NoticePanel(contentRect: view.screenFrame, registry: registry, surfaceID: "click-through")
        defer {
            island.panel.contentView = nil
            registry.unregister(panel)
            panel.close()
        }
        panel.ignoresMouseEvents = true
        let cover = BarEditLayer.Cover(view: view, panel: panel)
        XCTAssertFalse(cover.panel.isOpaque)
        XCTAssertEqual(cover.panel.backgroundColor.alphaComponent, 0)
        XCTAssertFalse(cover.panel.ignoresMouseEvents)
        XCTAssertTrue(cover.panel.allowsToolTipsWhenApplicationIsInactive)
        XCTAssertTrue(cover.panel.contentView === view)
    }

    func testHostedGapMovesTheNextSlotAndClosingItRestoresBothSlots() throws {
        let island = island()
        defer { island.panel.contentView = nil }
        let overlay = BarEditOverlay(island: island, edge: .below, lanes: ShellLane.allCases)
        let host = island.hostingView
        host.layoutSubtreeIfNeeded()
        let before = overlay.track(order: order)
        XCTAssertEqual(before.slots.map(\.name), ["workspaces", "clock@home"])
        let drawing = BarEditDrawing(track: before, selected: nil)
        for slot in before.slots {
            XCTAssertEqual(slot.frame.width, unit)
            XCTAssertEqual(drawing.action(at: slot.frame.center), .widget(slot.name))
        }
        let next = try XCTUnwrap(before.slots.last)
        let size = CGSize(width: unit, height: thickness)
        host.rootView.editGap = BarEditGap(name: "extra", size: size, place: next.place, order: order)
        host.layoutSubtreeIfNeeded()
        var destination: CGRect?
        overlay.visitClips { clip in
            if clip.widgetID == BarEditGap.slot {
                destination = clip.window?.convertToScreen(clip.convert(clip.visibleSlot, to: nil))
            }
        }
        let landing = try XCTUnwrap(destination)
        XCTAssertEqual(landing.size, size)
        XCTAssertEqual(landing.minX, next.frame.minX)
        let opened = overlay.track(order: order)
        let shifted = try XCTUnwrap(opened.slots.last)
        XCTAssertEqual(next.name, shifted.name)
        XCTAssertEqual(shifted.frame.minX - next.frame.minX, size.width + WorkspaceBarZoneLayout.slotSpacing)
        host.rootView.editGap = nil
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(overlay.track(order: order).slots, before.slots)
    }

    func testOnlyAValidReleaseOnTheSameOrderCommits() throws {
        let track = try track(.below)
        let first = try XCTUnwrap(track.slots.first)
        let last = try XCTUnwrap(track.slots.last)
        let targets = BarEditTargets(tracks: [track], order: order, source: first.place)
        let after = track.axis.rect(
            track.axis.end(of: last.frame) - unit / 4, 0, unit / 4, thickness
        ).center
        let end = BarPlace(lane: .trailing, index: order[.trailing].count)
        XCTAssertEqual(targets.drop(at: after, current: order), end)
        XCTAssertNil(targets.drop(at: first.frame.center, current: order))
        XCTAssertNil(targets.drop(at: nil, current: order))
        XCTAssertNil(targets.drop(at: screen.center, current: order))
        var changed = order
        changed.remove(last.name)
        XCTAssertNil(targets.drop(at: after, current: changed))
        let gallery = BarEditTargets(tracks: [track], order: order, source: nil)
        XCTAssertEqual(gallery.drop(at: after, current: order), end)
        XCTAssertNil(gallery.drop(at: screen.center, current: order))
        XCTAssertNil(gallery.drop(at: nil, current: order))
    }

    func testSelectedPlusPointsAtTheNamedWidgetOnEveryEdge() throws {
        for edge in edges {
            let track = try track(edge)
            let place = try XCTUnwrap(order.place(of: "clock@home"))
            let zone = try XCTUnwrap(track.zones.first { $0.lane == place.lane })
            let start = track.marker(for: place, in: zone)
            let point = track.axis.rect(start, thickness, 0, BarEditTrack.band).center
            let drawing = BarEditDrawing(track: track, selected: place)
            XCTAssertEqual(drawing.action(at: point), .add(place))
        }
    }

    func testOutlinesAndBadgesNeverPaintOverIndicators() throws {
        let names = ["apple-menu@main", "clock", "privacy"]
        let bar = CGRect(x: 0, y: 0, width: CGFloat(names.count) * unit, height: thickness)
        let axis = BarEditTrack.Axis(bar: bar, edge: .below)
        let lanes = ShellLane.allCases
        let slots = names.enumerated().map { index, name in
            BarEditTrack.Slot(
                name: name, frame: axis.rect(CGFloat(index) * unit, 0, unit, thickness),
                place: BarPlace(lane: lanes[index], index: 0)
            )
        }
        let track = BarEditTrack(axis: axis, slots: slots, lanes: lanes, order: order, notch: nil)
        let drawing = BarEditDrawing(track: track, selected: slots.first?.place)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bar.width), pixelsHigh: Int(bar.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(bar)
        drawing.draw(dragging: nil, targets: nil)
        context.cgContext.flush()
        for slot in slots {
            let pixelColumns = Int(slot.frame.minX) ..< Int(slot.frame.maxX)
            let painted = pixelColumns.contains { column in
                (0 ..< bitmap.pixelsHigh).contains { row in
                    (bitmap.colorAt(x: column, y: row)?.alphaComponent ?? 0) > 0
                }
            }
            XCTAssertEqual(painted, slot.name == "clock", slot.name)
        }
    }
}
