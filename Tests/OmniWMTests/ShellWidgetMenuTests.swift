// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class ShellWidgetMenuTests: XCTestCase {
    func testRightClicksOpenTheLayoutMenuUnlessTheWidgetUsesThem() throws {
        let widget = try ShellRenderedWidget(name: "menu", source: """
        function render(ctx) return ui.box{ w = 1, h = 1 } end
        function popout(ctx)
            return ui.row{
                ui.box{ w = 20, h = 10, fill = "accent" },
                ui.box{ w = 20, h = 10, onRightClick = "focus left" },
                ui.box{ w = 20, h = 10, menu = true, target = "workspace 1" },
            }
        end
        """)
        widget.layoutPopout()
        let surface = widget.surface
        XCTAssertFalse(surface.openContextMenu(at: CGPoint(x: 5, y: 5), option: true))

        var layoutMenus = 0
        var targetMenus = 0
        surface.onLayoutMenu = { _ in layoutMenus += 1 }
        surface.onMenu = { _ in targetMenus += 1 }
        XCTAssertTrue(surface.openContextMenu(at: CGPoint(x: 5, y: 5), option: false))
        XCTAssertEqual(layoutMenus, 1)
        XCTAssertFalse(surface.openContextMenu(at: CGPoint(x: 25, y: 5), option: false))
        XCTAssertEqual(layoutMenus, 1)
        XCTAssertTrue(surface.openContextMenu(at: CGPoint(x: 25, y: 5), option: true))
        XCTAssertEqual(layoutMenus, 2)
        XCTAssertTrue(surface.openContextMenu(at: CGPoint(x: 45, y: 5), option: false))
        XCTAssertEqual(targetMenus, 1)
        XCTAssertEqual(layoutMenus, 2)
    }

    func testTheLayoutMenuMovesWithinASideAcrossSidesAndOffTheBar() {
        let layout = ShellBarLayout(
            leading: ["omniwm", "workspaces"],
            trailing: ["clock"],
            widgets: [],
            profile: ShellDefaults.profile,
            customized: false
        )
        let bar: [WorkspaceBarMenuItem] = [
            .separator,
            .action("Edit Bar…", .editBar(.widgets, nil), icon: "menubar.rectangle"),
            .action("Try a Style…", .editBar(.styles, nil), icon: "paintpalette"),
            .separator
        ]
        let settings = WorkspaceBarMenuItem.action("Bar Settings…", .openBarWidgetSettings, icon: "gearshape")
        XCTAssertEqual(WorkspaceBarManager.widgetMenuItems(
            for: "omniwm", layout: layout, vertical: false, permissions: true
        ), [
            .action("Edit OmniWM…", .editBar(.widget("omniwm"), nil), icon: "slider.horizontal.3"),
            .action(
                "Add Widget Before OmniWM…", .editBar(.widgets, BarPlace(lane: .leading, index: 0)), icon: "plus"
            ),
            .submenu("Move OmniWM", [
                .action("Left", .editShellWidget("omniwm", .earlier), isEnabled: false),
                .action("Right", .editShellWidget("omniwm", .later)),
                .separator,
                .action("To Center", .editShellWidget("omniwm", .lane(.center))),
                .action("To Right", .editShellWidget("omniwm", .lane(.trailing)))
            ], icon: "arrow.left.and.right"),
            .action("Remove from Bar", .editShellWidget("omniwm", .remove), icon: "minus.circle")
        ] + bar + [.action("Permissions…", .openNetworkPermissions("omniwm"), icon: "network"), settings])
        XCTAssertEqual(WorkspaceBarManager.widgetMenuItems(
            for: "clock", layout: layout, vertical: true, permissions: false
        ), [
            .action("Edit Clock…", .editBar(.widget("clock"), nil), icon: "slider.horizontal.3"),
            .action(
                "Add Widget Before Clock…", .editBar(.widgets, BarPlace(lane: .trailing, index: 0)), icon: "plus"
            ),
            .submenu("Move Clock", [
                .action("Up", .editShellWidget("clock", .earlier), isEnabled: false),
                .action("Down", .editShellWidget("clock", .later), isEnabled: false),
                .separator,
                .action("To Top", .editShellWidget("clock", .lane(.leading))),
                .action("To Center", .editShellWidget("clock", .lane(.center)))
            ], icon: "arrow.up.and.down"),
            .action("Remove from Bar", .editShellWidget("clock", .remove), icon: "minus.circle")
        ] + bar + [settings])
    }
}
