// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

final class TabRailTopLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)

    func testDwindleTopInsetFollowsGapAdjustedTileFrame() throws {
        let engine = DwindleLayoutEngine()
        engine.settings.innerGap = 16
        let workspace = WorkspaceDescriptor.ID()
        let first = WindowToken(pid: 1, windowId: 1)
        let second = WindowToken(pid: 2, windowId: 2)
        let third = WindowToken(pid: 3, windowId: 3)
        for token in [first, second, third] {
            _ = engine.addWindow(token: token, to: workspace, activeWindowFrame: nil)
        }
        let outerGap: CGFloat = 16
        let tilingArea = screen.insetBy(dx: outerGap, dy: outerGap)
        _ = engine.calculateLayout(for: workspace, screen: tilingArea)
        XCTAssertTrue(engine.groupWindow(second, into: first, in: workspace))
        engine.updateWindowConstraints(
            for: first,
            constraints: WindowSizeConstraints(minSize: CGSize(width: 400, height: 300), maxSize: .zero, isFixed: false)
        )
        engine.tabRailEdge = .top
        engine.tabRailWidth = TabBarMetrics.reservedHeight

        let frames = engine.calculateLayout(for: workspace, screen: tilingArea)
        let leaf = try XCTUnwrap(engine.existingState(for: workspace)?.leafByToken[first])
        let tile = try XCTUnwrap(leaf.tile)
        XCTAssertEqual(tile.members.count, 2)
        let tileFrame = try XCTUnwrap(leaf.cachedFrame)
        XCTAssertLessThan(tileFrame.width, tilingArea.width)
        let content = try XCTUnwrap(frames[tile.activeToken])
        XCTAssertEqual(content.minX, tileFrame.minX)
        XCTAssertEqual(content.width, tileFrame.width)
        XCTAssertEqual(content.maxY, tileFrame.maxY - TabBarMetrics.reservedHeight)
        XCTAssertEqual(content.height, tileFrame.height - TabBarMetrics.reservedHeight)
        XCTAssertEqual(
            engine.minimumSize(for: tile, excluding: []),
            CGSize(width: 400, height: 300 + TabBarMetrics.reservedHeight)
        )
        XCTAssertEqual(engine.minimumSize(for: tile, excluding: [second]), CGSize(width: 400, height: 300))
        XCTAssertEqual(
            engine.contentFrame(for: tile, member: tile.members[0], tileFrame: tileFrame, excludedTokens: [second]),
            tileFrame
        )
    }

    @MainActor
    func testControllerPositionAndModeSwitchesUpdateBothEngines() throws {
        let settings = makeSettings()
        settings.borders.enabled = false
        settings.workspaceBar.enabled = false
        let controller = WMController(settings: settings)
        defer { controller.layoutRefreshController.resetState() }
        controller.niriLayoutHandler.enableNiriLayout()
        controller.dwindleLayoutHandler.enableDwindleLayout()
        let niri = try XCTUnwrap(controller.niriEngine)
        let dwindle = try XCTUnwrap(controller.dwindleEngine)
        let monitor = Monitor(
            id: .init(displayId: 1),
            displayId: 1,
            frame: screen,
            visibleFrame: screen,
            hasNotch: false,
            name: "Display"
        )
        XCTAssertEqual(niri.renderStyle.tabIndicatorEdge, .left)
        XCTAssertEqual(dwindle.tabRailEdge, .left)

        let steps: [(TabRailPosition, CGFloat)] = [
            (.top, TabRailStyle.topBar.reservedWidth),
            (.left, TabRailStyle.compact.reservedWidth)
        ]
        for (position, expectedWidth) in steps {
            controller.layoutRefreshController.resetState()
            controller.setTabRailPosition(position)
            XCTAssertEqual(settings.tabRailPosition, position)
            XCTAssertEqual(niri.renderStyle.tabIndicatorWidth, expectedWidth)
            XCTAssertEqual(niri.renderStyle.tabIndicatorEdge, position)
            XCTAssertEqual(dwindle.tabRailWidth, expectedWidth)
            XCTAssertEqual(dwindle.tabRailEdge, position)
            let context = controller.dwindleLayoutHandler.geometryContext(
                monitor: monitor,
                settings: controller.resolvedDwindleSettings(for: monitor)
            )
            XCTAssertEqual(context?.tabRailWidth, expectedWidth)
            XCTAssertEqual(context?.tabRailEdge, position)
            XCTAssertEqual(controller.layoutRefreshController.layoutState.activeRefresh?.reason, .layoutConfigChanged)
        }

        settings.quakeTerminal.enabled = false
        for (position, expectedWidth) in steps {
            var exported = settings.toExport()
            exported.tabRailPosition = position
            settings.applyExport(exported)
            controller.layoutRefreshController.resetState()
            controller.applyPersistedSettings(settings, startServices: false)
            XCTAssertEqual(niri.renderStyle.tabIndicatorWidth, expectedWidth)
            XCTAssertEqual(niri.renderStyle.tabIndicatorEdge, position)
            XCTAssertEqual(dwindle.tabRailWidth, expectedWidth)
            XCTAssertEqual(dwindle.tabRailEdge, position)
            XCTAssertNotNil(controller.layoutRefreshController.layoutState.pendingRefresh)
        }

        controller.setTabRailPosition(.top)
        for mode in [TabRailMode.overlay, .hidden, .reserved] {
            controller.setTabRailMode(mode)
            let reserved = mode == .hidden ? 0 : TabBarMetrics.reservedHeight
            XCTAssertEqual(controller.tabRailReservedWidth, reserved, "\(mode)")
            XCTAssertEqual(niri.renderStyle.tabIndicatorWidth, reserved, "\(mode)")
            XCTAssertEqual(dwindle.tabRailWidth, reserved, "\(mode)")
        }
    }

    @MainActor
    private func makeSettings() -> SettingsStore {
        let directory = TestTemporaryDirectory.make(prefix: "OmniWMTabRailTopTests")
        return SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
    }
}
