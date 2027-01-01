// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class TabBarPlacementTests: XCTestCase {
    private final class Bar: TabRailWindow {
        override func hideInWindowServer() {}
        override func orderInWindowServer(above _: UInt32?) {}
        override func orderDirectly(above _: UInt32) {}
        override func moveInWindowServer(to _: CGRect) -> Bool {
            true
        }
    }

    private struct LeftCase {
        let tile: CGRect
        let style: TabRailStyle
        var display: CGRect?
        var tabCount = 2
        let expected: CGRect
    }

    private let workspaceId = WorkspaceDescriptor.ID()
    private let owner = TabRailOwner.niriColumn(NodeId())

    private var key: TabRailKey {
        TabRailKey(workspaceId: workspaceId, owner: owner)
    }

    private func makeBar() -> Bar {
        Bar(owner: owner, workspaceId: workspaceId, motionPolicy: MotionPolicy(animationsEnabled: false))
    }

    private func info(tile: CGRect, display: CGRect?, tabCount: Int = 2) -> TabRailInfo {
        TabRailInfo(
            workspaceId: workspaceId, owner: owner, plannedSeq: 1, tileFrame: tile,
            visibleTileFrame: display.map { tile.intersection($0) } ?? tile,
            tabCount: tabCount, activeVisualIndex: 0, activeWindowId: nil, displayFrame: display
        )
    }

    private func placement(
        _ tile: CGRect, style: TabRailStyle, display: CGRect? = nil, tabCount: Int = 2
    ) -> TabRailPlacementResult {
        TabRailPlacement.placement(
            tileFrame: tile, visibleTileFrame: display.map { tile.intersection($0) } ?? tile,
            tabCount: tabCount, style: style, displayFrame: display
        )
    }

    private func railFrame(
        tile: CGRect, style: TabRailStyle, tabCount: Int = 2, display: CGRect? = nil
    ) -> CGRect {
        let height = style == .appIcons
            ? CGFloat(tabCount) * TabRailStyle.iconRowHeight
            : TabRailLayout.fittedHeight(tabCount: tabCount, availableHeight: tile.height)
        let frame = CGRect(
            x: tile.minX - (style.hitWidth - style.reservedWidth), y: tile.midY - height / 2,
            width: style.hitWidth, height: height
        )
        return display.map { frame.intersection($0) } ?? frame
    }

    func testLeftStylesPlaceExactlyAsBefore() {
        let tile = CGRect(x: 300, y: 100, width: 600, height: 600)
        let display = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let edgeTile = CGRect(x: -10, y: 0, width: 400, height: 300)
        XCTAssertEqual(TabRailStyle.compact.hitWidth, TabRailMetrics.hitWidth)
        XCTAssertEqual(TabRailStyle.appIcons.hitWidth, TabRailStyle.appIcons.reservedWidth)
        let cases = [
            LeftCase(tile: tile, style: .compact, expected: railFrame(tile: tile, style: .compact)),
            LeftCase(
                tile: tile, style: .compact, tabCount: 3, expected: railFrame(tile: tile, style: .compact, tabCount: 3)
            ),
            LeftCase(tile: tile, style: .appIcons, expected: railFrame(tile: tile, style: .appIcons)),
            LeftCase(
                tile: edgeTile, style: .compact, display: display,
                expected: railFrame(tile: edgeTile.intersection(display), style: .compact, display: display)
            ),
            LeftCase(
                tile: edgeTile, style: .appIcons, display: display,
                expected: railFrame(tile: edgeTile.intersection(display), style: .appIcons, display: display)
            )
        ]
        for item in cases {
            let result = placement(item.tile, style: item.style, display: item.display, tabCount: item.tabCount)
            XCTAssertEqual(result.barFrame, item.expected, "\(item.style) \(item.tile)")
            XCTAssertEqual(result.windowFrame, item.expected, "\(item.style) \(item.tile)")
        }
    }

    func testTopBarStaysOnTheRealTopEdgeWhileTheTileIsClipped() {
        let height = TabBarMetrics.height
        let display = CGRect(x: 0, y: 0, width: 600, height: 1000)
        let tile = CGRect(x: 0, y: 0, width: display.width, height: display.height)
        let above = placement(tile.offsetBy(dx: 0, dy: height * 2), style: .topBar, display: display)
        XCTAssertEqual(above.windowFrame, .zero)

        let straddling = tile.offsetBy(dx: 0, dy: height / 2)
        let clipped = placement(straddling, style: .topBar, display: display)
        XCTAssertEqual(clipped.barFrame, topBand(of: straddling, height: height))
        XCTAssertEqual(clipped.windowFrame, clipped.barFrame.intersection(display))
        XCTAssertEqual(clipped.windowFrame.height, height / 2)
        XCTAssertNotEqual(clipped.windowFrame.minY, straddling.intersection(display).maxY - height)

        let inside = tile.offsetBy(dx: 0, dy: -height / 2)
        XCTAssertEqual(
            placement(inside, style: .topBar, display: display).windowFrame,
            topBand(of: inside, height: height)
        )
    }

    private func topBand(of tile: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: tile.minX, y: tile.maxY - height, width: tile.width, height: height)
    }

    func testAnimatedClipMatchesSettledClip() {
        let display = CGRect(x: 0, y: 0, width: 600, height: 1000)
        let start = CGRect(x: -200, y: -10, width: 600, height: 1000)
        let tile = CGRect(x: -200, y: 10, width: 600, height: 1000)
        let settled = makeBar()
        defer { settled.close() }
        settled.update(info: info(tile: tile, display: display), forceOrdering: false, style: .topBar)

        let animated = makeBar()
        defer { animated.close() }
        animated.update(info: info(tile: start, display: display), forceOrdering: false, style: .topBar)
        animated.updateAnimationGeometry(TabRailGeometryCommand(
            key: key, tileFrame: tile, visibleTileFrame: tile.intersection(display), displayFrame: display
        ))

        XCTAssertEqual(settled.appliedFrame, topBand(of: tile, height: TabBarMetrics.height).intersection(display))
        XCTAssertEqual(settled.barClipOrigin, CGPoint(x: display.minX - tile.minX, y: 0))
        XCTAssertEqual(animated.appliedFrame, settled.appliedFrame)
        XCTAssertEqual(animated.barFrame, settled.barFrame)
        XCTAssertEqual(animated.barClipOrigin, settled.barClipOrigin)
    }

    func testHoverCardSitsBelowTheHoveredTab() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let card = TabRailMetrics.hoverCardSize
        let gap = TabRailMetrics.hoverCardGap
        let height = TabBarMetrics.height
        let barFrame = CGRect(x: 100, y: 422, width: 600, height: height)
        let item = CGRect(x: 150, y: 0, width: 150, height: height)
        let below = TabRailHoverCardPlacement.frameBelow(
            barFrame: barFrame, itemRect: item, cardSize: card, visibleFrame: visible, gap: gap
        )
        XCTAssertEqual(below, CGRect(
            x: barFrame.minX + item.midX - card.width / 2, y: barFrame.minY - gap - card.height,
            width: card.width, height: card.height
        ))

        let rightBar = barFrame.offsetBy(dx: visible.maxX - barFrame.minX - item.width, dy: 0)
        let atRightEdge = TabRailHoverCardPlacement.frameBelow(
            barFrame: rightBar, itemRect: item, cardSize: card, visibleFrame: visible, gap: gap
        )
        XCTAssertEqual(atRightEdge, CGRect(
            x: visible.maxX - card.width, y: rightBar.minY - gap - card.height,
            width: card.width, height: card.height
        ))
    }

    func testHoverCardFlipsAboveAtTheScreenBottom() {
        let card = TabRailMetrics.hoverCardSize
        let gap = TabRailMetrics.hoverCardGap
        let barFrame = CGRect(x: 100, y: card.height / 2, width: 600, height: TabBarMetrics.height)
        let item = CGRect(x: 150, y: 0, width: 150, height: TabBarMetrics.height)
        let frame = TabRailHoverCardPlacement.frameBelow(
            barFrame: barFrame, itemRect: item, cardSize: card,
            visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800), gap: gap
        )
        XCTAssertEqual(frame, CGRect(
            x: barFrame.minX + item.midX - card.width / 2, y: barFrame.maxY + gap,
            width: card.width, height: card.height
        ))
    }

    func testRegisteredSurfaceFrameMatchesTheDrawnBar() throws {
        let bar = makeBar()
        defer { bar.close() }
        let tile = CGRect(x: 300, y: 100, width: 600, height: 600)
        bar.update(info: info(tile: tile, display: nil), forceOrdering: true, style: .topBar)

        let registered = SurfaceCoordinator.shared.visibleSurfaceInfos().first {
            $0.kind == .tabRail && $0.id.contains(workspaceId.uuidString)
        }
        let frame = try XCTUnwrap(registered?.frame)
        XCTAssertEqual(frame, topBand(of: tile, height: TabBarMetrics.height))
    }
}

