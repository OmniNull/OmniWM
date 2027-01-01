// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class TabBarIntegrationTests: NiriInteractionTestCase {
    private let oldTitle = "Before title change"
    private let newTitle = "After title change"

    @MainActor
    struct TitleFixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let monitor: Monitor
        let inactive: WindowToken

        var titles: [Int: String] {
            var result: [Int: String] = [:]
            for info in controller.surfaceReconciler.appliedScene.tabRails {
                for tab in info.tabs {
                    if let windowId = tab.windowId, let title = tab.title { result[windowId] = title }
                }
            }
            return result
        }

        func sendTitleEvent() {
            controller.axEventHandler.handleWindowTitleChanged(
                windowId: UInt32(inactive.windowId), pid: inactive.pid
            )
        }
    }

    func makeTitleFixture(layout: LayoutType, parked: Bool, pid: pid_t) throws -> TitleFixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "TabBarIntegrationTests")
        controller.settings.borders.enabled = false
        controller.settings.workspaceBar.enabled = false
        controller.settings.island.enabled = false
        controller.motionPolicy.animationsEnabled = false
        let monitor = Monitor(
            id: .init(displayId: 20_031), displayId: 20_031, frame: workingFrame, visibleFrame: workingFrame,
            hasNotch: false, name: "Top Bar Titles"
        )
        controller.settings.workspaces.configurations = [
            WorkspaceConfiguration(
                name: "1", monitorAssignment: .specificDisplay(OutputId(from: monitor)), layoutType: layout
            ),
            WorkspaceConfiguration(
                name: "2", monitorAssignment: .specificDisplay(OutputId(from: monitor)), layoutType: layout
            )
        ]
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([monitor])
        manager.applySettings()
        let visible = try XCTUnwrap(manager.workspaceId(named: "1"))
        let other = try XCTUnwrap(manager.workspaceId(named: "2"))
        let workspaceId = parked ? other : visible
        XCTAssertTrue(manager.setActiveWorkspace(visible, on: monitor.id))
        controller.setTabRailPosition(.top)
        let tokens = (0 ..< 2).map { WindowToken(pid: pid, windowId: Int(pid) + $0) }
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
            manager.setCachedConstraints(.unconstrained, for: token)
        }
        try buildGroup(layout: layout, tokens: tokens, workspaceId: workspaceId, controller: controller)
        let inactive = try inactiveToken(
            layout: layout,
            tokens: tokens,
            workspaceId: workspaceId,
            controller: controller
        )
        if parked {
            let state = HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .workspaceInactive)
            for token in tokens { manager.setHiddenState(state, for: token) }
        }
        wireTitles(controller, tokens: tokens, monitor: monitor)
        return TitleFixture(controller: controller, workspaceId: workspaceId, monitor: monitor, inactive: inactive)
    }

    private func wireTitles(_ controller: WMController, tokens: [WindowToken], monitor: Monitor) {
        for token in tokens {
            AXWindowService.storeTitleCacheEntry(windowId: UInt32(token.windowId), title: oldTitle)
        }
        let newTitle = newTitle
        controller.axEventHandler.windowTitleProvider = { windowId in
            AXWindowService.storeTitleCacheEntry(windowId: windowId, title: newTitle)
            return newTitle
        }
        controller.axEventHandler.windowInfoProvider = { windowId in
            guard let token = tokens.first(where: { $0.windowId == Int(windowId) }) else { return nil }
            return WindowServerInfo(id: windowId, pid: token.pid, level: 0, frame: monitor.frame)
        }
        controller.hasStartedServices = true
        addTeardownBlock { @MainActor in
            controller.hasStartedServices = false
            controller.layoutRefreshController.resetState()
            controller.surfaceReconciler.cleanup()
            controller.tabRailManager.removeAll()
            AXWindowService.invalidateCachedTitles(windowIds: tokens.map { UInt32($0.windowId) })
        }
    }

    private func buildGroup(
        layout: LayoutType, tokens: [WindowToken], workspaceId: WorkspaceDescriptor.ID, controller: WMController
    ) throws {
        let manager = controller.workspaceManager
        switch layout {
        case .dwindle:
            controller.enableDwindleLayout()
            let engine = try XCTUnwrap(controller.dwindleEngine)
            manager.withEngineMutationScope(in: workspaceId) {
                for token in tokens {
                    _ = engine.setPreselection(.right, in: workspaceId)
                    _ = engine.addWindow(token: token, to: workspaceId, activeWindowFrame: nil)
                }
                XCTAssertTrue(engine.groupWindow(tokens[1], into: tokens[0], in: workspaceId))
            }
        default:
            controller.enableNiriLayout()
            let engine = try XCTUnwrap(controller.niriEngine)
            let nodes = manager.withEngineMutationScope {
                let first = engine.addWindow(token: tokens[0], to: workspaceId, afterSelection: nil)
                return (first, engine.addWindow(token: tokens[1], to: workspaceId, afterSelection: first.id))
            }
            let column = try XCTUnwrap(engine.findColumn(containing: nodes.0, in: workspaceId))
            let source = try XCTUnwrap(engine.findColumn(containing: nodes.1, in: workspaceId))
            manager.withEngineMutationScope {
                engine.moveWindowToColumn(nodes.1, from: source, to: column, in: workspaceId)
                source.remove()
                column.displayMode = .tabbed
                engine.updateTabbedColumnVisibility(column: column)
            }
        }
    }

    private func inactiveToken(
        layout: LayoutType, tokens: [WindowToken], workspaceId: WorkspaceDescriptor.ID, controller: WMController
    ) throws -> WindowToken {
        let active: WindowToken?
        if layout == .dwindle {
            active = controller.dwindleEngine?.tile(containing: tokens[0], in: workspaceId)?.activeToken
        } else {
            let node = controller.niriEngine?.findNode(for: tokens[0], in: workspaceId)
            active = node.flatMap { controller.niriEngine?.findColumn(containing: $0, in: workspaceId) }
                .flatMap { column in column.windowNodes[column.activeTileIdx].token }
        }
        return try XCTUnwrap(tokens.first { $0 != active })
    }

    private func assertInactiveTitleRefreshes(layout: LayoutType, pid: pid_t) throws {
        let fixture = try makeTitleFixture(layout: layout, parked: false, pid: pid)
        let controller = fixture.controller
        controller.layoutRefreshController.resetState()
        controller.surfaceReconciler.reconcileNow()
        XCTAssertEqual(controller.tabRailStyle, .topBar)
        XCTAssertEqual(fixture.titles[fixture.inactive.windowId], oldTitle, "\(layout)")

        fixture.sendTitleEvent()
        controller.surfaceReconciler.reconcileNow()

        XCTAssertEqual(fixture.titles[fixture.inactive.windowId], newTitle, "\(layout)")
    }

    private func assertParkedTitleShowsAfterReveal(layout: LayoutType, pid: pid_t) throws {
        let fixture = try makeTitleFixture(layout: layout, parked: true, pid: pid)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        controller.layoutRefreshController.resetState()
        controller.surfaceReconciler.reconcileNow()
        XCTAssertNil(fixture.titles[fixture.inactive.windowId], "parked rails stay hidden: \(layout)")

        fixture.sendTitleEvent()

        XCTAssertEqual(controller.surfaceReconciler.pendingReconcileScope, .barsOnly, "\(layout)")
        controller.surfaceReconciler.reconcileNow()
        for entry in manager.entries(in: fixture.workspaceId) { manager.setHiddenState(nil, for: entry.token) }
        XCTAssertTrue(manager.setActiveWorkspace(fixture.workspaceId, on: fixture.monitor.id))
        controller.layoutRefreshController.resetState()
        controller.surfaceReconciler.reconcileNow()

        XCTAssertEqual(fixture.titles[fixture.inactive.windowId], newTitle, "\(layout)")
    }

    func testParkedWorkspaceTitleShowsAfterReveal() throws {
        try assertParkedTitleShowsAfterReveal(layout: .dwindle, pid: 20_330)
        try assertParkedTitleShowsAfterReveal(layout: .niri, pid: 20_340)
    }

    func testDwindleTopBarHidesWhileTheActiveTabIsFullscreen() throws {
        let fixture = try makeTitleFixture(layout: .dwindle, parked: false, pid: 20_500)
        let (controller, workspaceId) = (fixture.controller, fixture.workspaceId)
        let engine = try XCTUnwrap(controller.dwindleEngine)
        let active = try XCTUnwrap(engine.groupedTileSnapshots(in: workspaceId).first).activeToken
        let snapshot = controller.layoutRefreshController.buildMonitorSnapshot(for: fixture.monitor)
        for edge in [TabRailPosition.left, .top] {
            controller.setTabRailPosition(edge)
            for fullscreen in [false, true] {
                controller.workspaceManager.withEngineMutationScope(in: workspaceId) {
                    engine.tile(containing: active, in: workspaceId)?.setFullscreen(fullscreen, for: active)
                    _ = engine.calculateLayout(for: workspaceId, screen: snapshot.workingFrame)
                }
                let tile = try XCTUnwrap(engine.tileSnapshot(for: active, in: workspaceId)?.tileFrame)
                let hides = edge == .top && fullscreen
                let command = try XCTUnwrap(controller.dwindleLayoutHandler.dwindleTabRailGeometryCommands(
                    engine: engine, workspaceId: workspaceId, monitor: snapshot,
                    targetTime: controller.animationClock.now(), mode: controller.settings.tabRailModeUntracked
                ).first)
                XCTAssertEqual(command.tileFrame, hides ? .zero : tile, "\(edge) \(fullscreen)")
                XCTAssertEqual(
                    controller.dwindleLayoutHandler.desiredTabRailInfos().map(\.tileFrame), hides ? [] : [tile],
                    "\(edge) \(fullscreen)"
                )
            }
        }
    }

    func testInactiveTabTitleChangeUpdatesTheBar() throws {
        try assertInactiveTitleRefreshes(layout: .dwindle, pid: 20_310)
        try assertInactiveTitleRefreshes(layout: .niri, pid: 20_320)
    }
}
