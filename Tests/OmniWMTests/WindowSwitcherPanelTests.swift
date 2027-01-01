// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WindowSwitcherPanelTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1600, height: 900)

    private func makePanel() -> WindowSwitcherPanel {
        let panel = WindowSwitcherPanel(ownedWindowRegistry: OwnedWindowRegistry())
        addTeardownBlock { @MainActor in
            panel.hide()
            panel.close()
        }
        return panel
    }

    private func makeItem(_ id: Int, title: String = "empty project") -> WindowSwitcherItem {
        WindowSwitcherItem(
            handle: WindowHandle(id: WindowToken(pid: 123, windowId: id)), title: title, appName: "Zed", icon: nil,
            workspace: WindowSwitcherWorkspace(tag: "1", name: "Code"), isMinimized: false
        )
    }

    private func content(
        _ items: [WindowSwitcherItem], look: WindowSwitcherLook = .picture, selected: Int? = 0, current: Int? = nil,
        hasPictures: Bool = true, showsFooter: Bool = true
    ) -> WindowSwitcherPanel.Content {
        .init(
            look: look, items: items, selected: selected.map { items[$0].handle.id }, scope: .activeWorkspace,
            current: current.map { items[$0].handle }, hasCaptureAccess: hasPictures, showsFooter: showsFooter
        )
    }

    func testThePanelTakesItsLayoutAndStandsInTheMiddle() throws {
        let panel = makePanel()
        for (look, showsFooter) in WindowSwitcherLook.allCases.flatMap({ [($0, false), ($0, true)] }) {
            for count in [1, 2, 7] {
                panel.updateContent(
                    content((1 ... count).map { makeItem($0) }, look: look, showsFooter: showsFooter),
                    screenFrame: screen
                )
                let layout = WindowSwitcherLayout(
                    look: look, count: count, screen: screen.size, hasPictures: true, showsFooter: showsFooter
                )
                XCTAssertEqual(panel.frame.size, layout.size)
                let windowOriginGrid: CGFloat = 1
                XCTAssertEqual(panel.frame.midX, screen.midX, accuracy: windowOriginGrid / 2)
                XCTAssertEqual(panel.frame.origin, layout.origin(on: screen))
                XCTAssertEqual(panel.tiles.map(\.frame), (0 ..< count).map(layout.frame))
                XCTAssertEqual(panel.footer.isHidden, look == .place || !showsFooter)
                XCTAssertEqual(panel.header.isHidden, look != .picture)
                XCTAssertEqual(panel.header.frame.maxY, layout.size.height)
            }
        }
    }

    func testTheScopeButtonStandsWhereItsLookHasRoom() {
        let panel = makePanel()
        let items = [makeItem(1)]
        panel.updateContent(content(items, look: .picture, showsFooter: false), screenFrame: screen)
        XCTAssertFalse(panel.scopeButton.isHidden)
        XCTAssertTrue(panel.header.frame.contains(panel.scopeButton.frame))
        panel.updateContent(content(items, look: .name), screenFrame: screen)
        XCTAssertFalse(panel.scopeButton.isHidden)
        XCTAssertTrue(panel.footer.frame.contains(panel.scopeButton.frame))
        panel.updateContent(content(items, look: .name, showsFooter: false), screenFrame: screen)
        XCTAssertTrue(panel.scopeButton.isHidden)
        panel.updateContent(content(items, look: .place), screenFrame: screen)
        XCTAssertTrue(panel.scopeButton.isHidden)
        var presses = 0
        panel.onCycleScope = { presses += 1 }
        panel.scopeButton.performClick(nil)
        XCTAssertEqual(presses, 1)
    }

    func testAnotherLookBringsItsOwnCards() {
        let panel = makePanel()
        let items = (1 ... 3).map { makeItem($0) }
        panel.prepare(content: content(items), screenFrame: screen)
        XCTAssertTrue(panel.tiles.allSatisfy { $0 is WindowSwitcherCard })
        let cards = panel.tiles
        panel.prepare(content: content(items, look: .name, selected: 1), screenFrame: screen)
        XCTAssertTrue(panel.tiles.allSatisfy { $0 is WindowSwitcherRow })
        XCTAssertTrue(cards.allSatisfy { $0.superview == nil })
        XCTAssertEqual(panel.tiles.map(\.isSelected), [false, true, false])
    }

    func testTheChosenWindowIsAlwaysInViewAlsoAfterAnotherLook() throws {
        let items = (1 ... 60).map { makeItem($0) }
        let panel = makePanel()
        for look in WindowSwitcherLook.allCases + WindowSwitcherLook.allCases.reversed() {
            for index in [0, 31, 59] {
                panel.prepare(content: content(items, look: look, selected: index), screenFrame: screen)
                let tile = try XCTUnwrap(panel.tile(for: items[index].handle.id))
                XCTAssertTrue(tile.visibleRect.contains(tile.bounds))
            }
        }
    }

    func testShortenedNamesKeepTheirOwnFontAndColor() throws {
        let long = String(repeating: "A long title ", count: 20)
        let panel = makePanel()
        for look in WindowSwitcherLook.allCases {
            panel.updateContent(
                content([makeItem(1, title: long), makeItem(2)], look: look, current: 1),
                screenFrame: screen
            )
            let layers = (panel.tiles + [panel.header, panel.footer]).compactMap(\.layer)
            let texts = layers.flatMap { texts(in: $0) }
            XCTAssertGreaterThan(texts.count, panel.tiles.count)
            for text in texts {
                let string = try XCTUnwrap(text.string as? NSAttributedString)
                guard string.length > 0 else { continue }
                let font = try XCTUnwrap(string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
                let color = try XCTUnwrap(string.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
                XCTAssertEqual(text.fontSize, font.pointSize)
                XCTAssertEqual(text.foregroundColor, color.cgColor)
            }
        }
    }

    private func texts(in layer: CALayer) -> [CATextLayer] {
        ((layer as? CATextLayer).map { [$0] } ?? []) + (layer.sublayers ?? []).flatMap { texts(in: $0) }
    }

    func testLinesSeparateNamesExceptAroundTheChosenOne() {
        let panel = makePanel()
        let items = (1 ... 5).map { makeItem($0) }
        for selected in Array(items.indices) + [0, 4, 1, 3] {
            panel.prepare(content: content(items, look: .name, selected: selected), screenFrame: screen)
            XCTAssertEqual(
                panel.tiles.compactMap { ($0 as? WindowSwitcherRow)?.showsLine },
                items.indices.map { $0 != selected && $0 + 1 != selected && $0 != items.indices.last }
            )
        }
    }

    func testItsHoverTextsShowWhileAnotherAppIsInFront() {
        let panel = makePanel()
        let item = makeItem(1)
        panel.updateContent(content([item]), screenFrame: screen)
        XCTAssertEqual(panel.tiles.map(\.toolTip), [item.title])
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.allowsToolTipsWhenApplicationIsInactive)
    }

    func testPreparingAsksForThePicturesInViewWithoutShowingThePanel() {
        let panel = makePanel()
        let items = (1 ... 3).map { makeItem($0) }
        var requested: [WindowToken] = []
        panel.onVisibleItemsChanged = { requested = $0.map(\.handle.id) }
        panel.prepare(content: content(items, selected: 1), screenFrame: screen)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(requested, items.map(\.handle.id))
    }

    func testChoosingAnotherWindowKeepsEveryCardAndAsksForNoPicture() throws {
        let items = [makeItem(1, title: "Tile.swift"), makeItem(2, title: "Panel.swift"), makeItem(3)]
        var requests = 0
        for look in WindowSwitcherLook.allCases {
            let panel = makePanel()
            panel.prepare(content: content(items, look: look), screenFrame: screen)
            let cards = panel.tiles
            panel.onVisibleItemsChanged = { _ in requests += 1 }
            for index in [1, 2, 0] {
                panel.prepare(content: content(items, look: look, selected: index), screenFrame: screen)
                XCTAssertTrue(zip(panel.tiles, cards).allSatisfy { $0 === $1 })
                XCTAssertEqual(panel.tiles.map(\.isSelected), items.indices.map { $0 == index })
                if look != .place { XCTAssertEqual(panel.footer.position, "\(index + 1) of \(items.count)") }
                if look == .picture { XCTAssertEqual(panel.header.name, panel.tiles[index].name) }
            }
        }
        XCTAssertEqual(requests, 0)
        let panel = makePanel()
        panel.prepare(content: content(items), screenFrame: screen)
        panel.onVisibleItemsChanged = { _ in requests += 1 }
        var renamed = items
        renamed[0].title = "Header.swift"
        panel.prepare(content: content(renamed), screenFrame: screen)
        XCTAssertEqual(panel.header.name?.text, renamed[0].title)
        XCTAssertEqual(requests, 1)
    }

    func testAPictureFillsItsPlaceFromTheTopWithoutTheEmptyPartOfTheCapture() throws {
        for look in WindowSwitcherLook.allCases where look != .place {
            try checkThePicture(of: .make(
                look, item: makeItem(1), name: WindowSwitcherName(text: "Window"), hasPicture: true
            ))
        }
    }

    private func checkThePicture(of tile: WindowSwitcherTile) throws {
        let well = tile.well
        let picture = try XCTUnwrap(well.sublayers?.first)
        XCTAssertTrue(well.masksToBounds)
        XCTAssertTrue(well.isGeometryFlipped)
        XCTAssertEqual(well.bounds.size, WindowSwitcherLayout.shape(of: tile.look, hasPictures: true).picture)
        let surface: CGFloat = 400
        for captured in [
            CGRect(x: 0, y: 0, width: 400, height: 200), CGRect(x: 100, y: 0, width: 200, height: 400),
            CGRect(x: 0, y: 0, width: 400, height: 400)
        ] {
            tile.updatePreview(try makeOverviewPreviewFrame(
                width: Int(surface), height: Int(surface), contentRect: captured
            ))
            let scale = picture.frame.width / surface
            XCTAssertEqual(picture.frame.height, surface * scale, accuracy: .ulpOfOne * surface)
            let window = CGRect(
                x: picture.frame.minX + captured.minX * scale, y: picture.frame.minY + captured.minY * scale,
                width: captured.width * scale, height: captured.height * scale
            )
            XCTAssertEqual(window.minY, 0)
            XCTAssertEqual(window.midX, well.bounds.midX, accuracy: .ulpOfOne * surface)
            XCTAssertEqual(
                min(window.width / well.bounds.width, window.height / well.bounds.height), 1, accuracy: .ulpOfOne * 4
            )
            XCTAssertNotNil(picture.contents)
        }
        tile.updatePreview(nil)
        XCTAssertNil(picture.contents)
    }

    func testClosingIdenticallyNamedWindowsKeepsSurvivingCardsAndCloseTargets() throws {
        let panel = makePanel()
        let items = (1 ... 3).map { makeItem($0) }
        var closed: [WindowToken] = []
        var selected: [WindowToken] = []
        panel.onClose = { closed.append($0) }
        panel.onSelect = { selected.append($0) }
        panel.updateContent(content(items), screenFrame: screen)
        let original = panel.tiles
        try clickClose(original[1], in: panel)
        XCTAssertEqual(closed, [items[1].handle.id])

        panel.updateContent(content([items[0], items[2]]), screenFrame: screen)
        XCTAssertEqual(panel.tiles.map(\.handle.id), [items[0].handle.id, items[2].handle.id])
        XCTAssertTrue(panel.tiles[0] === original[0])
        XCTAssertTrue(panel.tiles[1] === original[2])
        XCTAssertNil(original[1].superview)
        try clickClose(panel.tiles[1], in: panel)
        XCTAssertEqual(closed, [items[1].handle.id, items[2].handle.id])
        XCTAssertTrue(selected.isEmpty)

        panel.updateContent(content([items[0]]), screenFrame: screen)
        XCTAssertEqual(panel.tiles.map(\.handle.id), [items[0].handle.id])
        panel.updateContent(content([], selected: nil), screenFrame: screen)
        XCTAssertTrue(panel.tiles.isEmpty)
    }

    func testTheCloseButtonFollowsThePointerAlsoAfterCardsMoved() throws {
        let panel = makePanel()
        let items = (1 ... 3).map { makeItem($0) }
        panel.updateContent(content(items), screenFrame: screen)
        let tile = panel.tiles[2]
        let before = middle(of: tile)
        panel.updateHover(at: before)
        XCTAssertEqual(panel.tiles.map(\.isHovered), [false, false, true])

        panel.updateContent(content([items[0], items[2]]), screenFrame: screen)
        panel.updateHover(at: before)
        XCTAssertFalse(tile.isHovered)
        panel.updateHover(at: middle(of: tile))
        XCTAssertEqual(panel.tiles.map(\.isHovered), [false, true])
        panel.updateHover(at: nil)
        XCTAssertEqual(panel.tiles.map(\.isHovered), [false, false])
    }

    func testACardKeepsReachingItsWindowAfterItGotANewId() throws {
        let panel = makePanel()
        let items = (1 ... 2).map { makeItem($0) }
        var clicked: [WindowToken] = []
        panel.onSelect = { clicked.append($0) }
        panel.onClose = { clicked.append($0) }
        panel.updateContent(content(items), screenFrame: screen)
        let replaced = WindowToken(pid: 123, windowId: 77)
        items[1].handle.id = replaced
        panel.tiles[1].onSelect()
        panel.tiles[1].onClose()
        XCTAssertEqual(clicked, [replaced, replaced])
    }

    func testMinimizedWindowsShowNoPictureAndTheCurrentOneIsMarked() throws {
        let panel = makePanel()
        var items = (1 ... 3).map { makeItem($0) }
        items[2].isMinimized = true
        for (look, hasPictures) in WindowSwitcherLook.allCases.flatMap({ [($0, true), ($0, false)] }) {
            panel.updateContent(content(items, look: look, current: 0, hasPictures: hasPictures), screenFrame: screen)
            XCTAssertEqual(panel.tiles.map(\.mark), ["You’re here", nil, "Minimized"])
        }
        panel.updateContent(content(items, current: 0), screenFrame: screen)
        for item in items { panel.updatePreview(try makeOverviewPreviewFrame(), for: item.handle) }
        XCTAssertEqual(panel.tiles.map(\.hasPreview), [true, true, false])
        items[1].isMinimized = true
        panel.updateContent(content(items, current: 0), screenFrame: screen)
        XCTAssertEqual(panel.tiles.map(\.hasPreview), [true, false, false])
    }

    private func middle(of tile: WindowSwitcherTile) -> NSPoint {
        tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
    }

    private func clickClose(_ tile: WindowSwitcherTile, in panel: WindowSwitcherPanel) throws {
        panel.updateHover(at: middle(of: tile))
        let button = try XCTUnwrap(tile.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertFalse(button.isHidden)
        let center = NSPoint(x: button.frame.midX, y: button.frame.midY)
        XCTAssertTrue(tile.hitTest(tile.convert(center, to: tile.superview)) === button)
        button.performClick(nil)
    }
}
