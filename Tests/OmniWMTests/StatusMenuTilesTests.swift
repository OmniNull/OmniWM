// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class StatusMenuTilesTests: XCTestCase {
    private struct Fixture {
        let settings: SettingsStore
        let controller: WMController
        let model: StatusMenuModel
        let host: StatusMenuHost
        let sleeper: ManualSleeper
        let screen = CGRect(x: 40000, y: 40000, width: 1600, height: 1000)

        @MainActor func show() {
            host.show(
                attachment: PopupAttachment(anchor: CGPoint(x: screen.midX, y: screen.maxY)), visibleFrame: screen
            )
        }
    }

    private func makeFixture() -> Fixture {
        let root = TestTemporaryDirectory.makeProcessScoped(prefix: "StatusMenuTiles")
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        let controller = WMController(
            settings: settings, clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics"),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        let model = StatusMenuModel(settings: settings, controller: controller), sleeper = ManualSleeper()
        let host = StatusMenuHost(model: model, controller: controller) { try await sleeper.sleep(for: $0) }
        addTeardownBlock { @MainActor in host.dismiss() }
        return Fixture(settings: settings, controller: controller, model: model, host: host, sleeper: sleeper)
    }

    private func available(_ model: StatusMenuModel) -> [StatusMenuTile] {
        let controls = model.visibleToggleTiles.map { StatusMenuTile.control($0.control) }
        return StatusMenuTile.all.filter { $0 == .columnWidth || controls.contains($0) }
    }

    private func show(_ tiles: some Sequence<StatusMenuTile>, in fixture: Fixture) {
        fixture.settings.statusMenu.tiles = tiles.map(\.rawValue)
    }

    func testEverySwitchIsATileFromTheStart() {
        let fixture = makeFixture()
        let switches = fixture.model.switches
        XCTAssertEqual(switches.tiles, available(fixture.model))
        XCTAssertTrue(switches.others.isEmpty)
        XCTAssertEqual(
            Set(StatusMenuTile.all), Set(StatusMenuControl.allCases.map(StatusMenuTile.control) + [.columnWidth])
        )
        for tile in StatusMenuTile.all { XCTAssertEqual(StatusMenuTile(rawValue: tile.rawValue), tile) }
    }

    func testTilesCanBeAddedArrangedAndRemoved() throws {
        let fixture = makeFixture()
        let model = fixture.model, start = Array(StatusMenuTile.all.prefix(3))
        show(start, in: fixture)
        XCTAssertEqual(model.switches.others, available(model).filter { !start.contains($0) })
        XCTAssertFalse(model.switches.otherControls.contains(.columnWidth))
        model.addTile(.columnWidth)
        model.addTile(.columnWidth)
        XCTAssertEqual(model.switches.tiles, start + [.columnWidth])
        let turned = Array(model.switches.tiles.reversed())
        model.arrangeTiles(turned)
        XCTAssertEqual(model.switches.tiles, turned)
        model.removeTile(.columnWidth)
        XCTAssertEqual(model.switches.tiles, start.reversed())
        for tile in start { model.removeTile(tile) }
        XCTAssertTrue(model.switches.tiles.isEmpty)
        XCTAssertFalse(model.switches.isEmpty)
        let saved = try SettingsLuauFixture.decode(SettingsLuauDocument.initialSource(fixture.settings.toExport()))
        XCTAssertEqual(saved.statusMenu.tiles, [])
    }

    func testArrangingKeepsTilesThatAreNotAvailableRightNow() {
        let fixture = makeFixture()
        let model = fixture.model, first = StatusMenuTile.all[0], second = StatusMenuTile.all[1]
        let unknown = "aSwitchFromTheFuture"
        fixture.settings.statusMenu.tiles = [first.rawValue, unknown, second.rawValue]
        XCTAssertEqual(model.switches.tiles, [first, second])
        model.arrangeTiles([second, first])
        XCTAssertEqual(model.switches.tiles, [second, first])
        XCTAssertEqual(fixture.settings.statusMenu.tiles, [second.rawValue, unknown, first.rawValue])
    }

    func testAHiddenSwitchIsNeitherATileNorAmongTheOthers() {
        let fixture = makeFixture()
        fixture.settings.statusMenu.setControl(StatusMenuControl.bordersEnabled.rawValue, isVisible: false)
        fixture.settings.statusMenu.setControl(StatusMenuControl.mouseWarpEnabled.rawValue, isVisible: false)
        let switches = fixture.model.switches
        for tile in [StatusMenuTile.control(.bordersEnabled), .control(.mouseWarpEnabled)] {
            XCTAssertFalse(switches.tiles.contains(tile))
            XCTAssertFalse(switches.others.contains(tile))
        }
        fixture.settings.statusMenu.showControls = false
        XCTAssertTrue(fixture.model.switches.isEmpty)
    }

    func testAFileWithoutTilesGetsAllOfThem() throws {
        let export = try SettingsLuauFixture.decode(Data("return { statusMenu = { hiddenControls = {} } }".utf8))
        let fixture = makeFixture()
        fixture.settings.statusMenu.tiles = []
        fixture.settings.statusMenu.apply(export.statusMenu)
        XCTAssertEqual(fixture.model.switches.tiles, available(fixture.model))
        fixture.settings.statusMenu.apply(.init(tiles: [" bordersEnabled ", "bordersEnabled", ""]))
        XCTAssertEqual(fixture.settings.statusMenu.tiles, [StatusMenuControl.bordersEnabled.rawValue])
    }

    func testMoreShowsOnlyWhatIsVisibleAndHasNoEmptyParts() {
        let fixture = makeFixture()
        let model = fixture.model
        model.checkForUpdatesAction = {}
        XCTAssertTrue(model.moreSections.allSatisfy { !$0.isEmpty })
        let titles = model.moreSections.flatMap { $0.map(\.title) }
        for title in ["Window Sizes…", "App Rules…", "Check for Updates…", "Troubleshooting…", "Omni Sponsors"] {
            XCTAssertTrue(titles.contains(title), title)
        }
        XCTAssertEqual(Set(titles).count, titles.count)
        for item in StatusMenuItem.allCases { fixture.settings.statusMenu.setMenuItem(item, isVisible: false) }
        XCTAssertTrue(model.moreSections.isEmpty)
        XCTAssertTrue(model.homeActions.isEmpty)
    }

    func testTheWidthTileChangesTheWidthInEveryLayout() {
        for grows in [true, false] {
            func command(_ layout: ActiveLayoutKind, _ orientation: Monitor.Orientation) -> HotkeyCommand {
                StatusMenuModel.widthCommand(in: layout, orientation: orientation, grows: grows)
            }
            XCTAssertEqual(command(.niri, .horizontal), .sizing(.resizeContainerPrimarySpan(grow: grows)))
            XCTAssertEqual(command(.niri, .vertical), .sizing(.resizeWindowSecondarySpan(grow: grows)))
            for orientation in Monitor.Orientation.allCases {
                XCTAssertEqual(command(.dwindle, orientation), .dwindle(.resizeAlongAxis(.horizontal, grows)))
            }
        }
    }

    func testArrangingKeepsThePlaceOfAHiddenSwitch() {
        let fixture = makeFixture()
        let model = fixture.model, menu = fixture.settings.statusMenu, shown = model.switches.tiles
        let hidden = shown[1]
        menu.setControl(hidden.rawValue, isVisible: false)
        model.arrangeTiles(model.switches.tiles.reversed())
        menu.setControl(hidden.rawValue, isVisible: true)
        XCTAssertEqual(model.switches.tiles.firstIndex(of: hidden), 1)
        XCTAssertEqual(model.switches.tiles.filter { $0 != hidden }, shown.filter { $0 != hidden }.reversed())
    }

    func testMoreIsThereExactlyWhenItHasSomething() {
        let fixture = makeFixture()
        let model = fixture.model, menu = fixture.settings.statusMenu
        model.checkForUpdatesAction = {}
        for item in StatusMenuItem.allCases { menu.setMenuItem(item, isVisible: false) }
        XCTAssertFalse(model.hasMore)
        for item in StatusMenuItem.allCases {
            menu.setMenuItem(item, isVisible: true)
            XCTAssertEqual(model.hasMore, !model.moreSections.isEmpty, item.rawValue)
            menu.setMenuItem(item, isVisible: false)
        }
    }

    func testArrowKeysMoveThroughTheTilesAsTheyStand() {
        typealias Navigation = StatusMenuFocusNavigation
        let tiles = StatusMenuTile.all.compactMap { tile -> StatusMenuFocusItem? in
            if case let .control(control) = tile { .control(control) } else { nil }
        }.prefix(5)
        let order = tiles.enumerated().map { StatusMenuFocusStop(item: $1, row: $0 / StatusMenuTileGrid.columns) }
            + [StatusMenuFocusStop(item: .action("All"))]
            + ["A", "B", "C", "D"].map { StatusMenuFocusStop(item: .action($0), row: Navigation.buttonsRow) }
        func move(_ direction: Navigation.Direction, _ index: Int) -> Int? {
            Navigation.move(direction, from: order[index].item, in: order)
                .flatMap { next in order.firstIndex { $0.item == next } }
        }
        XCTAssertEqual(move(.right, 0), 1)
        XCTAssertNil(move(.right, 2))
        XCTAssertNil(move(.left, 3))
        XCTAssertEqual(move(.down, 0), 3)
        XCTAssertEqual(move(.down, 2), 4)
        XCTAssertEqual(move(.up, 3), 0)
        XCTAssertEqual(move(.down, 4), 5)
        XCTAssertEqual(move(.down, 5), 6)
        XCTAssertEqual(move(.right, 6), 7)
        XCTAssertEqual(move(.down, 9), 2)
        XCTAssertEqual(move(.next, 9), 0)
        XCTAssertEqual(move(.previous, 0), 9)
        XCTAssertEqual(Navigation.move(.down, from: .menu, in: order), order[0].item)
        XCTAssertEqual(Navigation.move(.up, from: .menu, in: order), order[9].item)
        XCTAssertNil(Navigation.move(.right, from: .menu, in: order))
    }
}