extension TabBarPlacementTests {
    private struct NiriFixture {
        let controller: WMController
        let monitor: Monitor
        let engine: NiriLayoutEngine
        let column: NiriContainer
        let workspaceId: WorkspaceDescriptor.ID
    }

    func testNiriRailsFollowTheWindowInEveryModeAndIgnoreADropSlide() throws {
        let portrait = CGRect(x: 0, y: 0, width: 800, height: 1200)
        let landscape = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let gap: CGFloat = 16
        for (screen, maxSize, gap) in [
            (landscape, CGSize.zero, gap), (landscape, .zero, 0),
            (landscape, CGSize(width: 0, height: landscape.height / 2), gap),
            (portrait, .zero, gap), (portrait, CGSize(width: portrait.width * 0.625, height: 0), gap)
        ] {
            let orientation: Monitor.Orientation = screen == portrait ? .vertical : .horizontal
            let fixture = try makeNiriTabbedColumn(screen: screen)
            let (controller, engine, column) = (fixture.controller, fixture.engine, fixture.column)
            for window in column.windowNodes {
                window.constraints = WindowSizeConstraints(
                    minSize: CGSize(width: 1, height: 1), maxSize: maxSize, isFixed: false
                )
            }
            let active = try XCTUnwrap(engine.projectedActiveWindow(in: column, workspaceId: fixture.workspaceId))
            for (edge, mode) in [
                (TabRailPosition.left, TabRailMode.reserved), (.left, .overlay), (.top, .reserved), (.top, .overlay)
            ] {
                let label = "\(orientation) max \(maxSize) gap \(gap) \(edge) \(mode)"
                controller.setTabRailPosition(edge)
                controller.setTabRailMode(mode)
                _ = engine.calculateLayout(
                    state: ViewportState(selectedNodeId: active.id), workspaceId: fixture.workspaceId,
                    monitorFrame: fixture.monitor.frame, gaps: (horizontal: gap, vertical: gap),
                    orientation: orientation
                )
                let settled = try XCTUnwrap(active.renderedFrame)
                let columnFrame = try XCTUnwrap(column.renderedFrame)
                if edge == .top {
                    for tile in try niriRailTiles(fixture) {
                        let bar = placement(try XCTUnwrap(tile), style: .topBar).barFrame
                        XCTAssertEqual(bar.minY - settled.maxY, TabBarMetrics.windowGap, label)
                        XCTAssertEqual(
                            columnFrame.maxY - bar.maxY >= gap,
                            orientation == .horizontal || gap == 0,
                            label
                        )
                    }
                    XCTAssertEqual(settled.width < columnFrame.width, orientation == .vertical, label)
                }
                for slide in [0, settled.width / 4] {
                    let window = settled.offsetBy(dx: slide, dy: 0)
                    active.renderedFrame = window
                    var expected = columnFrame
                    if edge == .top {
                        expected = CGRect(
                            x: settled.minX, y: columnFrame.minY, width: settled.width,
                            height: settled.maxY + TabBarMetrics.reservedHeight - columnFrame.minY
                        )
                    } else if edge == .left, mode == .overlay {
                        expected.origin.x = window.minX
                        expected.size.width = columnFrame.maxX - window.minX
                    }
                    for tile in try niriRailTiles(fixture) { XCTAssertEqual(tile, expected, label) }
                }
            }
        }
    }

