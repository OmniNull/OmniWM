// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewViewInteractionTests: XCTestCase {
    private final class Recorder {
        var selected: [WindowHandle] = []
        var closed: [WindowHandle] = []
        var dismissals = 0
        var dragBegins: [(handle: WindowHandle, start: CGPoint)] = []
        var dragUpdates: [CGPoint] = []
        var dragEnds: [CGPoint] = []
        var workspaces: [WorkspaceDescriptor.ID] = []
        var named: [WorkspaceDescriptor.ID] = []
        var controls: [OverviewControl] = []
        var pans: [CGVector] = []
        var pinches: [(pinch: OverviewPinch, point: CGPoint)] = []
    }

    private let cardFrame = CGRect(x: 100, y: 100, width: 200, height: 140)
    private let cardInterior = CGPoint(x: 200, y: 170)
    private let outside = CGPoint(x: 750, y: 40)

    func testPressAndReleaseActivatesThePressedCardOnMouseUp() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }

        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: cardInterior, in: surface.panel))
        XCTAssertTrue(surface.recorder.selected.isEmpty)

        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: cardInterior, in: surface.panel))

        XCTAssertEqual(surface.recorder.selected, [surface.item.handle])
        XCTAssertTrue(surface.recorder.dragBegins.isEmpty)
        XCTAssertEqual(surface.recorder.dismissals, 0)
    }

    func testMovingPastThresholdDragsWithoutModifier() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let moved = CGPoint(x: cardInterior.x + 4, y: cardInterior.y + 8)
        let released = CGPoint(x: 520, y: 400)

        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: cardInterior, in: surface.panel))
        surface.view.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: moved, in: surface.panel))
        surface.view.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: released, in: surface.panel))
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: released, in: surface.panel))

        XCTAssertEqual(surface.recorder.dragBegins.count, 1)
        XCTAssertTrue(surface.recorder.dragBegins.first?.handle === surface.item.handle)
        XCTAssertEqual(surface.recorder.dragBegins.first?.start, cardInterior)
        XCTAssertEqual(surface.recorder.dragUpdates, [moved, released])
        XCTAssertEqual(surface.recorder.dragEnds, [released])
        XCTAssertTrue(surface.recorder.selected.isEmpty)
    }

    func testMovingUnderThresholdStillActivates() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let jitter = CGPoint(x: cardInterior.x + 3, y: cardInterior.y + 2)

        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: cardInterior, in: surface.panel))
        surface.view.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: jitter, in: surface.panel))
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: jitter, in: surface.panel))

        XCTAssertTrue(surface.recorder.dragBegins.isEmpty)
        XCTAssertTrue(surface.recorder.dragUpdates.isEmpty)
        XCTAssertEqual(surface.recorder.selected, [surface.item.handle])
    }

    func testOptionDragStillDrags() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let moved = CGPoint(x: cardInterior.x + 10, y: cardInterior.y)

        surface.view.mouseDown(with: try mouseEvent(
            .leftMouseDown,
            at: cardInterior,
            modifiers: .option,
            in: surface.panel
        ))
        surface.view.mouseDragged(with: try mouseEvent(
            .leftMouseDragged,
            at: moved,
            modifiers: .option,
            in: surface.panel
        ))
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: moved, modifiers: .option, in: surface.panel))

        XCTAssertEqual(surface.recorder.dragBegins.count, 1)
        XCTAssertEqual(surface.recorder.dragEnds, [moved])
        XCTAssertTrue(surface.recorder.selected.isEmpty)
    }

    func testCloseButtonClosesOnMouseDownWithoutArmingADrag() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let closeButton = try closeButtonCenter(of: surface.item, in: surface.view)

        surface.view.mouseMoved(with: try mouseEvent(.mouseMoved, at: closeButton, in: surface.panel))
        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: closeButton, in: surface.panel))
        XCTAssertEqual(surface.recorder.closed, [surface.item.handle])
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: closeButton, in: surface.panel))

        XCTAssertEqual(surface.recorder.closed, [surface.item.handle])
        XCTAssertTrue(surface.recorder.selected.isEmpty)
        XCTAssertTrue(surface.recorder.dragBegins.isEmpty)
    }

    func testAnInvisibleCloseButtonGoesToTheWindowInsteadOfClosingIt() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let closeButton = try closeButtonCenter(of: surface.item, in: surface.view)

        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: closeButton, in: surface.panel))
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: closeButton, in: surface.panel))

        XCTAssertTrue(surface.recorder.closed.isEmpty)
        XCTAssertEqual(surface.recorder.selected, [surface.item.handle])
    }

    func testClearSearchHasItsOwnHitTargetWithoutDismissal() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        var layout = surface.view.layout
        layout.searchBarFrame = CGRect(x: 200, y: 520, width: 400, height: 44)
        surface.view.updateLayout(layout, state: .open, searchQuery: "Missing", selectedWindowHandle: nil)
        var cleared = 0
        surface.view.onClearSearch = { cleared += 1 }
        let frame = layout.searchClearFrame
        surface.view.mouseDown(with: try mouseEvent(
            .leftMouseDown, at: CGPoint(x: frame.midX, y: frame.midY), in: surface.panel
        ))
        XCTAssertEqual(cleared, 1)
        XCTAssertEqual(surface.recorder.dismissals, 0)
        XCTAssertTrue(surface.recorder.selected.isEmpty)
    }

    func testLocalPinchMonitorKeepsThePanelUnderTheInitialPointer() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let controller = WindowAdmissionTestSupport.controller(prefix: "OverviewPinchRouting")
        controller.motionPolicy.animationsEnabled = false
        let frames = [surface.view.frame, surface.view.frame.offsetBy(dx: surface.view.frame.width, dy: 0)]
        controller.workspaceManager.applyMonitorConfigurationChange(frames.enumerated().map { index, frame in
            let id = CGDirectDisplayID(93_031 + index)
            return Monitor(
                id: .init(displayId: id),
                displayId: id,
                frame: frame,
                visibleFrame: frame,
                hasNotch: false,
                name: "Pinch test \(index)"
            )
        })
        var pointer = CGPoint.zero
        var pointerReads = 0
        controller.currentMouseLocation = {
            pointerReads += 1
            return pointer
        }
        var monitorHandler: ((NSEvent) -> NSEvent?)?
        var environment = OverviewEnvironment()
        environment.frontmostApplicationPID = { nil }
        environment.addLocalEventMonitor = { mask, handler in
            if mask.contains(.magnify) { monitorHandler = handler }
            return nil
        }
        let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        let overview = OverviewController(
            wmController: controller, motionPolicy: controller.motionPolicy,
            environment: environment, ownedWindowRegistry: registry
        )
        XCTAssertTrue(overview.beginOpening())
        defer { overview.dismiss(animated: false) }
        let primary = try XCTUnwrap(overview.windowSession.primaryOverviewWindow())
        let panels = registry.visibleWindows(kind: .overview).compactMap { $0 as? OverviewWindow }
        let secondary = try XCTUnwrap(panels.first { $0 !== primary })
        let receive = try XCTUnwrap(monitorHandler, "Overview does not monitor magnification events")
        var pinched: [Monitor.ID] = []
        for panel in panels { panel.onMagnify = { monitorId, _, _ in pinched.append(monitorId) } }
        let view = try XCTUnwrap(secondary.contentView?.subviews.compactMap { $0 as? OverviewView }.first)
        let secondaryPoint = secondary.convertPoint(toScreen: view.convert(cardInterior, to: nil))
        let primaryPoint = primary.convertPoint(toScreen: cardInterior)
        XCTAssertTrue(secondary.frame.contains(secondaryPoint))
        XCTAssertFalse(primary.frame.contains(secondaryPoint))

        pointerReads = 0
        pointer = secondaryPoint
        XCTAssertNil(receive(MagnifyEvent(.began, at: primary.convertPoint(fromScreen: pointer), in: primary)))
        pointer = primaryPoint
        XCTAssertNil(receive(MagnifyEvent(.changed, at: cardInterior, delta: 0.75, in: primary)))
        XCTAssertEqual(pointerReads, 1)
        XCTAssertNil(receive(MagnifyEvent(.ended, at: cardInterior, in: primary)))
        XCTAssertEqual(pinched, [secondary.monitorId, secondary.monitorId, secondary.monitorId])
    }

    func testGroundOfABlockGoesThereWhileItsNameOnlyComesCloser() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let section = try XCTUnwrap(surface.view.layout.workspaceSections.first)
        let name = CGPoint(x: section.labelFrame.minX + 30, y: section.labelFrame.midY)
        let ground = CGPoint(x: section.labelFrame.maxX - 8, y: section.labelFrame.midY)

        try click(name, on: surface)
        XCTAssertEqual(surface.recorder.named, [section.workspaceId])
        XCTAssertTrue(surface.recorder.workspaces.isEmpty)

        try click(ground, on: surface)
        XCTAssertEqual(surface.recorder.workspaces, [section.workspaceId])
        XCTAssertEqual(surface.recorder.dismissals, 0)
        XCTAssertTrue(surface.recorder.selected.isEmpty)
    }

    func testClickingBesideEverythingLeavesOverviewOnRelease() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: surface.panel))
        XCTAssertEqual(surface.recorder.dismissals, 0)
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: outside, in: surface.panel))

        XCTAssertEqual(surface.recorder.dismissals, 1)
        XCTAssertTrue(surface.recorder.selected.isEmpty)
    }

    func testDraggingTheGroundMovesTheViewAndOpensNothing() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let start = CGPoint(x: surface.view.layout.workspaceSections[0].labelFrame.maxX - 8, y: 300)
        for from in [outside, start] {
            surface.recorder.pans.removeAll()
            surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: from, in: surface.panel))
            for step in [CGPoint(x: from.x - 40, y: from.y + 10), CGPoint(x: from.x - 70, y: from.y + 25)] {
                surface.view.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: step, in: surface.panel))
            }
            surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: from, in: surface.panel))
            XCTAssertEqual(surface.recorder.pans, [CGVector(dx: 40, dy: -10), CGVector(dx: 30, dy: -15)])
        }
        assertNothingOpened(surface.recorder)
    }

    func testRightButtonMovesTheViewEvenOverAWindow() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let end = CGPoint(x: cardInterior.x + 35, y: cardInterior.y + 8)

        surface.view.rightMouseDown(with: try mouseEvent(.rightMouseDown, at: cardInterior, in: surface.panel))
        surface.view.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, at: end, in: surface.panel))
        surface.view.rightMouseUp(with: try mouseEvent(.rightMouseUp, at: end, in: surface.panel))
        surface.view.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, at: cardInterior, in: surface.panel))

        XCTAssertEqual(surface.recorder.pans, [CGVector(dx: -35, dy: -8)])
        assertNothingOpened(surface.recorder)
    }

    func testControlsAtTheTopWinOverWhatLiesBelow() throws {
        let surface = try makeSurface(zoom: 2)
        defer { surface.panel.close() }
        let items = surface.view.layout.controls.items
        XCTAssertFalse(items.isEmpty)
        for item in items {
            surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: item.frame.center, in: surface.panel))
            surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: item.frame.center, in: surface.panel))
        }

        XCTAssertEqual(surface.recorder.controls, items.map(\.control))
        assertNothingOpened(surface.recorder)
    }

    func testAPinchStaysAtThePointWhereItBegan() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let elsewhere = CGPoint(x: cardInterior.x + 90, y: cardInterior.y)
        let pinches: [OverviewPinch] = [
            .began(cardInterior, magnification: 0), .changed(magnification: 0.4), .ended(elsewhere, magnification: 0)
        ]
        for pinch in pinches { surface.view.magnify(pinch) }

        XCTAssertEqual(surface.recorder.pinches.map(\.pinch), pinches)
        XCTAssertEqual(surface.recorder.pinches.map(\.point), Array(repeating: cardInterior, count: pinches.count))
    }

    func testAPinchThatEndsOutsideTheDisplayIsCancelled() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }

        surface.view.magnify(.began(cardInterior, magnification: 0))
        surface.view.magnify(.ended(CGPoint(x: -20, y: cardInterior.y), magnification: 1))

        XCTAssertEqual(surface.recorder.pinches.last?.pinch, .cancelled)
    }

    func testClosingEndsAPinchSoALateReleaseDoesNothing() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        let layout = surface.view.layout
        surface.view.magnify(.began(cardInterior, magnification: 0))
        surface.view.updateLayout(
            layout, state: .closing(targetWindow: nil), searchQuery: "", selectedWindowHandle: nil
        )
        surface.view.updateLayout(layout, state: .open, searchQuery: "", selectedWindowHandle: nil)

        surface.view.magnify(.ended(cardInterior, magnification: 1))

        XCTAssertEqual(surface.recorder.pinches.count, 1)
        try click(cardInterior, on: surface)
        XCTAssertEqual(surface.recorder.selected, [surface.item.handle])
    }

    func testPinchAndPressDoNotTakeOverEachOther() throws {
        let surface = try makeSurface()
        defer { surface.panel.close() }
        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: cardInterior, in: surface.panel))
        surface.view.magnify(.began(cardInterior, magnification: 0.7))
        surface.view.magnify(.ended(cardInterior, magnification: 0))
        XCTAssertTrue(surface.recorder.pinches.isEmpty)
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: cardInterior, in: surface.panel))
        XCTAssertEqual(surface.recorder.selected, [surface.item.handle])

        surface.view.magnify(.began(cardInterior, magnification: 0.7))
        try click(outside, on: surface)
        XCTAssertEqual(surface.recorder.dismissals, 0)
    }

    private func click(_ point: CGPoint, on surface: Surface) throws {
        surface.view.mouseDown(with: try mouseEvent(.leftMouseDown, at: point, in: surface.panel))
        surface.view.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: surface.panel))
    }

    private func assertNothingOpened(_ recorder: Recorder, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(recorder.selected.isEmpty && recorder.workspaces.isEmpty, file: file, line: line)
        XCTAssertTrue(recorder.dragBegins.isEmpty && recorder.dragEnds.isEmpty, file: file, line: line)
        XCTAssertEqual(recorder.dismissals, 0, file: file, line: line)
    }

    private func closeButtonCenter(of item: OverviewWindowItem, in view: OverviewView) throws -> CGPoint {
        let points = stride(from: item.overviewFrame.maxY - 1, to: item.overviewFrame.minY, by: -1).map {
            CGPoint(x: item.overviewFrame.maxX - (item.overviewFrame.maxY - $0), y: $0)
        }
        let hits = points.filter { view.layerRenderer.windowHit(at: $0, layout: view.layout)?.isCloseButton == true }
        return try XCTUnwrap(hits.isEmpty ? nil : hits[hits.count / 2])
    }

    private struct Surface {
        let view: OverviewView
        let panel: NSPanel
        let item: OverviewWindowItem
        let recorder: Recorder
    }

    private func makeSurface(zoom: CGFloat = 1) throws -> Surface {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let workspaceId = UUID()
        var layout = OverviewLayoutCalculator(screenFrame: screen, zoom: zoom).calculateLayout(
            workspaces: [OverviewWorkspaceLayoutItem(id: workspaceId, number: "1", name: "Workspace", isActive: true)],
            windows: [handle: OverviewWindowLayoutData(
                token: handle.id, workspaceId: workspaceId, title: "Window", appName: "App", appIcon: nil,
                frame: CGRect(x: 50, y: 50, width: 600, height: 400)
            )],
            searchQuery: "", monitorId: Monitor.ID(displayId: 99)
        )
        var section = try XCTUnwrap(layout.workspaceSections.first)
        if zoom == 1 {
            section.sectionFrame = CGRect(x: 40, y: 60, width: 420, height: 260)
            section.labelFrame = CGRect(x: 40, y: 277, width: 420, height: 43)
            section.contentFrame = CGRect(x: 52, y: 72, width: 396, height: 205)
            section.windows[0].overviewFrame = cardFrame
            layout.replaceWorkspaceSections([section])
        }
        let item = try XCTUnwrap(layout.window(for: handle))
        let (view, panel) = OverviewMapFixture.view(layout)
        let recorder = Recorder()
        view.onWindowSelected = { recorder.selected.append($0) }
        view.onWindowClosed = { recorder.closed.append($0) }
        view.onDismiss = { recorder.dismissals += 1 }
        view.onWorkspaceSelected = { recorder.workspaces.append($0) }
        view.onWorkspaceNamed = { recorder.named.append($0) }
        view.onControl = { recorder.controls.append($0) }
        view.onPan = { recorder.pans.append($0) }
        view.onMagnify = { recorder.pinches.append(($0, $1)) }
        view.onDragBegin = { recorder.dragBegins.append((handle: $0, start: $1)) }
        view.onDragUpdate = { recorder.dragUpdates.append($0) }
        view.onDragEnd = { recorder.dragEnds.append($0) }
        return Surface(view: view, panel: panel, item: item, recorder: recorder)
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at location: CGPoint,
        modifiers: NSEvent.ModifierFlags = [],
        in window: NSWindow
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: modifiers,
            timestamp: 1,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
    }
}

private final class MagnifyEvent: NSEvent {
    private let gesturePhase: Phase
    private let point: CGPoint
    private let delta: CGFloat
    private let sourceWindow: NSWindow?

    init(_ phase: Phase, at point: CGPoint = .zero, delta: CGFloat = 0, in sourceWindow: NSWindow? = nil) {
        gesturePhase = phase
        self.point = point
        self.delta = delta
        self.sourceWindow = sourceWindow
        super.init()
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override var type: EventType {
        .magnify
    }

    override var phase: Phase {
        gesturePhase
    }

    override var locationInWindow: CGPoint {
        point
    }

    override var window: NSWindow? {
        sourceWindow
    }

    override var magnification: CGFloat {
        delta
    }
}
