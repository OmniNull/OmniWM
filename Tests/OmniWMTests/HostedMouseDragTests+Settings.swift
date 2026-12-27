// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

extension HostedMouseDragTests {
    private func makeSettingsDrag(
        _ layout: LayoutType, tiled: Bool = true
    ) async throws -> (drag: Drag, settings: HostedManagementInstance) {
        var drag = try await makeDrag(layout, windows: 1)
        let hosted = drag.hosted
        let registry = drag.controller.ownedWindowRegistry
        drag.controller.settings.tileSettingsWindow = tiled
        let window = HostedManagementWindow(
            contentRect: CGRect(origin: .zero, size: hosted.definition.contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.minSize = hosted.definition.minimumContentSize
        hosted.windows.append(window)
        registry.register(window)
        XCTAssertTrue(hosted.manager.showSettingsWindow(window) { true })
        hosted.manager.windowDidBecomeKey(hosted.notification(window, name: NSWindow.didBecomeKeyNotification))
        let settings = HostedManagementInstance(
            token: WindowToken(ownWindow: window), window: window, session: drag.instances[0].session
        )
        drag.instances.append(settings)
        await drag.settle()
        XCTAssertEqual(hosted.world.windowMode(for: settings.token), tiled ? .tiling : .floating)
        XCTAssertTrue(drag.controller.isPointInOwnWindow(window.frame.center))
        drag.mouseReaches(settings.token.windowId)
        return (drag, settings)
    }

    private func close(_ settings: HostedManagementInstance, in drag: Drag) {
        drag.controller.ownedWindowRegistry.unregister(settings.window)
        settings.window.close()
    }

    func testATiledSettingsWindowIsDraggedByItsTitleBar() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let (drag, settings) = try await makeSettingsDrag(layout)
            defer { close(settings, in: drag) }
            let before = try drag.order()
            let neighbour = drag.instances[0].token
            XCTAssertEqual(before, [neighbour, settings.token], "\(layout)")
            let grip = drag.grip(settings)
            let step = CGPoint(x: grip.grab.x - titleBarInset, y: grip.grab.y)
            drag.press(at: grip.grab)
            drag.drag(settings, to: step)
            drag.windowServerMoves(settings, to: grip.start.offsetBy(dx: -titleBarInset, dy: 0))
            let state = drag.handler.state.nativeTitleBarDrag
            XCTAssertEqual(layout == .niri ? state?.liveDrag : state?.dwindleLiveDrag, true, "\(layout)")
            try drag.appKitReports(settings)
            let shown = settings.window.frame
            await drag.relayout()
            XCTAssertEqual(settings.window.frame, shown, "\(layout): the layout pulled the window back")
            let target = try XCTUnwrap(drag.frames()[neighbour])
            let pointer = CGPoint(x: target.midX - target.width / 4, y: target.midY)
            try drag.move(grip, to: pointer)
            drag.drag(settings, to: pointer)

            drag.release(at: pointer)
            await drag.settle()

            XCTAssertEqual(try drag.order(), before.reversed(), "\(layout): the window went back")
            try drag.assertWindowsStandInTheirPlaces("\(layout)")
            XCTAssertNil(drag.handler.state.nativeTitleBarDrag, "\(layout)")
        }
    }

    func testATiledSettingsWindowIsResizedByItsEdge() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let (drag, settings) = try await makeSettingsDrag(layout)
            defer { close(settings, in: drag) }
            let start = settings.window.frame
            drag.beginResize(of: settings, at: CGPoint(x: start.minX + 1, y: start.midY))
            var frame = start
            frame.origin.x += titleBarInset
            frame.size.width -= titleBarInset
            let pointer = CGPoint(x: frame.minX + 1, y: frame.midY)
            drag.drag(settings, to: pointer)
            try drag.macOSSets(settings, to: frame)
            await drag.relayout()
            XCTAssertEqual(settings.window.frame, frame, "\(layout): the layout undid the resize")

            drag.release(at: pointer)
            drag.endResize(of: settings)
            await drag.settle()

