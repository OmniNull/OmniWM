// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WindowSwitcherPanelTests: XCTestCase {
    func testOneAndTwoWindowPanelsFitTheirCardsAndOptionalFooter() throws {
        let panel = WindowSwitcherPanel(ownedWindowRegistry: OwnedWindowRegistry())
        defer { panel.close() }
        let screenFrame = CGRect(x: 0, y: 0, width: 1600, height: 900)
        for windowCount in [1, 2] {
            let items = (1 ... windowCount).map(makeItem)
            for showsFooter in [false, true] {
                panel.updateContent(
                    .init(
                        items: items, selected: items[0].handle.id, scope: .activeWorkspace,
                        hasCaptureAccess: true, showsFooter: showsFooter
                    ),
                    screenFrame: screenFrame
                )
                let content = try XCTUnwrap(panel.contentView)
                let cards = tiles(in: content)
                XCTAssertEqual(cards.count, windowCount)
                let card = try XCTUnwrap(cards.first)
                XCTAssertEqual(
                    panel.frame.width,
                    CGFloat(windowCount) * card.frame.width + CGFloat(windowCount - 1) * 12 + 32
                )
                XCTAssertEqual(panel.frame.height, card.frame.height + 32 + (showsFooter ? 28 : 0))
                XCTAssertEqual(panel.frame.midX, screenFrame.midX)
                let windowOriginGrid: CGFloat = 1
                XCTAssertEqual(panel.frame.midY, screenFrame.midY, accuracy: windowOriginGrid / 2)
                if showsFooter {
                    let button = try XCTUnwrap(content.subviews.compactMap { $0 as? NSButton }.first)
                    let count = try XCTUnwrap(content.subviews.compactMap { $0 as? NSTextField }.first)
                    XCTAssertLessThanOrEqual(button.frame.maxX + 12, count.frame.minX)
                    XCTAssertGreaterThanOrEqual(count.frame.width, count.intrinsicContentSize.width)
                    XCTAssertLessThanOrEqual(count.frame.maxX, content.bounds.width - 16)
                }
            }
        }
    }

    func testItsHoverTextsShowWhileAnotherAppIsInFront() throws {
        let panel = WindowSwitcherPanel(ownedWindowRegistry: OwnedWindowRegistry())
        defer { panel.close() }
        let item = makeItem(1)
        update(panel, items: [item])
        XCTAssertEqual(tiles(in: try XCTUnwrap(panel.contentView)).map(\.toolTip), [item.title])
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.allowsToolTipsWhenApplicationIsInactive)
    }

    func testPreparingPanelRequestsViewportPreviewsWithoutShowingLoadingCards() {
        let panel = WindowSwitcherPanel(ownedWindowRegistry: OwnedWindowRegistry())
        defer {
            panel.hide()
            panel.close()
        }
        let items = (1 ... 3).map(makeItem)
        var requested: [WindowToken] = []
        panel.onVisibleItemsChanged = { requested = $0.map(\.handle.id) }
        panel.prepare(
            content: .init(items: items, selected: items[1].handle.id, scope: .activeWorkspace, hasCaptureAccess: true),
            screenFrame: CGRect(x: 0, y: 0, width: 1600, height: 900)
        )
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(requested, items.map(\.handle.id))
        panel.hide()
        XCTAssertFalse(panel.isVisible)
    }

    func testPreviewFillsCardUsingOnlyCapturedContentForWideAndTallWindows() throws {
        let item = makeItem(1)
        let tile = WindowSwitcherTile(
            item: item, size: CGSize(width: 204, height: 204), selected: true,
            content: .init(items: [item], selected: item.handle.id, scope: .activeWorkspace, hasCaptureAccess: true)
        )
        let clip = try XCTUnwrap(tile.layer?.sublayers?.first)
        let thumbnail = try XCTUnwrap(clip.sublayers?.first)
        XCTAssertTrue(clip.masksToBounds)
        XCTAssertTrue(clip.isGeometryFlipped)
        XCTAssertEqual(clip.frame, tile.bounds.insetBy(dx: 2, dy: 2))
        let cases: [(CGRect, CGRect)] = [
            (CGRect(x: 0, y: 0, width: 400, height: 200), CGRect(x: -100, y: 0, width: 400, height: 400)),
            (CGRect(x: 100, y: 0, width: 200, height: 400), CGRect(x: -100, y: -100, width: 400, height: 400)),
            (CGRect(x: 0, y: 0, width: 400, height: 400), CGRect(x: 0, y: 0, width: 200, height: 200))
        ]
        for (contentRect, expectedFrame) in cases {
            let preview = try makeOverviewPreviewFrame(width: 400, height: 400, contentRect: contentRect)
            tile.updatePreview(preview)
            XCTAssertEqual(thumbnail.contentsRect, CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertEqual(thumbnail.contentsGravity, .resize)
            XCTAssertEqual(thumbnail.frame, expectedFrame)
        }
        tile.updatePreview(nil)
        XCTAssertNil(thumbnail.contents)
        XCTAssertEqual(thumbnail.contentsRect, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testClosingIdenticallyNamedWindowsKeepsSurvivingCardsAndCloseTargets() throws {
        let panel = WindowSwitcherPanel(ownedWindowRegistry: OwnedWindowRegistry())
        defer { panel.close() }
        let items = (1 ... 3).map(makeItem)
        var closed: [WindowToken] = []
        var selected: [WindowToken] = []
        panel.onClose = { closed.append($0) }
        panel.onSelect = { selected.append($0) }
        update(panel, items: items)
        let original = tiles(in: try XCTUnwrap(panel.contentView))
        XCTAssertEqual(original.count, 3)
        try clickClose(original[1])
        XCTAssertEqual(closed, [items[1].handle.id])
        XCTAssertTrue(selected.isEmpty)

        update(panel, items: [items[0], items[2]])
        let remaining = tiles(in: try XCTUnwrap(panel.contentView))
        XCTAssertEqual(remaining.map(\.handle.id), [items[0].handle.id, items[2].handle.id])
        XCTAssertTrue(remaining[0] === original[0])
        XCTAssertTrue(remaining[1] === original[2])
        XCTAssertNil(original[1].superview)
        try clickClose(remaining[1])
        XCTAssertEqual(closed, [items[1].handle.id, items[2].handle.id])
        XCTAssertTrue(selected.isEmpty)

        update(panel, items: [items[0]])
        XCTAssertEqual(tiles(in: try XCTUnwrap(panel.contentView)).map(\.handle.id), [items[0].handle.id])
        update(panel, items: [])
        XCTAssertTrue(tiles(in: try XCTUnwrap(panel.contentView)).isEmpty)
    }

    func testHoverUsesNewCardPositionAfterRemovalAndPanelResize() throws {
        let panel = WindowSwitcherPanel(ownedWindowRegistry: OwnedWindowRegistry())
        defer { panel.close() }
        let items = (1 ... 3).map(makeItem)
        update(panel, items: items)
        let original = tiles(in: try XCTUnwrap(panel.contentView))
        let tile = original[2]
        tile.updateTrackingAreas()
        let button = try XCTUnwrap(tile.subviews.compactMap { $0 as? NSButton }.first)
        let oldPoint = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
        tile.updateHover(at: oldPoint)
        XCTAssertFalse(button.isHidden)

        update(panel, items: [items[0], items[2]])
        tile.updateHover(at: oldPoint)
        XCTAssertTrue(button.isHidden)
        let newPoint = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
        tile.updateHover(at: newPoint)
        XCTAssertFalse(button.isHidden)
        let retiredExit = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseExited, location: oldPoint, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ))
        tile.mouseExited(with: retiredExit)
        XCTAssertFalse(button.isHidden, "An exit from a retired tracking area must not override the current hover")
        try clickClose(tile)
    }

    private func clickClose(_ tile: WindowSwitcherTile) throws {
        let button = try XCTUnwrap(tile.subviews.compactMap { $0 as? NSButton }.first)
        let center = NSPoint(x: button.frame.midX, y: button.frame.midY)
        tile.updateHover(at: tile.convert(center, to: nil))
        XCTAssertFalse(button.isHidden)
        let target = tile.hitTest(tile.convert(center, to: tile.superview))
        XCTAssertTrue(target === button)
        button.performClick(nil)
    }

    private func update(_ panel: WindowSwitcherPanel, items: [WindowSwitcherItem]) {
        panel.updateContent(
            .init(items: items, selected: items.first?.handle.id, scope: .activeWorkspace, hasCaptureAccess: true),
            screenFrame: CGRect(x: 0, y: 0, width: 1600, height: 900)
        )
    }

    private func tiles(in view: NSView) -> [WindowSwitcherTile] {
        if let tile = view as? WindowSwitcherTile { return [tile] }
        return view.subviews.flatMap { tiles(in: $0) }
    }

    private func makeItem(_ id: Int) -> WindowSwitcherItem {
        WindowSwitcherItem(
            handle: WindowHandle(id: WindowToken(pid: 123, windowId: id)),
            title: "empty project", appName: "Zed", icon: nil, workspaceName: "1", isMinimized: false
        )
    }
}
