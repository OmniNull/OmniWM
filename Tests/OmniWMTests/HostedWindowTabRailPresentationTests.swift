// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class HostedWindowTabRailPresentationTests: XCTestCase {
    func testBothLayoutRailsCarryDeclaredPresentationAndRetainIconRows() throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try HostedPresentationFixture(layout: layout)
            defer { fixture.close() }
            let entries = try [fixture.add(fixture.notes), fixture.add(fixture.timer)]
            let info = try groupedRail(entries, fixture: fixture)
            let view = TabRailView(
                frame: fixture.management.sourceMonitor.visibleFrame,
                motionPolicy: fixture.controller.motionPolicy, appInfoCache: fixture.controller.appInfoCache
            )
            view.update(tabs: info.tabs, activeVisualIndex: info.activeVisualIndex, style: .appIcons)
            let icons = try XCTUnwrap(presentationSubviews(TabRailIconView.self, in: view).first)
            XCTAssertEqual(info.tabs.count, entries.count)
            XCTAssertEqual(icons.rows.count, entries.count)
            for (tab, row) in zip(info.tabs, icons.rows) {
                let metadata = try XCTUnwrap(entries.first { $0.token == tab.token }?.target.hostedMetadata)
                XCTAssertEqual(tab.appName, metadata.title)
                XCTAssertEqual(tab.title, metadata.title)
                try assertHostedSymbol(tab.icon, named: metadata.icon)
                try assertHostedSymbol(row.imageView.image, named: metadata.icon)
            }
            let rows = icons.rows
            view.update(tabs: info.tabs, activeVisualIndex: info.activeVisualIndex, style: .appIcons)
            XCTAssertEqual(icons.rows.map(ObjectIdentifier.init), rows.map(ObjectIdentifier.init))
        }
    }

    func testBothLayoutTopBarsCarryDeclaredPresentation() throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try HostedPresentationFixture(layout: layout)
            defer { fixture.close() }
            let entries = try [fixture.add(fixture.notes), fixture.add(fixture.timer)]
            let info = try groupedRail(entries, fixture: fixture)
            let frame = fixture.management.sourceMonitor.visibleFrame
            let view = TabBarView(
                frame: CGRect(x: 0, y: 0, width: frame.width, height: TabBarMetrics.height),
                appInfoCache: fixture.controller.appInfoCache
            )
            view.update(tabs: info.tabs, activeVisualIndex: info.activeVisualIndex, style: .topBar)
            XCTAssertEqual(info.tabs.count, entries.count)
            let children = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
            XCTAssertEqual(children.count, entries.count)
            for (tab, child) in zip(info.tabs, children) {
                let metadata = try XCTUnwrap(entries.first { $0.token == tab.token }?.target.hostedMetadata)
                XCTAssertEqual(view.displayTitle(for: tab), metadata.title)
                XCTAssertEqual(view.tab(atVisualIndex: tab.visualIndex)?.token, tab.token)
                try assertHostedSymbol(tab.icon, named: metadata.icon)
                XCTAssertTrue(child.accessibilityLabel()?.contains(metadata.title) == true)
            }
        }
    }

    func testExternalRailRetainsProcessNameIconAndReplacementTitle() throws {
        let name = "External Application"
        let icon = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let iconData = try XCTUnwrap(icon.tiffRepresentation)
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try HostedPresentationFixture(layout: layout)
            defer { fixture.close() }
            let hosted = try fixture.add(fixture.notes)
            let external = try fixture.addExternal()
            let processInfo = AppInfoCache.AppInfo(
                name: name, bundleId: fixture.externalBundle, icon: icon, activationPolicy: .regular
            )
            let cache = fixture.controller.appInfoCache
            cache.evict(pid: external.pid)
            var requested: [pid_t] = []
            _ = cache.info(for: external.pid) { pid in
                requested.append(pid)
                return processInfo
            }
            XCTAssertEqual(requested, [external.pid])
            let info = try groupedRail([hosted, external], fixture: fixture)
            let tab = try XCTUnwrap(info.tabs.first { $0.token == external.token })
            XCTAssertEqual(tab.appName, name)
            XCTAssertEqual(tab.title, fixture.externalTitle)
            XCTAssertEqual(tab.icon?.tiffRepresentation, iconData)
            XCTAssertTrue(tab.icon === icon)
            XCTAssertEqual(tab.token, external.token)
            XCTAssertEqual(tab.windowId, external.windowId)
        }
    }

    func testOverlayKeepsRailsAndHiddenDropsThemInBothLayouts() throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try HostedPresentationFixture(layout: layout)
            defer { fixture.close() }
            let entries = try [fixture.add(fixture.notes), fixture.add(fixture.timer)]
            _ = try groupedRail(entries, fixture: fixture)
            let controller = fixture.controller
            let monitor = controller.layoutRefreshController.buildMonitorSnapshot(for: fixture.management.sourceMonitor)

            for mode in TabRailMode.allCases {
                controller.setTabRailMode(mode)
                let rails = WorldView(controller: controller).tabRailInfos()
                XCTAssertEqual(rails.isEmpty, mode == .hidden, "\(layout) \(mode)")

                let commands: [TabRailGeometryCommand]
                switch fixture.world.activeLayoutKind(for: fixture.workspace) {
                case .niri:
                    commands = controller.niriLayoutHandler.niriTabRailGeometryCommands(
                        engine: try XCTUnwrap(controller.niriEngine),
                        workspaceId: fixture.workspace, monitor: monitor, mode: controller.settings.tabRailModeUntracked
                    )
                case .dwindle:
                    commands = controller.dwindleLayoutHandler.dwindleTabRailGeometryCommands(
                        engine: try XCTUnwrap(controller.dwindleEngine),
                        workspaceId: fixture.workspace, monitor: monitor, targetTime: controller.animationClock.now(),
                        mode: controller.settings.tabRailModeUntracked
                    )
                }
                XCTAssertEqual(commands.map(\.key.owner), rails.map(\.owner), "\(layout) \(mode)")
            }
        }
    }

    private func groupedRail(
        _ entries: [WindowState], fixture: HostedPresentationFixture
    ) throws -> TabRailInfo {
        let world = fixture.world
        let workspace = fixture.workspace
        switch world.activeLayoutKind(for: workspace) {
        case .niri:
            let engine = try XCTUnwrap(fixture.controller.niriEngine)
            let nodes = world.withEngineMutationScope {
                entries.map { engine.addWindow(token: $0.token, to: workspace, afterSelection: nil) }
            }
            let first = try XCTUnwrap(nodes.first)
            let column = try XCTUnwrap(engine.findColumn(containing: first, in: workspace))
            let sources = try nodes.dropFirst().map { node in
                (node, try XCTUnwrap(engine.findColumn(containing: node, in: workspace)))
            }
            world.withEngineMutationScope {
                for (node, source) in sources {
                    engine.moveWindowToColumn(node, from: source, to: column, in: workspace)
                    source.remove()
                }
                column.displayMode = .tabbed
                engine.updateTabbedColumnVisibility(column: column)
            }
            return try XCTUnwrap(fixture.controller.niriLayoutHandler.desiredTabRailInfos().first)
        case .dwindle:
            let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
            world.withEngineMutationScope {
                for entry in entries {
                    _ = engine.addWindow(token: entry.token, to: workspace, activeWindowFrame: nil)
                }
                _ = engine.calculateLayout(for: workspace, screen: fixture.management.sourceMonitor.visibleFrame)
                XCTAssertTrue(engine.groupWindow(direction: .left, in: workspace))
                _ = engine.calculateLayout(for: workspace, screen: fixture.management.sourceMonitor.visibleFrame)
            }
            return try XCTUnwrap(fixture.controller.dwindleLayoutHandler.desiredTabRailInfos().first)
        }
    }
}