    func testNiriTopBarHidesForFullscreenAndMaximizedWindows() throws {
        let fixture = try makeNiriTabbedColumn()
        let (controller, column) = (fixture.controller, fixture.column)
        let columnFrame = CGRect(x: 100, y: 0, width: 600, height: 800)
        column.frame = columnFrame
        column.renderedFrame = columnFrame
        let active = try XCTUnwrap(fixture.engine.projectedActiveWindow(in: column, workspaceId: fixture.workspaceId))
        for edge in [TabRailPosition.left, .top] {
            controller.setTabRailPosition(edge)
            for mode in [SizingMode.fullscreen, .maximized, .normal] {
                active.sizingMode = mode
                let hides = edge == .top && mode != .normal
                XCTAssertEqual(
                    try niriRailTiles(fixture), hides ? [.zero, nil] : [columnFrame, columnFrame], "\(edge) \(mode)"
                )
            }
        }
    }

    private func niriRailTiles(_ fixture: NiriFixture) throws -> [CGRect?] {
        let controller = fixture.controller
        let owner = TabRailOwner.niriColumn(fixture.column.id)
        let snapshot = controller.layoutRefreshController.buildMonitorSnapshot(
            for: fixture.monitor,
            orientation: controller.settings.monitors.effectiveOrientation(for: fixture.monitor)
        )
        let command = try XCTUnwrap(controller.niriLayoutHandler.niriTabRailGeometryCommands(
            engine: fixture.engine, workspaceId: fixture.workspaceId, monitor: snapshot,
            mode: controller.settings.tabRailModeUntracked
        ).first { $0.key.owner == owner })
        let info = controller.niriLayoutHandler.desiredTabRailInfos().first { $0.owner == owner }
        return [command.tileFrame, info?.tileFrame]
    }

