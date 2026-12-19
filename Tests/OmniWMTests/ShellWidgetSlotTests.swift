// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class ShellWidgetSlotTests: XCTestCase {
    func testSlotHostsTheReplacementSurfaceView() {
        let widget = WorkspaceBarShellWidget(id: "clock", size: CGSize(width: 40, height: 20), lane: .trailing)
        let first = NSView()
        let replacement = NSView()
        let host = NSHostingView(rootView: ShellWidgetSlot(widget: widget, view: first))
        host.frame = CGRect(x: 0, y: 0, width: 80, height: 24)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(first.isDescendant(of: host))

        host.rootView = ShellWidgetSlot(widget: widget, view: replacement)
        host.layoutSubtreeIfNeeded()

        XCTAssertTrue(replacement.isDescendant(of: host))
        XCTAssertFalse(first.isDescendant(of: host))
    }

    func testACutSlotClipsItsWidgetAndKeepsTheStartOrEndOfItsLane() throws {
        let size = CGSize(width: 40, height: 20)
        let visible = size.width / 2
        for lane in [ShellLane.leading, .center, .trailing] {
            let view = NSView()
            let host = NSHostingView(rootView: ShellWidgetSlot(
                widget: WorkspaceBarShellWidget(id: "clock", size: size, lane: lane),
                view: view,
                cuttable: true
            ).frame(width: visible, height: size.height))
            host.frame = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height)
            host.layoutSubtreeIfNeeded()
            let clip = try XCTUnwrap(view.superview as? ShellWidgetClipView)
            XCTAssertEqual(clip.frame.size, CGSize(width: visible, height: size.height), "\(lane)")
            XCTAssertTrue(clip.clipsToBounds, "\(lane)")
            XCTAssertEqual(
                view.frame,
                CGRect(origin: CGPoint(x: lane == .trailing ? visible - size.width : 0, y: 0), size: size),
                "\(lane)"
            )
        }
    }

    func testASlotOutsideTheLaneLayoutKeepsItsWidthUnderANarrowProposal() throws {
        let size = CGSize(width: 40, height: 20)
        let view = NSView()
        let host = NSHostingView(rootView: ShellWidgetSlot(
            widget: WorkspaceBarShellWidget(id: "clock", size: size, lane: .leading),
            view: view
        ).frame(width: size.width / 2, height: size.height))
        host.frame = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height)
        host.layoutSubtreeIfNeeded()
        let clip = try XCTUnwrap(view.superview as? ShellWidgetClipView)
        XCTAssertEqual(clip.frame.size, size)
        XCTAssertFalse(clip.clipsToBounds)
    }

    func testAFailingSlotClipsItsBadgeWithItsWidgetAndHidesBothWithoutRoom() throws {
        let size = CGSize(width: 40, height: 20)
        let failure = ShellWidgetFailure(message: "boom", source: URL(fileURLWithPath: "/tmp/clock/init.luau"))
        var hosts: [NSView] = []
        func place(lane: ShellLane, width: CGFloat?) throws -> (clip: ShellWidgetClipView, view: NSView) {
            let view = NSView()
            let slot = ShellWidgetSlot(
                widget: WorkspaceBarShellWidget(id: "clock", size: size, lane: lane, failure: failure),
                view: view,
                cuttable: true
            )
            let host: NSView = if let width {
                NSHostingView(rootView: slot.frame(width: width, height: size.height))
            } else {
                NSHostingView(rootView: slot)
            }
            host.frame = CGRect(x: 0, y: 0, width: size.width * 4, height: size.height)
            host.layoutSubtreeIfNeeded()
            hosts.append(host)
            return (try XCTUnwrap(view.superview as? ShellWidgetClipView), view)
        }

        let whole = try place(lane: .leading, width: nil)
        let badge = try XCTUnwrap(whole.clip.badgeView)
        let mark = badge.fittingSize
        let natural = mark.width + ShellWidgetClipView.badgeGap + size.width
        XCTAssertEqual(badge.frame.size, mark)
        XCTAssertEqual(whole.clip.frame.width, natural)
        XCTAssertFalse(whole.clip.clipsToBounds)
        XCTAssertEqual(badge.frame.minX, 0)
        XCTAssertEqual(whole.view.frame.minX, mark.width + ShellWidgetClipView.badgeGap)

        let partial = natural - size.width / 2
        let start = try place(lane: .leading, width: partial)
        XCTAssertEqual(start.clip.frame.width, partial)
        XCTAssertTrue(start.clip.clipsToBounds)
        XCTAssertEqual(try XCTUnwrap(start.clip.badgeView).frame.minX, 0)
        XCTAssertEqual(start.view.frame.minX, mark.width + ShellWidgetClipView.badgeGap)

        let end = try place(lane: .trailing, width: partial)
        XCTAssertTrue(end.clip.clipsToBounds)
        XCTAssertEqual(try XCTUnwrap(end.clip.badgeView).frame.minX, partial - natural)
        XCTAssertEqual(end.view.frame.maxX, partial)

        let none = try place(lane: .leading, width: 0)
        XCTAssertEqual(none.clip.frame.width, 0)
        XCTAssertTrue(none.clip.clipsToBounds)
        let container = try XCTUnwrap(none.clip.superview)
        for x in [mark.width / 2, mark.width + ShellWidgetClipView.badgeGap + size.width / 2] {
            XCTAssertNil(none.clip.hitTest(container.convert(CGPoint(x: x, y: size.height / 2), from: none.clip)))
        }
        withExtendedLifetime(hosts) {}
    }

    func testACutSlotTellsItsSurfaceWhichPartIsVisible() throws {
        let widget = try ShellRenderedWidget(
            name: "wide",
            source: "function render(ctx) return ui.box{ w = 40, h = 20 } end"
        )
        widget.render(ShellBarData())
        let size = widget.surface.size
        var hosts: [NSView] = []
        func place(_ lane: ShellLane, width: CGFloat?) {
            let slot = ShellWidgetSlot(
                widget: WorkspaceBarShellWidget(id: "wide", size: size, lane: lane),
                view: widget.surface.view,
                cuttable: true
            )
            let host: NSView = if let width {
                NSHostingView(rootView: slot.frame(width: width, height: size.height))
            } else {
                NSHostingView(rootView: slot)
            }
            host.frame = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height)
            host.layoutSubtreeIfNeeded()
            hosts.append(host)
        }
        let shown = size.width / 2
        place(.leading, width: shown)
        XCTAssertEqual(widget.surface.visibleBounds, CGRect(x: 0, y: 0, width: shown, height: size.height))
        place(.trailing, width: shown)
        XCTAssertEqual(
            widget.surface.visibleBounds,
            CGRect(x: size.width - shown, y: 0, width: shown, height: size.height)
        )
        place(.leading, width: nil)
        XCTAssertNil(widget.surface.visibleBounds)
        withExtendedLifetime(hosts) {}
    }

    func testReleasingAButtonInTheCutPartOfASlotCancelsTheClick() throws {
        let widget = try ShellRenderedWidget(name: "wide-button", source: """
        function render(ctx)
            return ui.box{ w = 40, h = 20, onPress = function() end, onClick = 'focus left' }
        end
        """)
        widget.render(ShellBarData())
        let size = widget.surface.size
        let view = widget.surface.view
        let slot = ShellWidgetSlot(
            widget: WorkspaceBarShellWidget(id: "wide-button", size: size, lane: .leading),
            view: view,
            cuttable: true
        )
        let host = NSHostingView(rootView: slot.frame(width: size.width / 2, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let shown = try XCTUnwrap(widget.surface.visibleBounds)
        let inside = CGPoint(x: shown.midX, y: shown.midY)
        let outside = CGPoint(x: (shown.maxX + view.bounds.maxX) / 2, y: shown.midY)
        XCTAssertTrue(view.bounds.contains(outside))
        XCTAssertFalse(shown.contains(outside))

        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0
            ))
        }

        view.mouseDown(with: try event(.leftMouseDown, at: inside))
        view.mouseDragged(with: try event(.leftMouseDragged, at: outside))
        view.mouseUp(with: try event(.leftMouseUp, at: outside))
        XCTAssertEqual(widget.events.map(\.event.phase), [.down, .cancel])

        widget.events.removeAll()
        view.mouseDown(with: try event(.leftMouseDown, at: inside))
        view.mouseUp(with: try event(.leftMouseUp, at: inside))
        XCTAssertEqual(widget.events.map(\.event.phase), [.down, .up, nil])
        withExtendedLifetime(host) {}
    }

    func testAnUncutSlotLeavesItsWidgetUnclippedAndFollowsItsHostsMoves() throws {
        let size = CGSize(width: 40, height: 20)
        let view = NSView()
        let host = NSHostingView(rootView: ShellWidgetSlot(
            widget: WorkspaceBarShellWidget(id: "clock", size: size, lane: .trailing),
            view: view
        ))
        host.frame = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height)
        host.layoutSubtreeIfNeeded()
        let clip = try XCTUnwrap(view.superview as? ShellWidgetClipView)
        XCTAssertFalse(clip.clipsToBounds)
        XCTAssertEqual(view.frame, CGRect(origin: .zero, size: size))

        let moves = MoveCounter()
        NotificationCenter.default.addObserver(
            moves,
            selector: #selector(MoveCounter.moved),
            name: NSView.frameDidChangeNotification,
            object: clip
        )
        defer { NotificationCenter.default.removeObserver(moves) }
        let container = try XCTUnwrap(clip.superview)
        container.setFrameOrigin(CGPoint(x: container.frame.minX + size.width, y: container.frame.minY))
        XCTAssertEqual(moves.count, 1)
    }

    func testTrailingResizeOffsetsOnlyTheSceneUntilTheSlotCatchesUp() throws {
        let unit: CGFloat = 24
        let widget = try ShellRenderedWidget(name: "resize", source: """
        function render(ctx)
            return ui.row{ animate = "spring", gap = 0,
                ui.box{ key = "pad", w = ctx.data.width, h = \(unit), animate = "spring" },
                ui.input{ key = "field", w = \(unit), h = \(unit), onChange = function() end } }
        end
        """, resources: ShellResources(motion: MotionPolicy()))
        let surface = widget.surface
        let scene = surface.scene
        let zones = WorkspaceBarZones(notch: nil, mode: .off)
        func slot() -> ShellWidgetSlot {
            ShellWidgetSlot(
                widget: WorkspaceBarShellWidget(id: "resize", size: surface.size, lane: .trailing),
                view: surface.view, cuttable: true, resizeAnchor: zones.resizeAnchor(for: .trailing, vertical: false)
            )
        }
        widget.set("width") { $0.number(unit) }
        widget.render(ShellBarData())
        let host = NSHostingView(rootView: slot())
        host.frame = CGRect(origin: .zero, size: surface.size)
        host.layoutSubtreeIfNeeded()
        let input = try XCTUnwrap(surface.textInputs.values.first)
        let root = surface.layout.core.rootHandle.slot
        let child = input.handle.slot

        let wider = unit * 2
        widget.set("width") { $0.number(wider) }
        widget.render(ShellBarData())
        let delta = wider - unit
        try ShellLayerScene.engineQueue.sync {
            XCTAssertEqual(try XCTUnwrap(scene.layers[root]).position.x, -delta)
            XCTAssertEqual(try XCTUnwrap(scene.layers[child]).position.x, wider)
        }
        XCTAssertEqual(scene.container.position, .zero)
        host.rootView = slot()
        host.frame.size = surface.size
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(scene.container.position, CGPoint(x: delta, y: 0))
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(surface.view.layer).sublayerTransform))
        XCTAssertTrue(input.view.superview === surface.view)
        XCTAssertEqual(input.view.frame, CGRect(x: wider, y: 0, width: unit, height: unit))
    }

    func testResizingWidgetYieldsToANativeControlAtTheVisiblePoint() throws {
        let motion = MotionPolicy()
        let widget = try ShellRenderedWidget(name: "button", source: """
        function render(ctx)
            return ui.box{ w = ctx.data.width, h = 20, animate = "spring", onClick = "focus left" }
        end
        """, resources: ShellResources(motion: motion))
        let width: CGFloat = 40
        widget.set("width") { $0.number(width) }
        widget.render(ShellBarData())
        let size = widget.surface.size
        let view = widget.surface.view
        let snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []),
            backgroundOpacity: 1, barHeight: size.height * 2,
            shellWidgets: [WorkspaceBarShellWidget(id: "button", size: size, lane: .trailing)]
        )
        let model = WorkspaceBarModel(snapshot: snapshot)
        model.zones = WorkspaceBarZones(notch: nil, mode: .off)
        let host = WorkspaceBarHostingView(rootView: WorkspaceBarView(
            model: model, motionPolicy: motion, shellSurface: { _ in view }
        ))
        let panel = WorkspaceBarPanel.defaultPanel()
        panel.setContentSize(CGSize(width: width * 4, height: snapshot.barHeight))
        host.sizingOptions = []
        panel.contentView = host
        defer { panel.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let control = NSButton(frame: view.bounds)
        view.addSubview(control)
        let point = view.convert(CGPoint(x: size.width / 2, y: size.height / 2), to: host.superview)
        XCTAssertTrue(host.hitTest(point) === control)

        widget.set("width") { $0.number(width * 2) }
        widget.render(ShellBarData())
        XCTAssertTrue(view.isResizingBar)
        XCTAssertTrue(host.hitTest(point) === control)
    }

    func testReleaseChecksTheVisiblePointBeforeMappingTheAnimatedButton() throws {
        let widget = try ShellRenderedWidget(name: "button", source: """
        function render(ctx)
            return ui.box{ w = 80, h = 20, onClick = "focus left" }
        end
        """)
        widget.render(ShellBarData())
        let surface = widget.surface
        let bounds = CGRect(origin: .zero, size: surface.size)
        let clip = bounds.divided(atDistance: bounds.width / 2, from: .maxXEdge)
        surface.setVisibleBounds(clip.slice)
        let visible = CGPoint(x: clip.slice.midX, y: bounds.midY)
        let hidden = CGPoint(x: clip.remainder.midX, y: bounds.midY)
        let event = ShellEvent(button: .left)

        surface.press(at: visible)
        surface.releaseFromMouse(visiblePoint: hidden, at: visible, event: event, timestamp: 0)
        XCTAssertTrue(widget.clicks.isEmpty)
        surface.press(at: hidden)
        surface.releaseFromMouse(visiblePoint: visible, at: hidden, event: event, timestamp: 0)
        XCTAssertEqual(widget.clicks.map(\.action), ["focus left"])
    }
}

@MainActor
private final class MoveCounter: NSObject {
    var count = 0

    @objc func moved() {
        count += 1
    }
}
