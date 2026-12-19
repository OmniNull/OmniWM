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

    func testASurfaceWhoseRootAnimatesIsHeldThroughItsSlotMoveAndGlidesAfterIt() throws {
        addTeardownBlock { @MainActor in ShellHostCommit.flush() }
        let still = try placedSurface(animate: nil)
        still.clip.setFrameOrigin(CGPoint(x: still.clip.frame.minX, y: still.clip.frame.minY + 12))
        XCTAssertNil(still.view.layer?.animationKeys())
        XCTAssertEqual(still.view.layer?.value(forKeyPath: "sublayerTransform.translation.y") as? CGFloat, 0)

        let gliding = try placedSurface(animate: "spring")
        XCTAssertNil(gliding.view.layer?.animationKeys(), "the first placement draws in place")
        let layer = try XCTUnwrap(gliding.view.layer)
        let before = gliding.view.convert(gliding.view.bounds, to: nil)
        gliding.clip.setFrameOrigin(CGPoint(x: gliding.clip.frame.minX, y: gliding.clip.frame.minY + 12))
        let after = gliding.view.convert(gliding.view.bounds, to: nil)
        let offset = after.maxY - before.maxY
        XCTAssertNotEqual(offset, 0)
        // The commit that moves the view keeps the content where it was; the
        // engine's renders may land before it, so nothing animates yet.
        XCTAssertNil(layer.animationKeys())
        XCTAssertEqual(layer.value(forKeyPath: "sublayerTransform.translation.y") as? CGFloat, offset)

        // After that commit, the content glides into place in one transaction
        // with the renders held behind it. Run in an open transaction, the
        // glide can be read before it commits to a window that never draws.
        let run = ShellHostCommit.run
        ShellHostCommit.run = { $0() }
        addTeardownBlock { @MainActor in ShellHostCommit.run = run }
        CATransaction.begin()
        defer { CATransaction.commit() }
        ShellHostCommit.flush()
        XCTAssertEqual(layer.value(forKeyPath: "sublayerTransform.translation.y") as? CGFloat, 0)
        let keys = try XCTUnwrap(layer.animationKeys())
        XCTAssertEqual(keys.count, 1)
        let glide = try XCTUnwrap(layer.animation(forKey: keys[0]) as? CABasicAnimation)
        XCTAssertEqual(glide.keyPath, "sublayerTransform.translation.y")
        XCTAssertTrue(glide.isAdditive)
        XCTAssertEqual(glide.fromValue as? CGFloat, offset)
        XCTAssertEqual(glide.toValue as? CGFloat, 0)
        withExtendedLifetime([still.window, gliding.window]) {}
    }

    func testAnAnimatedRenderOfAPlacedSurfaceWaitsForTheHostCommit() throws {
        addTeardownBlock { @MainActor in ShellHostCommit.flush() }
        let placed = try placedSurface(animate: "spring", width: "40 + n")
        let scene = placed.widget.surface.scene
        ShellHostCommit.flush()
        ShellLayerScene.engineQueue.sync {}
        XCTAssertFalse(ShellHostCommit.holds(scene))
        placed.widget.render(ShellBarData())
        XCTAssertTrue(ShellHostCommit.holds(scene), "an engine commit could land before the host's move")
        XCTAssertTrue(ShellHostCommit.awaitsHost(scene), "a trailing slot moves when its widget grows")
        placed.clip.setFrameOrigin(CGPoint(x: placed.clip.frame.minX, y: placed.clip.frame.minY - 1))
        XCTAssertFalse(ShellHostCommit.awaitsHost(scene))
        XCTAssertTrue(ShellHostCommit.holds(scene), "held until the commit that carries the move")
        ShellHostCommit.expire()
        XCTAssertTrue(ShellHostCommit.holds(scene), "a timeout still waits for the commit that carries the move")
        placed.widget.render(ShellBarData())
        XCTAssertTrue(ShellHostCommit.awaitsHost(scene))
        XCTAssertFalse(ShellHostCommit.releases, "an earlier timeout must not release a new wait")
        ShellHostCommit.flush()
        placed.widget.render(ShellBarData())
        ShellHostCommit.expire()
        placed.widget.render(ShellBarData())
        XCTAssertFalse(ShellHostCommit.releases, "a render that joins an expired wait gets its own wait")
        ShellHostCommit.expire()
        placed.widget.render(ShellBarData())
        XCTAssertTrue(ShellHostCommit.releases, "a wait reopens once, so renders can't defer it forever")
        ShellHostCommit.flush()
        placed.widget.render(ShellBarData())
        placed.clip.setFrameOrigin(CGPoint(x: placed.clip.frame.minX, y: placed.clip.frame.minY - 1))
        placed.widget.render(ShellBarData())
        let reopened = ShellHostCommit.generation
        placed.clip.setFrameOrigin(CGPoint(x: placed.clip.frame.minX, y: placed.clip.frame.minY - 1))
        placed.widget.render(ShellBarData())
        XCTAssertTrue(ShellHostCommit.awaitsHost(scene))
        XCTAssertEqual(ShellHostCommit.generation, reopened, "a move and a render can't restart the deadline twice")
        ShellHostCommit.flush()
        XCTAssertFalse(ShellHostCommit.holds(scene))

        let leading = try placedSurface(animate: "spring", width: "40 + n", lane: .leading)
        leading.widget.render(ShellBarData())
        XCTAssertTrue(ShellHostCommit.holds(leading.widget.surface.scene))
        XCTAssertFalse(ShellHostCommit.awaitsHost(leading.widget.surface.scene), "a leading slot grows in place")
        withExtendedLifetime([placed.window, leading.window]) {}
    }

    private func placedSurface(
        animate: String?,
        width: String = "40",
        lane: ShellLane = .trailing
    ) throws -> PlacedSurface {
        let motion = animate.map { ", animate = '\($0)'" } ?? ""
        let widget = try ShellRenderedWidget(
            name: "glide",
            source: "local n = 0 function render(ctx) n += 1 return ui.box{ w = \(width), h = 20\(motion) } end",
            resources: ShellResources(motion: MotionPolicy())
        )
        widget.render(ShellBarData())
        let size = widget.surface.size
        let view = widget.surface.view
        let host = NSHostingView(rootView: ShellWidgetSlot(
            widget: WorkspaceBarShellWidget(id: "glide", size: size, lane: lane),
            view: view
        ))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 3),
            styleMask: .borderless, backing: .buffered, defer: true
        )
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Off screen the window is occluded; a bar on screen shows.
        widget.surface.setVisible(true)
        return try PlacedSurface(
            view: view, clip: XCTUnwrap(view.superview as? ShellWidgetClipView), window: window, widget: widget
        )
    }
}

@MainActor
private struct PlacedSurface {
    let view: ShellSurfaceView
    let clip: ShellWidgetClipView
    let window: NSWindow
    let widget: ShellRenderedWidget
}

@MainActor
private final class MoveCounter: NSObject {
    var count = 0

    @objc func moved() {
        count += 1
    }
}