    private func makeNiriTabbedColumn(
        screen: CGRect = CGRect(x: 0, y: 0, width: 1200, height: 800)
    ) throws -> NiriFixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMTabBarPlacementTests")
        let monitor = Monitor(
            id: .init(displayId: 20_014), displayId: 20_014, frame: screen, visibleFrame: screen,
            hasNotch: false, name: "Top Strip"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        controller.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        let workspaceId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "78", layoutType: .niri, controller: controller
        ))
        let tokens = [WindowToken(pid: 91_205, windowId: 1201), WindowToken(pid: 91_205, windowId: 1202)]
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        }
        let nodes = controller.workspaceManager.withEngineMutationScope {
            let first = engine.addWindow(token: tokens[0], to: workspaceId, afterSelection: nil)
            return (first, engine.addWindow(token: tokens[1], to: workspaceId, afterSelection: first.id))
        }
        let column = try XCTUnwrap(engine.findColumn(containing: nodes.0, in: workspaceId))
        let source = try XCTUnwrap(engine.findColumn(containing: nodes.1, in: workspaceId))
        controller.workspaceManager.withEngineMutationScope {
            engine.moveWindowToColumn(nodes.1, from: source, to: column, in: workspaceId)
            source.remove()
            column.displayMode = .tabbed
            engine.updateTabbedColumnVisibility(column: column)
        }
        XCTAssertTrue(controller.workspaceManager.setActiveWorkspace(workspaceId, on: monitor.id))
        return NiriFixture(
            controller: controller, monitor: monitor, engine: engine, column: column, workspaceId: workspaceId
        )
    }
}
