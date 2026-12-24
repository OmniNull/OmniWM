// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

private final class SwapBar: TabRailWindow {
    override func hideInWindowServer() {}
    override func orderInWindowServer(above _: UInt32?) {}
    override func orderDirectly(above _: UInt32) {}
    override func moveInWindowServer(to _: CGRect) -> Bool {
        true
    }
}

extension TabBarViewTests {
    private func makeSwapBar(
        workspaceId: WorkspaceDescriptor.ID = WorkspaceDescriptor.ID(),
        owner: TabRailOwner = .niriColumn(NodeId()),
        style: TabRailStyle = .compact
    ) -> SwapBar {
        SwapBar(
            owner: owner,
            workspaceId: workspaceId,
            motionPolicy: MotionPolicy(animationsEnabled: false),
            style: style
        )
    }

    func testWindowSwapsViewWhenTheEdgeChanges() async throws {
        let workspaceId = WorkspaceDescriptor.ID()
        let owner = TabRailOwner.niriColumn(NodeId())
        let window = makeSwapBar(workspaceId: workspaceId, owner: owner)
        defer { window.close() }
        var selected: [Int] = []
        window.onSelect = { _, index, _ in selected.append(index) }
        let tile = CGRect(x: 100, y: 100, width: 400, height: 300)
        let title = String(repeating: "A long window title ", count: 4)
        let info = TabRailInfo(
            workspaceId: workspaceId, owner: owner, plannedSeq: 1, tileFrame: tile,
            tabCount: 8, activeVisualIndex: 0, activeWindowId: nil,
            tabs: makeTabs(8, title: title)
        )

        let steps: [(style: TabRailStyle, isBar: Bool)] = [(.compact, false), (.topBar, true), (.compact, false)]
        var previous: NSView?
        for (style, isBar) in steps {
            if previous != nil {
                try hover(window)
                XCTAssertTrue(window.hoverCard.isVisible, "\(style)")
            }
            window.update(info: info, forceOrdering: false, style: style)
            let view = try XCTUnwrap(window.contentView)
            XCTAssertTrue(isBar ? view is TabBarView : view is TabRailView, "\(style): \(type(of: view))")
            XCTAssertFalse(view === previous)
            XCTAssertFalse(window.hoverCard.isVisible, "\(style)")
            XCTAssertEqual(view.frame.size, window.frame.size)

            selected = []
            let point = try tabCenter(1, in: view)
            view.mouseDown(with: try mouseEvent(.leftMouseDown, at: point, windowNumber: window.windowNumber))
            view.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, windowNumber: window.windowNumber))
            XCTAssertEqual(selected, [1], "\(style)")

