// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class BarEditSessionTests: XCTestCase {
    private let screen = CGRect(x: 40000, y: 40000, width: 1600, height: 1000)
    private let slotSize = CGSize(width: 48, height: 24)
    private var eventNumber = 0

    private struct Bar {
        let controller: WMController
        let manager: WorkspaceBarManager
        let monitor: Monitor
    }

    private func makeBar() async throws -> Bar {
        let directory = TestTemporaryDirectory.makeProcessScoped(prefix: "BarEditSession")
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        settings.workspaceBar.position = .belowMenuBar
        settings.workspaceBar.fullWidth = true
        let controller = WMController(settings: settings)
        let manager = controller.workspaceBarManager
        XCTAssertTrue(manager.shellConfiguration.shellDirectory.path.hasPrefix(directory.path))
        try await manager.shellConfiguration.refresh()
        let display: CGDirectDisplayID = 4711
        let monitor = Monitor(
            id: .init(displayId: display), displayId: display, frame: screen, visibleFrame: screen, hasNotch: false,
            name: "Test", isMain: true
        )
        manager.controller = controller
        manager.setup(controller: controller, settings: settings)
        manager.screenProvider = { _ in nil }
        manager.frameApplier = { panel, frame in panel.setFrame(frame, display: false) }
        show(on: monitor, in: manager)
        return Bar(controller: controller, manager: manager, monitor: monitor)
    }

    private func show(on monitor: Monitor, in manager: WorkspaceBarManager) {
        let order = manager.barEditor?.order ?? BarOrder(manager.shellConfiguration.config)
        let widgets = ShellLane.allCases.flatMap { lane in
            order[lane].map { WorkspaceBarShellWidget(id: $0, size: slotSize, lane: lane) }
        }
        let snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []), backgroundOpacity: 1,
            barHeight: slotSize.height, shellWidgets: widgets
        )
        manager.apply([DesiredBarSurface(monitor: monitor, visible: true, snapshot: snapshot)])
        for instance in manager.barsByMonitor.values {
            instance.model.update(snapshot, scale: 2)
            instance.primary.hostingView.layoutSubtreeIfNeeded()
        }
    }

    private func send(_ type: NSEvent.EventType, at point: CGPoint, to panel: NSWindow) throws {
        eventNumber += 1
        try NSApplication.shared.sendEvent(XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: panel.convertPoint(fromScreen: point), modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 1
        )))
    }

    private func click(_ point: CGPoint, in cover: BarEditLayer.Cover) throws {
        try send(.leftMouseDown, at: point, to: cover.panel)
        try send(.leftMouseUp, at: point, to: cover.panel)
    }

    private func point(for action: BarEditOverlay.Action, on cover: BarEditLayer.Cover, editor: BarEditor) -> CGPoint? {
        let track = cover.view.track(order: editor.order)
        let drawing = BarEditDrawing(track: track, selected: editor.place)
        let frame = track.frame
        for x in stride(from: frame.minX + 1, to: frame.maxX, by: 4) {
            for y in stride(from: frame.minY + 1, to: frame.maxY, by: 4)
                where drawing.action(at: CGPoint(x: x, y: y)) == action
            {
                return CGPoint(x: x, y: y)
            }
        }
        return nil
    }

    func testClicksOnTheBarEditItAndEscapeLeaves() async throws {
        let bar = try await makeBar()
        defer { bar.manager.cleanup() }
        bar.manager.editBar(on: bar.monitor.id)
        let editor = try XCTUnwrap(bar.manager.barEditor)
        await editor.desktop.follow()
        let layer = try XCTUnwrap(bar.manager.barEditLayer)
        let cover = try XCTUnwrap(layer.covers.first)
        XCTAssertEqual(layer.covers.count, 1)
        XCTAssertEqual(bar.manager.barEditPanel?.window?.isVisible, true)
        XCTAssertTrue(screen.contains(cover.panel.frame))
        let shown = Set(cover.view.track(order: editor.order).slots.map(\.name))
        XCTAssertEqual(shown, Set(ShellLane.allCases.flatMap { editor.order[$0] }))

        let name = try XCTUnwrap(editor.order[.trailing].first)
        try click(XCTUnwrap(point(for: .widget(name), on: cover, editor: editor)), in: cover)
        XCTAssertEqual(editor.page, .widget(name))

        let start = BarPlace(lane: .leading, index: editor.order[.leading].count)
        try click(XCTUnwrap(point(for: .add(start), on: cover, editor: editor)), in: cover)
        XCTAssertEqual(editor.page, .widgets)
        XCTAssertEqual(editor.place, start)

        try click(XCTUnwrap(point(for: .remove(name), on: cover, editor: editor)), in: cover)
        XCTAssertNil(editor.order.place(of: name))
        await editor.flush()
        XCTAssertNil(BarOrder(bar.manager.shellConfiguration.config).place(of: name))

        editor.back()
        XCTAssertFalse(editor.isEditing)
        XCTAssertNil(bar.manager.barEditLayer)
        XCTAssertNil(bar.manager.barEditPanel)
        XCTAssertFalse(cover.panel.isVisible)
    }

    func testAWidgetIsDraggedAcrossTheBarAndEscapePutsItBack() async throws {
        let bar = try await makeBar()
        defer { bar.manager.cleanup() }
        bar.manager.editBar(on: bar.monitor.id)
        let editor = try XCTUnwrap(bar.manager.barEditor)
        await editor.desktop.follow()
        let cover = try XCTUnwrap(bar.manager.barEditLayer?.covers.first)
        let name = try XCTUnwrap(editor.order[.trailing].last)
        let target = try XCTUnwrap(editor.order[.leading].first)
        let first = editor.order
        func drag(release: Bool) throws {
            let slots = cover.view.track(order: editor.order).slots
            let from = try XCTUnwrap(slots.first { $0.name == name }).frame.center
            let destination = try XCTUnwrap(slots.first { $0.name == target }).frame
            let end = CGPoint(x: destination.minX + 2, y: destination.midY)
            try send(.leftMouseDown, at: from, to: cover.panel)
            try send(.leftMouseDragged, at: CGPoint(x: from.x - 20, y: from.y), to: cover.panel)
            XCTAssertEqual(editor.lift?.name, name)
            try send(.leftMouseDragged, at: end, to: cover.panel)
            XCTAssertEqual(editor.lift?.place, BarPlace(lane: .leading, index: 0))
            if release { try send(.leftMouseUp, at: end, to: cover.panel) }
        }
        try drag(release: false)
        bar.manager.barEditLayer?.finish(at: nil)
        XCTAssertNil(editor.lift)
        XCTAssertEqual(editor.order, first)
        try drag(release: true)
        XCTAssertNil(editor.lift)
        XCTAssertEqual(editor.order.place(of: name), BarPlace(lane: .leading, index: 0))
        await editor.flush()
        XCTAssertEqual(
            BarOrder(bar.manager.shellConfiguration.config).place(of: name), BarPlace(lane: .leading, index: 0)
        )
        XCTAssertEqual(editor.undo.name, "Move \(editor.desktop.displayTitle(for: name))")
    }

    private final class Release {
        let expectation: XCTestExpectation

        init(_ expectation: XCTestExpectation) {
            self.expectation = expectation
        }

        deinit {
            expectation.fulfill()
        }
    }

    private static var releaseKey: UInt8 = 0

    private func released(_ object: AnyObject) -> XCTestExpectation {
        let expectation = expectation(description: "\(type(of: object)) is released")
        objc_setAssociatedObject(object, &Self.releaseKey, Release(expectation), .OBJC_ASSOCIATION_RETAIN)
        return expectation
    }

    private func editedAndRemovedBar() async throws -> [XCTestExpectation] {
        let bar = try await makeBar()
        bar.manager.editBar(on: bar.monitor.id)
        let editor = try XCTUnwrap(bar.manager.barEditor)
        await editor.desktop.follow()
        let releases = try [
            released(bar.manager), released(editor), released(XCTUnwrap(bar.manager.barEditLayer)),
            released(XCTUnwrap(bar.manager.barEditPanel))
        ]
        bar.manager.cleanup()
        return releases
    }

    func testNothingIsKeptOnceTheEditedBarIsGone() async throws {
        let releases = try await editedAndRemovedBar()
        await fulfillment(of: releases, timeout: failureBound)
    }
}