            let settled = try XCTUnwrap(drag.frames()[settings.token])
            XCTAssertEqual(settled.width, frame.width, accuracy: FrameTolerance.frameWrite, "\(layout)")
            try drag.assertWindowsStandInTheirPlaces("\(layout)")
        }
    }

    func testOnlyATiledSettingsWindowTakesATitleBarDoubleClick() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            for tiled in [true, false] {
                let (drag, settings) = try await makeSettingsDrag(layout, tiled: tiled)
                defer { close(settings, in: drag) }
                let before = settings.window.frame

                let taken = await doubleClick(at: drag.grip(settings).grab, in: drag)

                XCTAssertEqual(taken, tiled, "\(layout)")
                if tiled {
                    XCTAssertGreaterThan(settings.window.frame.width, before.width, "\(layout)")
                } else {
                    XCTAssertEqual(settings.window.frame, before, "\(layout)")
                }
            }
        }
    }

    func testAFloatingSettingsWindowStaysOutOfTheDragCode() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let (drag, settings) = try await makeSettingsDrag(layout, tiled: false)
            defer { close(settings, in: drag) }
            let events = drag.controller.axEventHandler
            let grip = drag.grip(settings)
            let pointer = CGPoint(x: grip.grab.x + titleBarInset, y: grip.grab.y)
            drag.press(at: grip.grab)
            XCTAssertFalse(drag.handler.state.awaitsNativeTitleBarDragTarget, "\(layout)")
            drag.drag(settings, to: pointer)
            drag.windowServerMoves(settings, to: grip.start.offsetBy(dx: titleBarInset, dy: 0))

            XCTAssertNil(drag.handler.state.nativeTitleBarDrag, "\(layout)")
            XCTAssertNil(events.frameObservations.byWindowId[UInt32(settings.token.windowId)], "\(layout)")
            drag.release(at: pointer)
            XCTAssertFalse(drag.hasLayoutWork, "\(layout)")
        }
    }

    func testATiledSettingsWindowFollowsTheLayoutWhileASliderInItIsHeld() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            for draggedBefore in [false, true] {
                let (drag, settings) = try await makeSettingsDrag(layout)
                defer { close(settings, in: drag) }
                if draggedBefore {
                    let grab = drag.grip(settings).grab
                    drag.press(at: grab)
                    drag.drag(settings, to: CGPoint(x: grab.x + 1, y: grab.y))
                    drag.release(at: grab)
                }
                let before = settings.window.frame
                let slider = settings.window.convertToScreen(settings.window.contentLayoutRect).center
                drag.press(at: slider)
                drag.drag(settings, to: CGPoint(x: slider.x + titleBarInset, y: slider.y))
                drag.controller.settings.gaps.outerGapTop += Double(titleBarInset)
                drag.controller.serviceLifecycleManager.handleGapsChanged()
                await drag.settle()

                XCTAssertNotEqual(settings.window.frame, before, "\(layout) \(draggedBefore)")
                try drag.assertWindowsStandInTheirPlaces("\(layout) \(draggedBefore)")
                drag.release(at: slider)
            }
        }
    }

    func testAPanelOverATiledSettingsWindowGetsItsOwnClicks() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let (drag, settings) = try await makeSettingsDrag(layout)
            defer { close(settings, in: drag) }
            let grab = drag.grip(settings).grab
            let edge = CGPoint(x: settings.window.frame.minX + 1, y: settings.window.frame.midY)
            let before = try drag.frames()
            let panel = try XCTUnwrap(drag.instances.map(\.token.windowId).max()) + 1
            drag.mouseReaches(panel)

            for point in [grab, edge] {
                drag.press(at: point)
                XCTAssertFalse(drag.handler.state.awaitsNativeTitleBarDragTarget, "\(layout) \(point)")
                XCTAssertNil(drag.handler.state.nativeTitleBarDragFallbackToken, "\(layout) \(point)")
                drag.release(at: point)
                let taken = await doubleClick(at: point, in: drag)
                XCTAssertFalse(taken, "\(layout) \(point)")
            }
            XCTAssertEqual(try drag.frames(), before, "\(layout)")

            drag.mouseReaches(settings.token.windowId)
            drag.press(at: grab)
            XCTAssertEqual(drag.handler.state.nativeTitleBarDragFallbackToken, settings.token, "\(layout)")
            drag.release(at: grab)
        }
    }
}
