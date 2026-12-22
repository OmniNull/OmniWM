// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class StatusMenuHostTests: XCTestCase {
    func testMenuListsVisibleSectionsWithoutStraySeparators() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let settings = fixture.model.settings.statusMenu
        settings.setMenuItem(.appRules, isVisible: false)
        settings.setMenuItem(.diagnostics, isVisible: false)
        let menu = try fixture.openMenu()
        let titles = menu.items.map(\.title)

        XCTAssertEqual(titles.first, "OmniWM")
        XCTAssertEqual(titles.last, "Quit OmniWM")
        XCTAssertTrue(titles.contains(StatusMenuItem.settings.title))
        XCTAssertFalse(titles.contains(StatusMenuItem.appRules.title))
        XCTAssertFalse(titles.contains(StatusMenuItem.diagnostics.title))
        for title in [StatusMenuItem.advanced.title, StatusMenuItem.helpLinks.title] {
            XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: title)?.submenu).items.isEmpty, title)
        }
        assertSeparatorsOnlySplitSections(menu)
    }

    func testHidingEverythingStillLeavesQuit() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        fixture.model.settings.statusMenu.showControls = false
        fixture.model.settings.statusMenu.showMenuItems = false
        let menu = try fixture.openMenu()

        XCTAssertEqual(menu.items.last?.title, "Quit OmniWM")
        XCTAssertEqual(menu.items.last?.isEnabled, true)
        XCTAssertNil(menu.item(withTitle: "Controls"))
        XCTAssertNil(menu.item(withTitle: StatusMenuItem.settings.title))
        assertSeparatorsOnlySplitSections(menu)
    }

    func testEveryRowKeepsItsIconVisible() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let menu = try fixture.openMenu()
        let rows = (menu.items + menu.items.flatMap { $0.submenu?.items ?? [] })
            .filter { !$0.isSeparatorItem && !$0.isSectionHeader && $0.view == nil }

        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            XCTAssertNotNil(row.image, row.title)
            if #available(macOS 27.0, *) { XCTAssertEqual(row.preferredImageVisibility, .visible, row.title) }
        }
    }

    func testControlsShowTheirStateAndHelpFollowsTheSetting() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let settings = fixture.model.settings
        settings.statusMenu.setControl(StatusMenuControl.mouseWarpEnabled.rawValue, isVisible: false)
        for (isOn, showsHelp) in [(true, true), (false, false)] {
            settings.focus.crossesMonitorAtEdge = isOn
            settings.statusMenu.showControlHelp = showsHelp
            let control = StatusMenuControl.focusCrossesMonitorAtEdge
            let menu = try fixture.openMenu()
            let item = try XCTUnwrap(menu.item(withTitle: control.label))

            XCTAssertEqual(item.state, isOn ? .on : .off)
            XCTAssertEqual(item.toolTip, showsHelp ? control.explanation : nil)
            XCTAssertNil(menu.item(withTitle: StatusMenuControl.mouseWarpEnabled.label))
        }
    }

    func testChosenActionIsReturnedOnlyAfterTrackingAndFocusProtectionEnd() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let settings = fixture.model.settings
        let focusPolicy = fixture.controller.focusPolicyEngine
        settings.focus.crossesMonitorAtEdge = false
        fixture.onPresent = { [host = fixture.host!] menu in
            XCTAssertTrue(host.isVisible)
            XCTAssertFalse(focusPolicy.evaluate(.managedFocusRecovery).allowsFocusChange)
            menu.performActionForItem(at: menu.indexOfItem(
                withTitle: StatusMenuControl.focusCrossesMonitorAtEdge.label
            ))
            XCTAssertFalse(settings.focus.crossesMonitorAtEdge)
        }

        let action = try XCTUnwrap(fixture.host.trackMenu(from: fixture.anchor))

        XCTAssertFalse(fixture.host.isVisible)
        XCTAssertTrue(focusPolicy.evaluate(.managedFocusRecovery).allowsFocusChange)
        XCTAssertFalse(settings.focus.crossesMonitorAtEdge)
        action()
        XCTAssertTrue(settings.focus.crossesMonitorAtEdge)
    }

    func testSubmenuItemPerformsItsOwnAction() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        var performed: [SettingsFileAction] = []
        fixture.model.settingsFileActionPerformer = { action, _ in
            performed.append(action)
            return .opened
        }
        fixture.onPresent = { menu in
            guard let submenu = menu.item(withTitle: StatusMenuItem.advanced.title)?.submenu else {
                return XCTFail("The Advanced submenu is missing")
            }
            submenu.performActionForItem(at: submenu.indexOfItem(withTitle: "Edit Settings File"))
        }

        fixture.host.trackMenu(from: fixture.anchor)?()

        XCTAssertEqual(performed, [.open])
    }

    func testClosingWithoutAChoiceReturnsNothingAndForgetsEarlierChoices() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        fixture.onPresent = { $0.performActionForItem(at: $0.indexOfItem(withTitle: "Quit OmniWM")) }
        XCTAssertNotNil(fixture.host.trackMenu(from: fixture.anchor))
        fixture.onPresent = { [host = fixture.host!, anchor = fixture.anchor] _ in
            XCTAssertNil(host.trackMenu(from: anchor), "A menu that is already open must not open again")
            XCTAssertTrue(host.isVisible)
        }

        XCTAssertNil(fixture.host.trackMenu(from: fixture.anchor))
        XCTAssertFalse(fixture.host.isVisible)
    }

    func testQuitTerminatesFromTheRunLoopAfterTheMenuActionReturns() async {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let terminated = expectation(description: "Quit dispatched from the application run loop")
        var menuActionReturned = false

        fixture.model.quit {
            XCTAssertTrue(menuActionReturned)
            terminated.fulfill()
        }
        menuActionReturned = true

        await fulfillment(of: [terminated], timeout: failureBound)
    }

    private func assertSeparatorsOnlySplitSections(_ menu: NSMenu, line: UInt = #line) {
        XCTAssertEqual(menu.items.first?.isSeparatorItem, false, line: line)
        XCTAssertEqual(menu.items.last?.isSeparatorItem, false, line: line)
        for (item, next) in zip(menu.items, menu.items.dropFirst()) {
            XCTAssertFalse(item.isSeparatorItem && next.isSeparatorItem, line: line)
        }
    }
}

@MainActor
private final class StatusMenuHostFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("OmniWMStatusMenuHostTests-\(UUID())")
    let anchor = StatusMenuAnchor.frame(.zero, edge: .below, visibleFrame: .zero)
    let controller: WMController
    let model: StatusMenuModel
    var onPresent: (NSMenu) -> Void = { _ in }
    private(set) var host: StatusMenuHost!

    init() {
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        controller = WMController(
            settings: settings,
            clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics")
        )
        model = StatusMenuModel(settings: settings, controller: controller)
        host = StatusMenuHost(
            model: model,
            focusPolicyEngine: controller.focusPolicyEngine
        ) { [weak self] menu, _ in self?.onPresent(menu) }
    }

    func openMenu() throws -> NSMenu {
        var opened: NSMenu?
        onPresent = { opened = $0 }
        XCTAssertNil(host.trackMenu(from: anchor))
        return try XCTUnwrap(opened)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