@MainActor
extension StatusMenuTilesTests {
    private func click(_ point: CGPoint, in fixture: Fixture) throws {
        let panel = try XCTUnwrap(fixture.host.panel), view = try XCTUnwrap(fixture.host.rootScrollView)
        let location = CGPoint(x: view.frame.minX + point.x, y: view.frame.maxY - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            try panel.sendEvent(XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            )))
        }
        view.documentView?.layoutSubtreeIfNeeded()
    }

    private func middle(of tile: Int) -> CGPoint {
        let inset: CGFloat = 12, gap: CGFloat = 8, height: CGFloat = 74
        let columns = CGFloat(StatusMenuTileGrid.columns)
        let width = (StatusMenuPage.root.width - 2 * inset - (columns - 1) * gap) / columns
        let column = CGFloat(tile % StatusMenuTileGrid.columns), row = CGFloat(tile / StatusMenuTileGrid.columns)
        return CGPoint(x: inset + column * (width + gap) + width / 2, y: inset + row * (height + gap) + height / 2)
    }

    func testAClickOnATileSwitchesItAndTheMenuStaysOpen() throws {
        let fixture = makeFixture()
        let index = try XCTUnwrap(fixture.model.switches.tiles.firstIndex(of: .control(.focusFollowsMouse)))
        let before = fixture.settings.focus.followsMouse
        fixture.show()
        try click(middle(of: index), in: fixture)
        XCTAssertEqual(fixture.settings.focus.followsMouse, !before)
        XCTAssertTrue(fixture.host.isVisible)
        try click(middle(of: index), in: fixture)
        XCTAssertEqual(fixture.settings.focus.followsMouse, before)
    }

    private func press(_ keyCode: Int, _ characters: String, in fixture: Fixture) throws {
        let panel = try XCTUnwrap(fixture.host.panel)
        try panel.sendEvent(XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode)
        )))
        fixture.host.rootScrollView?.documentView?.layoutSubtreeIfNeeded()
    }

    func testDownWalksTheAddButtonsLineByLine() throws {
        let fixture = makeFixture()
        let down = String(Character(try XCTUnwrap(UnicodeScalar(NSDownArrowFunctionKey))))
        show(StatusMenuTile.all.prefix(StatusMenuTileGrid.columns), in: fixture)
        fixture.show()
        let height = try XCTUnwrap(fixture.host.rootScrollView).frame.height
        try click(CGPoint(x: StatusMenuPage.root.width - 48, y: height - 23), in: fixture)
        let before = fixture.model.switches
        let tileRows = (before.tiles.count + StatusMenuTileGrid.columns - 1) / StatusMenuTileGrid.columns
        let strips = fixture.model.notices.count { $0.button != nil }
        for _ in 0 ..< strips + tileRows + 2 {
            try press(kVK_DownArrow, down, in: fixture)
        }
        try press(kVK_Return, "\r", in: fixture)
        let added = Set(fixture.model.switches.tiles).subtracting(before.tiles)
        XCTAssertEqual(added.count, 1)
        XCTAssertFalse(added.contains(before.others[0]))
        XCTAssertTrue(fixture.host.isVisible)
    }

    private func elapseDwell(_ fixture: Fixture) async throws {
        let dwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)
        fixture.sleeper.resumeNext()
        await dwell.value
    }

    private func explain(_ control: StatusMenuControl, in fixture: Fixture) -> StatusMenuPage {
        let page = StatusMenuPage.explanation(.control(control))
        fixture.host.updateSubmenuRowFrame(page, frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        fixture.host.hoverSubmenu(page, hovered: true)
        return page
    }

    func testPointingAtATileExplainsItAndLeavingItClosesTheExplanation() async throws {
        let fixture = makeFixture()
        fixture.show()
        let closed = try XCTUnwrap(fixture.host.panel).frame
        let borders = explain(.bordersEnabled, in: fixture)
        XCTAssertNil(fixture.host.presentation.expandedPage)
        try await elapseDwell(fixture)
        XCTAssertEqual(fixture.host.presentation.expandedPage, borders)
        XCTAssertGreaterThan(try XCTUnwrap(fixture.host.panel).frame.width, closed.width)

        let bar = explain(.workspaceBarEnabled, in: fixture)
        fixture.host.hoverSubmenu(borders, hovered: false)
        try await elapseDwell(fixture)
        XCTAssertEqual(fixture.host.presentation.expandedPage, bar)

        fixture.host.hoverSubmenu(bar, hovered: false)
        XCTAssertEqual(fixture.host.presentation.expandedPage, bar)
        try await elapseDwell(fixture)
        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertEqual(try XCTUnwrap(fixture.host.panel).frame, closed)
        XCTAssertEqual(
            fixture.sleeper.requestedDurations,
            [StatusMenuHost.explanationDwell, StatusMenuHost.branchDwell, StatusMenuHost.branchDwell]
        )
    }

    func testCrossingTilesQuicklyExplainsOnlyTheLastOne() async throws {
        let fixture = makeFixture()
        fixture.show()
        _ = explain(.bordersEnabled, in: fixture)
        let crossed = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)
        let bar = explain(.workspaceBarEnabled, in: fixture)
        await crossed.value
        XCTAssertNil(fixture.host.presentation.expandedPage)
        try await elapseDwell(fixture)
        XCTAssertEqual(fixture.host.presentation.expandedPage, bar)
        XCTAssertEqual(fixture.sleeper.pendingCount, 0)
    }

    func testCrossingATileOnTheWayOutStillClosesTheEarlierExplanation() async throws {
        let fixture = makeFixture()
        fixture.show()
        let borders = explain(.bordersEnabled, in: fixture)
        try await elapseDwell(fixture)
        fixture.host.hoverSubmenu(borders, hovered: false)
        let bar = explain(.workspaceBarEnabled, in: fixture)
        fixture.host.hoverSubmenu(bar, hovered: false)
        try await elapseDwell(fixture)
        XCTAssertNil(fixture.host.presentation.expandedPage)
    }

    func testEscapeClosesTheMenuEvenWhileATileIsExplained() async throws {
        let fixture = makeFixture()
        fixture.show()
        _ = explain(.bordersEnabled, in: fixture)
        try await elapseDwell(fixture)
        fixture.host.handleEscape()
        XCTAssertFalse(fixture.host.isVisible)
        XCTAssertNil(fixture.host.presentation.expandedPage)
    }

    func testAnExplanationNeverTakesTheKeyboard() async throws {
        let fixture = makeFixture()
        fixture.show()
        fixture.host.updateSubmenuRowFrame(.more, frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        fixture.host.openSubmenu(.more, enterKeyboard: true)
        XCTAssertTrue(fixture.host.presentation.hasKeyboard(.more))
        _ = explain(.bordersEnabled, in: fixture)
        try await elapseDwell(fixture)
        XCTAssertTrue(fixture.host.presentation.hasKeyboard(.root))
    }
}