            let material = try materialView(in: view)
            let standInMaterial = NSVisualEffectView.Material.menu
            material.material = standInMaterial
            NotificationCenter.default.post(
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil
            )
            await Task { @MainActor in }.value
            XCTAssertNotEqual(material.material, standInMaterial, "\(style) view was not refreshed")
            previous = view
        }
    }

    func testBarClipOriginIsZeroWithoutAPanel() {
        let workspaceId = WorkspaceDescriptor.ID()
        let owner = TabRailOwner.niriColumn(NodeId())
        let window = makeSwapBar(workspaceId: workspaceId, owner: owner)
        defer { window.close() }
        let tile = CGRect(x: 100, y: 100, width: 400, height: 300)
        let display = CGRect(x: 0, y: 0, width: 1000, height: tile.maxY - TabBarMetrics.height)
        window.update(info: TabRailInfo(
            workspaceId: workspaceId, owner: owner, plannedSeq: 1, tileFrame: tile,
            visibleTileFrame: tile.intersection(display), tabCount: 2, activeVisualIndex: 0,
            activeWindowId: nil, displayFrame: display
        ), forceOrdering: false, style: .topBar)
        XCTAssertEqual(window.barFrame, CGRect(
            x: tile.minX, y: tile.maxY - TabBarMetrics.height, width: tile.width, height: TabBarMetrics.height
        ))
        XCTAssertEqual(window.barClipOrigin, .zero)
    }

    func testBarClipOriginIsMeasuredFromTheRoundedPanelOrigin() throws {
        let workspaceId = WorkspaceDescriptor.ID()
        let owner = TabRailOwner.niriColumn(NodeId())
        let window = makeSwapBar(workspaceId: workspaceId, owner: owner)
        defer { window.close() }
        let tabCount = 4
        let tile = CGRect(x: 100.5, y: 0.5, width: 600, height: 400)
        let visibleTile = CGRect(x: 300.75, y: 0.5, width: 400, height: 400)
        window.update(info: TabRailInfo(
            workspaceId: workspaceId, owner: owner, plannedSeq: 1, tileFrame: tile,
            visibleTileFrame: visibleTile, tabCount: tabCount, activeVisualIndex: 0, activeWindowId: nil
        ), forceOrdering: false, style: .topBar)
        let clip = CGPoint(x: visibleTile.minX.rounded(.down) - tile.minX.rounded(.down), y: 0)
        XCTAssertEqual(window.barClipOrigin, clip)
        let view = try XCTUnwrap(window.contentView as? TabBarView)
        let tabWidth = tile.width / CGFloat(tabCount)
        XCTAssertEqual(try XCTUnwrap(view.tabRect(for: 0)).minX, -clip.x)
        XCTAssertEqual(try XCTUnwrap(view.tabRect(for: 2)).minX, tabWidth * 2 - clip.x)
    }

    func testHalfPointMoveOfAWholeBarKeepsTheDrawingAndHover() throws {
        let workspaceId = WorkspaceDescriptor.ID()
        let owner = TabRailOwner.niriColumn(NodeId())
        let window = makeSwapBar(workspaceId: workspaceId, owner: owner)
        defer { window.close() }
        let tabCount = 4
        let tile = CGRect(x: 100, y: 100, width: 600, height: 300)
        let title = String(repeating: "A long window title ", count: 4)
        window.update(info: TabRailInfo(
            workspaceId: workspaceId, owner: owner, plannedSeq: 1, tileFrame: tile, visibleTileFrame: tile,
            tabCount: tabCount, activeVisualIndex: 0, activeWindowId: nil, tabs: makeTabs(tabCount, title: title)
        ), forceOrdering: false, style: .topBar)
        let view = try XCTUnwrap(window.contentView as? TabBarView)
        try hover(window)
        view.tabsView.display()
        XCTAssertFalse(view.tabsView.needsDisplay)

        let movedTile = tile.offsetBy(dx: 0.5, dy: 0.5)
        window.updateAnimationGeometry(TabRailGeometryCommand(
            key: TabRailKey(workspaceId: workspaceId, owner: owner), tileFrame: movedTile,
            visibleTileFrame: movedTile
        ))
        XCTAssertEqual(window.barClipOrigin, .zero)
        XCTAssertFalse(view.tabsView.needsDisplay)
        XCTAssertEqual(view.hoveredVisualIndex, 1)
        XCTAssertTrue(window.hoverCard.isVisible)
    }

    func testAccessibilityFramesFollowABarThatGrowsOffScreen() throws {
        let workspaceId = WorkspaceDescriptor.ID()
        let owner = TabRailOwner.niriColumn(NodeId())
        let window = makeSwapBar(workspaceId: workspaceId, owner: owner)
        defer { window.close() }
        let tabCount = 4
        let visibleTile = CGRect(x: 0, y: 0, width: 400, height: 400)
        func place(tileWidth: CGFloat) {
            window.update(info: TabRailInfo(
                workspaceId: workspaceId, owner: owner, plannedSeq: 1,
                tileFrame: CGRect(x: 0, y: 0, width: tileWidth, height: visibleTile.height),
                visibleTileFrame: visibleTile,
                tabCount: tabCount, activeVisualIndex: 0, activeWindowId: nil, tabs: makeTabs(tabCount)
            ), forceOrdering: false, style: .topBar)
        }
        for tileWidth in [visibleTile.width * 1.5, visibleTile.width * 2] {
            place(tileWidth: tileWidth)
            XCTAssertEqual(window.barClipOrigin, .zero)
            let view = try XCTUnwrap(window.contentView as? TabBarView)
            let children = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
            XCTAssertEqual(children[1].accessibilityFrame().width, tileWidth / CGFloat(tabCount))
        }
    }

    func testLeftRailKeepsItsRailViewAndNeverBuildsATopBar() throws {
        let workspaceId = WorkspaceDescriptor.ID()
        let owner = TabRailOwner.niriColumn(NodeId())
        let window = makeSwapBar(workspaceId: workspaceId, owner: owner)
        defer { window.close() }
        let rail = try XCTUnwrap(window.contentView as? TabRailView)
        let tile = CGRect(x: 100.5, y: 0.5, width: 600, height: 400)
        let visibleTile = CGRect(x: 300.75, y: 0.5, width: 400, height: 400)
        for (style, tabCount) in [(TabRailStyle.compact, 2), (.appIcons, 3), (.compact, 4)] {
            window.update(info: TabRailInfo(
                workspaceId: workspaceId, owner: owner, plannedSeq: 1, tileFrame: tile,
                visibleTileFrame: visibleTile, tabCount: tabCount, activeVisualIndex: 0, activeWindowId: nil,
                tabs: makeTabs(tabCount)
            ), forceOrdering: false, style: style)
            XCTAssertTrue(window.contentView === rail, "\(style)")
            XCTAssertFalse(containsTopBar(rail), "\(style)")
            XCTAssertEqual(window.barClipOrigin, .zero, "\(style)")
        }
    }

    func testWindowStartsWithTheViewForItsStyle() {
        for style in [TabRailStyle.compact, .appIcons, .topBar] {
            let window = makeSwapBar(style: style)
            defer { window.close() }
            let view = window.contentView
            XCTAssertTrue(style.edge == .top ? view is TabBarView : view is TabRailView, "\(style)")
        }
    }

    func testHoverFollowsTheCursorWhenOnlyTheClipMoves() throws {
        let workspaceId = WorkspaceDescriptor.ID()
        let owner = TabRailOwner.niriColumn(NodeId())
        let window = makeSwapBar(workspaceId: workspaceId, owner: owner)
        defer { window.close() }
        var selected: [Int] = []
        window.onSelect = { _, index, _ in selected.append(index) }
        let tabCount = 4
        let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let tile = CGRect(x: -200, y: 100, width: 1400, height: 300)
        let tabWidth = tile.width / CGFloat(tabCount)
        let shift = tabWidth / 2
        let movedTile = tile.offsetBy(dx: -shift, dy: 0)
        XCTAssertGreaterThanOrEqual(movedTile.maxX, display.maxX)
        let title = String(repeating: "A long window title ", count: 4)
        window.update(info: TabRailInfo(
            workspaceId: workspaceId, owner: owner, plannedSeq: 1, tileFrame: tile,
            visibleTileFrame: tile.intersection(display), tabCount: tabCount, activeVisualIndex: 0,
            activeWindowId: nil, tabs: makeTabs(tabCount, title: title), displayFrame: display
        ), forceOrdering: false, style: .topBar)
        let view = try XCTUnwrap(window.contentView as? TabBarView)
        let panelFrame = window.appliedFrame
        let boundaryInBar = tabWidth * 2
        let cursor = CGPoint(x: boundaryInBar - shift / 2 - window.barClipOrigin.x, y: TabBarMetrics.height / 2)
        view.mouseMoved(with: try mouseEvent(.mouseMoved, at: cursor, windowNumber: window.windowNumber))
        XCTAssertEqual(view.hoveredVisualIndex, 1)
        XCTAssertTrue(window.hoverCard.isVisible)

        window.updateAnimationGeometry(TabRailGeometryCommand(
            key: TabRailKey(workspaceId: workspaceId, owner: owner), tileFrame: movedTile,
            visibleTileFrame: movedTile.intersection(display), displayFrame: display
        ))
        XCTAssertEqual(window.appliedFrame, panelFrame)
        XCTAssertEqual(window.barClipOrigin.x, display.minX - movedTile.minX)
        XCTAssertNil(view.hoveredVisualIndex)
        XCTAssertFalse(window.hoverCard.isVisible)

        let underCursor = Int(((cursor.x + window.barClipOrigin.x) / tabWidth).rounded(.down))
        XCTAssertEqual(underCursor, 2)
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: cursor, windowNumber: window.windowNumber))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: cursor, windowNumber: window.windowNumber))
        XCTAssertEqual(selected, [underCursor])
    }

    private func containsTopBar(_ view: NSView) -> Bool {
        view is TabBarView || view.subviews.contains(where: containsTopBar)
    }

    private func hover(_ window: TabRailWindow) throws {
        let view = try XCTUnwrap(window.contentView)
        view.mouseMoved(with: try mouseEvent(
            .mouseMoved,
            at: try tabCenter(1, in: view),
            windowNumber: window.windowNumber
        ))
    }

    private func tabCenter(_ visualIndex: Int, in view: NSView) throws -> CGPoint {
        if let bar = view as? TabBarView {
            let rect = try XCTUnwrap(bar.tabRect(for: visualIndex))
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        let layout = TabRailLayout(
            tabCount: 8, bounds: view.bounds, activeVisualIndex: 0, scale: view.window?.backingScaleFactor ?? 2
        )
        let item = try XCTUnwrap(layout.items.first { $0.visualIndex == visualIndex })
        return CGPoint(x: item.pillRect.midX, y: item.pillRect.midY)
    }

    private func materialView(in view: NSView) throws -> NSVisualEffectView {
        if let bar = view as? TabBarView { return bar.backgroundView }
        return try XCTUnwrap(view.subviews.first as? TabRailTrackView)
    }
}
