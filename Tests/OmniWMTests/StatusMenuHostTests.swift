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
            XCTAssertEqual(item.accessibilityHelp(), showsHelp ? control.explanation : nil)
            XCTAssertNil(menu.item(withTitle: StatusMenuControl.mouseWarpEnabled.label))
        }
    }

    func testExampleLeavesTheMenuSizeUnchanged() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        fixture.model.settings.statusMenu.showControlHelp = false
        let plainSize = try fixture.openMenu().size
        fixture.model.settings.statusMenu.showControlHelp = true
        let menu = try fixture.openMenu()

        XCTAssertEqual(menu.size, plainSize)
        XCTAssertTrue(menu.items.allSatisfy { $0.view == nil })
    }

    func testExampleFollowsControlsBesideTheMenuAndHidesElsewhere() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let menu = try fixture.openMenu()
        let example = fixture.host.controlExample
        let visible = try XCTUnwrap(NSScreen.main).visibleFrame
        let menuFrame = CGRect(x: visible.midX - 113, y: visible.maxY - 600, width: 226, height: 600)
        for (index, control) in StatusMenuControl.allCases.enumerated() {
            let row = CGRect(x: menuFrame.minX, y: menuFrame.maxY - 100 - CGFloat(index) * 24, width: 226, height: 24)
            example.show(control, row: row, menu: menuFrame)
            let frame = try XCTUnwrap(example.frame, control.label)
            XCTAssertEqual(example.control, control)
            XCTAssertFalse(frame.intersects(menuFrame), control.label)
            XCTAssertTrue(visible.contains(frame), control.label)
        }
        fixture.host.menu(menu, willHighlight: menu.item(withTitle: StatusMenuItem.settings.title))
        XCTAssertNil(example.frame)

        example.show(.focusFollowsMouse, row: menuFrame, menu: menuFrame)
        _ = try fixture.openMenu()
        XCTAssertNil(example.frame, "Closing the menu must remove its example")
    }

    func testTurningControlHelpOffHidesAnExampleAlreadyShown() throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let menu = try fixture.openMenu()
        let example = fixture.host.controlExample
        let visible = try XCTUnwrap(NSScreen.main).visibleFrame
        let menuFrame = CGRect(x: visible.midX - 113, y: visible.maxY - 600, width: 226, height: 600)
        example.show(.focusFollowsMouse, row: menuFrame, menu: menuFrame)
        XCTAssertNotNil(example.frame)

        fixture.model.settings.statusMenu.showControlHelp = false
        fixture.host.menu(menu, willHighlight: menu.item(withTitle: StatusMenuControl.focusCrossesMonitorAtEdge.label))

        XCTAssertNil(example.frame)
    }

    func testExampleMovesToTheSideWithRoom() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 870)
        let size = CGSize(width: 240, height: 220)
        for (x, isRight) in [(400.0, true), (1150.0, false)] {
            let menu = CGRect(x: x, y: 270, width: 226, height: 600)
            let row = CGRect(x: x, y: 500, width: 226, height: 24)
            let frame = StatusMenuControlExample.placement(size: size, row: row, menu: menu, visibleFrame: visible)
            XCTAssertEqual(frame.minX > menu.maxX, isRight)
            XCTAssertEqual(frame.maxX < menu.minX, !isRight)
            XCTAssertEqual(frame.midY, row.midY, accuracy: 0.5)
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

    func testCaptureRowsNeverReverseACaptureThatChangedWhileTheMenuWasOpen() async throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let controller = fixture.controller
        var saved: [URL] = []
        fixture.model.traceArtifactPresenter = { saved.append($0) }

        let record = try fixture.chooseDiagnosticsRow("Record a Problem")
        guard case .started = await controller.toggleTraceCapture(desiredState: .active) else {
            return XCTFail("The capture did not start")
        }
        let first = controller.traceCaptureStatus.startedAt
        record()
        await settleTasks()
        XCTAssertEqual(controller.traceCaptureStatus.phase, .recording, "An old start row must not stop a capture")
        XCTAssertEqual(controller.traceCaptureStatus.startedAt, first)

        let stop = try fixture.chooseDiagnosticsRow("Stop & Save Recording")
        _ = await controller.toggleTraceCapture(desiredState: .inactive)
        stop()
        await settleTasks()
        XCTAssertEqual(controller.traceCaptureStatus.phase, .idle, "An old stop row must not start a capture")
        _ = await controller.toggleTraceCapture(desiredState: .active)
        stop()
        await settleTasks()
        XCTAssertEqual(controller.traceCaptureStatus.phase, .recording, "An old stop row must not stop a newer capture")
        XCTAssertEqual(saved, [])

        let finished = expectation(description: "The capture shown in the menu is saved")
        fixture.model.traceArtifactPresenter = {
            saved.append($0)
            finished.fulfill()
        }
        try fixture.chooseDiagnosticsRow("Stop & Save Recording")()
        await fulfillment(of: [finished], timeout: failureBound)
        XCTAssertEqual(controller.traceCaptureStatus.phase, .idle)
        XCTAssertEqual(saved, [controller.traceCaptureStatus.lastArtifact?.url])
    }

    func testMenuOpenedFromATaskLetsOtherTasksRunWhileItIsOpen() async throws {
        let fixture = StatusMenuHostFixture()
        defer { fixture.cleanup() }
        let screen = try XCTUnwrap(NSScreen.main)
        let statusBar = StatusBarController(
            settings: fixture.model.settings,
            controller: fixture.controller,
            hiddenBarController: fixture.controller.hiddenBarController
        )
        statusBar.menuHost = fixture.host
        let closed = expectation(description: "The menu closed")
        var taskRan = false
        fixture.onPresent = { _ in
            Task { taskRan = true }
            // Menu tracking runs a nested run loop like this one.
            let deadline = Date(timeIntervalSinceNow: 1)
            while !taskRan, Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
            XCTAssertTrue(taskRan)
            closed.fulfill()
        }

        await Task {
            statusBar.routeClick(route: .menu, anchorFrame: .zero, screen: screen, edge: .below, monitorId: nil)
        }.value

        await fulfillment(of: [closed], timeout: failureBound)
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

    private func settleTasks() async {
        for _ in 0 ..< 3 { await Task {}.value }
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
            focusPolicyEngine: controller.focusPolicyEngine,
            motionPolicy: controller.motionPolicy,
            ownedWindowRegistry: controller.ownedWindowRegistry
        ) { [weak self] menu, _ in self?.onPresent(menu) }
    }

    func openMenu() throws -> NSMenu {
        var opened: NSMenu?
        onPresent = { opened = $0 }
        XCTAssertNil(host.trackMenu(from: anchor))
        return try XCTUnwrap(opened)
    }

    func chooseDiagnosticsRow(_ title: String) throws -> () -> Void {
        onPresent = { menu in
            guard let submenu = menu.item(withTitle: StatusMenuItem.diagnostics.title)?.submenu,
                  let row = submenu.item(withTitle: title)
            else { return XCTFail("\(title) is missing") }
            submenu.performActionForItem(at: submenu.index(of: row))
        }
        return try XCTUnwrap(host.trackMenu(from: anchor))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
