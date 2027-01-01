// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class SettingsIconTests: XCTestCase {
    private let windows = [
        CGSize(width: 760, height: 560),
        CGSize(width: 1104, height: 832)
    ]

    private func index(_ fixture: SettingsControlFixture) -> SettingsAllView {
        SettingsAllView(
            context: fixture.context(), apps: SettingsApps(), monitors: fixture.monitors,
            navigation: SettingsNavigationModel()
        )
    }

    func testEveryIconOpensItsOwnPageAtBothWidths() throws {
        let fixture = SettingsControlFixture(prefix: #function)
        defer { fixture.close() }
        let view = index(fixture)
        let destinations: [[SettingsTopic.Page]] = [
            [.windows, .border, .movement, .workspaces, .displays],
            [.shortcuts, .mouse, .trackpad, .rules, .colors],
            [.overview, .switcher, .palette, .launcher, .terminal],
            [.styles, .menuBar, .general, .permissions, .troubleshooting]
        ]
        XCTAssertEqual(SettingsAllView.rows.map(\.pages), destinations)
        for window in windows {
            let width = window.width - 2 * SettingsTabPage<EmptyView, EmptyView>.horizontalPadding
            let room = CGSize(width: width, height: SettingsIconRow.height)
            for (row, pages) in zip(SettingsAllView.rows, destinations) {
                let host = SettingsControlHost(view.buttons(in: row), size: room)
                defer { host.close() }
                let screens = NSScreen.screens.map(\.frame)
                let left = try XCTUnwrap(screens.map(\.minX).min())
                let bounds = host.window.frame
                host.window.animationBehavior = .none
                host.window.setFrameOrigin(CGPoint(x: left - 2 * bounds.width, y: bounds.minY))
                guard screens.allSatisfy({ !$0.intersects(host.window.frame) })
                else { return XCTFail("Window intersects a display") }
                host.window.orderBack(nil)
                host.window.layoutIfNeeded()
                host.window.display()
                CATransaction.flush()
                let frames = SettingsIconRow.Frames(width: width, count: pages.count)
                for (column, page) in pages.enumerated() {
                    let button = frames.button(at: column)
                    XCTAssertTrue(host.view.bounds.contains(button), page.title)
                    XCTAssertFalse(frames.title.intersects(button), page.title)
                    view.navigation.request(.tab(.all))
                    let point = host.view.convert(CGPoint(x: button.midX, y: button.midY), to: nil)
                    try click(point, in: host.window)
                    XCTAssertEqual(view.navigation.destination, .page(page.route), page.title)
                    XCTAssertEqual(view.navigation.tab, .all)
                }
            }
        }
    }

    private func click(_ point: NSPoint, in window: NSWindow) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ))
            window.sendEvent(event)
        }
    }

    func testLabelsFitAtTheNarrowestWidthWithoutTruncation() throws {
        let fixture = SettingsControlFixture(prefix: #function)
        defer { fixture.close() }
        let view = index(fixture)
        fixture.controller.diagnosticsIssues = [DiagnosticsIssue(kind: .accessibilityNotGranted)]
        for window in windows {
            let width = window.width - 2 * SettingsTabPage<EmptyView, EmptyView>.horizontalPadding
            for row in SettingsAllView.rows {
                let frames = SettingsIconRow.Frames(width: width, count: row.pages.count)
                for (column, page) in row.pages.enumerated() {
                    let button = frames.button(at: column)
                    let label = SettingsIconLabel(page: page, index: view)
                    let room = CGSize(width: button.width.rounded(.down), height: button.height)
                    let title = NSHostingController(rootView: label.title.fixedSize())
                    XCTAssertLessThanOrEqual(title.sizeThatFits(in: room).width, room.width, page.title)
                    let size = NSHostingController(
                        rootView: label.fixedSize(horizontal: false, vertical: true)
                    ).sizeThatFits(in: room)
                    XCTAssertLessThanOrEqual(size.width, room.width, page.title)
                    XCTAssertLessThanOrEqual(size.height, room.height, page.title)
                }
            }
        }
    }

    func testSubtitlesReflectTheCurrentSettings() throws {
        let fixture = SettingsControlFixture(prefix: #function, displays: ["Desk", "TV"])
        defer { fixture.close() }
        let view = index(fixture)
        let settings = fixture.settings
        let gap = 16.0
        settings.gaps.size = gap
        XCTAssertEqual(view.subtitle(for: .windows), "\(gap.formatted()) px gap")
        let desk = try XCTUnwrap(fixture.monitors.first)
        fixture.setSpace(gap / 2, on: .connected(desk))
        XCTAssertEqual(view.subtitle(for: .windows), "\(gap.formatted()) px default gap")
        let width = 4.5
        settings.borders.width = width
        settings.borders.enabled = true
        settings.borders.gradient = nil
        XCTAssertEqual(view.subtitle(for: .border), "One color · \(width.formatted()) px")
        var gradient = BorderGradient.default
        gradient.enabled = true
        settings.borders.gradient = gradient
        XCTAssertEqual(view.subtitle(for: .border), "Gradient · \(width.formatted()) px")
        settings.overview.enabled = true
        settings.windowSwitcher.enabled = true
        settings.quakeTerminal.enabled = true
        XCTAssertEqual(view.subtitle(for: .overview), "All windows at once")
        XCTAssertEqual(view.subtitle(for: .switcher), "Keys & order")
        XCTAssertEqual(view.subtitle(for: .terminal), "Shell & size")
        let policy = fixture.controller.motionPolicy
        policy.systemReducesMotion = false
        policy.animationsEnabled = true
        policy.animationFeel = .snappy
        XCTAssertEqual(view.subtitle(for: .movement), "Snappy")
        policy.animationsEnabled = false
        XCTAssertEqual(view.subtitle(for: .movement), "Off")
        policy.animationsEnabled = true
        policy.systemReducesMotion = true
        settings.borders.enabled = false
        settings.overview.enabled = false
        settings.windowSwitcher.enabled = false
        settings.quakeTerminal.enabled = false
        for page: SettingsTopic.Page in [.movement, .border, .overview, .switcher, .terminal] {
            XCTAssertEqual(view.subtitle(for: page), "Off", page.title)
        }
    }

    func testStyleNameFollowsTheActiveProfile() async throws {
        let fixture = SettingsControlFixture(prefix: #function)
        defer { fixture.close() }
        let view = index(fixture)
        let configuration = fixture.controller.workspaceBarManager.shellConfiguration
        let directory = fixture.settings.settingsFileURL.deletingLastPathComponent().appendingPathComponent("shell")
        guard configuration.shellDirectory.standardizedFileURL.path == directory.standardizedFileURL.path else {
            return XCTFail("Expected a private shell directory")
        }
        try ShellStyleFixture.install("lake", into: directory)
        try await configuration.refresh()
        XCTAssertEqual(view.subtitle(for: .styles), "Default")
        try await configuration.selectProfile("lake")
        XCTAssertEqual(view.subtitle(for: .styles), "Lake")
        await configuration.flush()
    }

    func testCountsAndDiagnosticsFollowChanges() throws {
        let fixture = SettingsControlFixture(prefix: #function, displays: ["Desk", "TV"])
        defer { fixture.close() }
        let view = index(fixture)
        let settings = fixture.settings
        XCTAssertEqual(view.subtitle(for: .displays), "\(fixture.monitors.count) displays")
        let rooms = [WorkspaceConfiguration(name: "Work"), WorkspaceConfiguration(name: "Home")]
        settings.workspaces.configurations = rooms
        XCTAssertEqual(view.subtitle(for: .workspaces), "\(rooms.count) workspaces")
        settings.appRules = []
        XCTAssertEqual(view.subtitle(for: .rules), "0 rules")
        let rules = [AppRule(bundleId: "org.test.Writer"), AppRule(bundleId: "org.test.Mail")]
        settings.appRules = rules
        XCTAssertEqual(view.subtitle(for: .rules), "\(rules.count) rules")
        var binding = try XCTUnwrap(HotkeyBindingRegistry.defaults().first { !$0.binding.isUnassigned })
        settings.hotkeyBindings = [binding]
        XCTAssertEqual(view.subtitle(for: .shortcuts), "1 shortcut")
        binding.binding = .unassigned
        settings.hotkeyBindings = [binding]
        XCTAssertEqual(view.subtitle(for: .shortcuts), "0 shortcuts")
        fixture.controller.diagnosticsIssues = []
        XCTAssertEqual(view.subtitle(for: .troubleshooting), "Record a problem")
        fixture.controller.diagnosticsIssues = [DiagnosticsIssue(kind: .accessibilityNotGranted)]
        XCTAssertEqual(view.subtitle(for: .troubleshooting), "1 thing needs attention")
    }
}
