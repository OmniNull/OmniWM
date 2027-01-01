// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import SwiftUI
import XCTest

@MainActor
final class WorkspaceBarEdgeInputTests: XCTestCase {
    @MainActor
    private struct Bar {
        let panel: WorkspaceBarPanel
        let host: WorkspaceBarHostingView
        let widgets: [String: ShellRenderedWidget]

        func frame(_ name: String) throws -> CGRect {
            let view = try XCTUnwrap(widgets[name]).surface.view
            return view.convert(view.bounds, to: host)
        }

        func view(at point: CGPoint) -> NSView? {
            host.hitTest(host.convert(point, to: host.superview))
        }

        func owner(at point: CGPoint) -> String? {
            guard let hit = view(at: point) else { return nil }
            return widgets.first { hit.isDescendant(of: $0.value.surface.view) }?.key
        }

        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: host.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
    }

    private let depth: CGFloat = 28
    private let length: CGFloat = 800

    private func bar(
        _ lanes: [(name: String, lane: ShellLane)], position: WorkspaceBarPosition = .overlappingMenuBar,
        zones: WorkspaceBarZones? = WorkspaceBarZones(notch: nil, mode: .off), strip: CGFloat = 2,
        failures: [ShellWidgetFailure] = []
    ) throws -> Bar {
        let vertical = position == .left
        let thickness = depth + 2 * strip
        let size = vertical ? "w = \(depth), h = 60" : "w = 60, h = \(depth)"
        var widgets: [String: ShellRenderedWidget] = [:]
        for (name, _) in lanes {
            let widget = try ShellRenderedWidget(name: name, source: """
            function render(ctx)
                return ui.box{
                    \(size), hover = "accent", onClick = "focus \(name)", target = "window \(name)", drag = true,
                }
            end
            """)
            widget.render(ShellBarData())
            widgets[name] = widget
        }
        var snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []), backgroundOpacity: 1, barHeight: thickness,
            orientation: vertical ? .vertical : .horizontal,
            shellWidgets: (failures.isEmpty ? [] : [WorkspaceBarShellWidget(
                id: ShellFailureBadge.slot, size: ShellFailureBadge.size, lane: .trailing
            )]) + lanes.compactMap { entry in
                widgets[entry.name].map {
                    WorkspaceBarShellWidget(id: entry.name, size: $0.surface.size, lane: entry.lane)
                }
            }
        )
        snapshot.shellFailures = failures
        let model = WorkspaceBarModel(snapshot: snapshot)
        model.zones = zones
        let host = WorkspaceBarHostingView(rootView: WorkspaceBarView(
            model: model, motionPolicy: MotionPolicy(animationsEnabled: false),
            shellSurface: { widgets[$0]?.surface.view }
        ))
        host.sizingOptions = []
        let panel = WorkspaceBarPanel.defaultPanel()
        panel.setContentSize(
            vertical
                ? CGSize(width: thickness, height: length) : CGSize(width: length, height: thickness)
        )
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        return Bar(panel: panel, host: host, widgets: widgets)
    }

    private func click(_ bar: Bar, at point: CGPoint) throws -> [String] {
        let counts = bar.widgets.mapValues(\.clicks.count)
        let target = bar.view(at: point)
        target?.mouseDown(with: try bar.event(.leftMouseDown, at: point))
        target?.mouseUp(with: try bar.event(.leftMouseUp, at: point))
        return bar.widgets.filter { $0.value.clicks.count > counts[$0.key] ?? 0 }.map(\.key)
    }

    func testAClickAtTheScreenEdgeReachesTheWidgetBelowIt() throws {
        let bar = try bar([("left", .leading), ("center", .center), ("right", .trailing)])
        defer { bar.panel.contentView = nil }
        for name in ["left", "center", "right"] {
            let frame = try bar.frame(name)
            XCTAssertGreaterThan(frame.minY, bar.host.bounds.minY, name)
            for y in [bar.host.bounds.minY, frame.minY / 2, bar.host.bounds.maxY] {
                XCTAssertEqual(bar.owner(at: CGPoint(x: frame.midX, y: y)), name, "\(name) at \(y)")
                XCTAssertEqual(try click(bar, at: CGPoint(x: frame.midX, y: y)), [name], "\(name) at \(y)")
            }
            XCTAssertEqual(try click(bar, at: CGPoint(x: frame.midX, y: frame.midY)), [name])
        }
    }

    func testTheOutermostWidgetsOwnTheCornersAndGapsStayEmpty() throws {
        let bar = try bar([("left", .leading), ("center", .center), ("right", .trailing)])
        defer { bar.panel.contentView = nil }
        let bounds = bar.host.bounds
        let left = try bar.frame("left")
        let center = try bar.frame("center")
        let right = try bar.frame("right")
        XCTAssertEqual(left.minX, WorkspaceBarZoneLayout.edgeInset)
        for y in [bounds.minY, bounds.midY, bounds.maxY] {
            XCTAssertEqual(bar.owner(at: CGPoint(x: bounds.minX, y: y)), "left", "\(y)")
            XCTAssertEqual(bar.owner(at: CGPoint(x: bounds.maxX, y: y)), "right", "\(y)")
            XCTAssertNil(bar.owner(at: CGPoint(x: (left.maxX + center.minX) / 2, y: y)), "\(y)")
            XCTAssertNil(bar.owner(at: CGPoint(x: (center.maxX + right.minX) / 2, y: y)), "\(y)")
            XCTAssertNil(bar.owner(at: CGPoint(x: left.maxX, y: y)), "\(y)")
        }
        XCTAssertEqual(try click(bar, at: .zero), ["left"])
        XCTAssertEqual(try click(bar, at: CGPoint(x: bounds.maxX, y: bounds.minY)), ["right"])
        XCTAssertEqual(try click(bar, at: CGPoint(x: (left.maxX + center.minX) / 2, y: bounds.minY)), [])
    }

    func testAWidgetFarFromTheEndsOwnsOnlyItsOwnWidth() throws {
        let bar = try bar([("center", .center)])
        defer { bar.panel.contentView = nil }
        let bounds = bar.host.bounds
        for x in [bounds.minX, bounds.maxX] {
            XCTAssertNil(bar.owner(at: CGPoint(x: x, y: bounds.minY)))
        }
        XCTAssertEqual(bar.owner(at: CGPoint(x: bounds.midX, y: bounds.minY)), "center")
    }

    func testTheEndsFollowTheBarWhenOnlyItsLengthChanges() throws {
        let bar = try bar([("left", .leading)])
        defer { bar.panel.contentView = nil }
        let left = try bar.frame("left")
        let behind = CGPoint(x: left.maxX + WorkspaceBarZoneLayout.edgeInset / 2, y: left.midY)
        XCTAssertNil(bar.owner(at: behind))
        for (length, owner) in [(left.maxX + WorkspaceBarZoneLayout.edgeInset, "left"), (length, nil)] {
            bar.panel.setContentSize(CGSize(width: length, height: bar.host.bounds.height))
            bar.host.layoutSubtreeIfNeeded()
            XCTAssertEqual(try bar.frame("left"), left)
            XCTAssertEqual(bar.owner(at: behind), owner, "\(length)")
        }
    }

    func testABarOnTheLeftEdgeReachesItsOuterEdgeAndCorners() throws {
        let bar = try bar([("top", .leading), ("bottom", .trailing)], position: .left)
        defer { bar.panel.contentView = nil }
        let bounds = bar.host.bounds
        let top = try bar.frame("top")
        XCTAssertGreaterThan(top.minX, bounds.minX)
        XCTAssertEqual(try click(bar, at: CGPoint(x: bounds.minX, y: top.midY)), ["top"])
        XCTAssertEqual(try click(bar, at: CGPoint(x: bounds.minX, y: bounds.minY)), ["top"])
        XCTAssertEqual(try click(bar, at: CGPoint(x: bounds.minX, y: bounds.maxY)), ["bottom"])
        XCTAssertNil(bar.owner(at: CGPoint(x: bounds.minX, y: bounds.midY)))
    }

    func testTheFailureBadgeKeepsThePointsBesideAWidget() throws {
        let failure = ShellWidgetFailure(
            widget: "right", message: "broken", source: FileManager.default.temporaryDirectory
        )
        let bar = try bar([("left", .leading), ("right", .trailing)], failures: [failure])
        defer { bar.panel.contentView = nil }
        let widget = try XCTUnwrap(bar.widgets["right"])
        let frame = try bar.frame("right")
        let badge = CGPoint(
            x: frame.minX - WorkspaceBarZoneLayout.slotSpacing - ShellFailureBadge.size.width / 2, y: frame.midY
        )
        XCTAssertNotNil(bar.view(at: badge))
        XCTAssertNil(bar.owner(at: badge))
        widget.surface.view.mouseDown(with: try bar.event(.leftMouseDown, at: CGPoint(x: frame.midX, y: frame.midY)))
        widget.surface.view.mouseUp(with: try bar.event(.leftMouseUp, at: badge))
        XCTAssertEqual(widget.clicks.count, 0)
        widget.surface.view.mouseMoved(with: try bar.event(.mouseMoved, at: badge))
        XCTAssertTrue(widget.surface.hovered.isEmpty)
        XCTAssertEqual(try click(bar, at: CGPoint(x: bar.host.bounds.maxX, y: bar.host.bounds.minY)), ["right"])
    }

    func testADragFromTheScreenEdgeMovesAsFarAsThePointer() throws {
        let threshold = ShellWidgetSurface.dragThreshold
        let bar = try bar([("left", .leading)], strip: 2 * threshold)
        defer { bar.panel.contentView = nil }
        let widget = try XCTUnwrap(bar.widgets["left"])
        var drags = 0
        widget.surface.onDrag = { _ in drags += 1 }
        let start = CGPoint(x: try bar.frame("left").midX, y: bar.host.bounds.minY)
        let view = try XCTUnwrap(bar.view(at: start))
        view.mouseDown(with: try bar.event(.leftMouseDown, at: start))
        for (distance, expected) in [(threshold / 2, 0), (threshold, 1)] {
            let point = CGPoint(x: start.x + distance, y: start.y)
            view.mouseDragged(with: try bar.event(.leftMouseDragged, at: point))
            XCTAssertEqual(drags, expected, "\(distance)")
        }
        view.mouseUp(with: try bar.event(.leftMouseUp, at: start))
        XCTAssertEqual(widget.clicks.count, 0)
        XCTAssertEqual(try click(bar, at: start), ["left"])
    }

    func testHoverAtTheScreenEdgeLightsUpTheWidgetBelowIt() throws {
        let bar = try bar([("left", .leading), ("right", .trailing)])
        defer { bar.panel.contentView = nil }
        let left = try XCTUnwrap(bar.widgets["left"]).surface
        let right = try XCTUnwrap(bar.widgets["right"]).surface
        let edge = CGPoint(x: try bar.frame("left").midX, y: bar.host.bounds.minY)
        XCTAssertTrue(left.view.visibleRect.contains(left.view.convert(edge, from: bar.host)))
        for surface in [left, right] {
            surface.view.mouseMoved(with: try bar.event(.mouseMoved, at: edge))
        }
        XCTAssertFalse(left.hovered.isEmpty)
        XCTAssertTrue(right.hovered.isEmpty)
        left.view.mouseMoved(with: try bar.event(.mouseMoved, at: CGPoint(x: bar.host.bounds.midX, y: edge.y)))
        XCTAssertTrue(left.hovered.isEmpty)
    }
}
