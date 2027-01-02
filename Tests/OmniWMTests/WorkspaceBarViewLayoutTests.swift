// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMShellCore
import SwiftUI
import XCTest

private struct NarrowWidthLayout: Layout {
    let width: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        subviews.first?.sizeThatFits(
            ProposedViewSize(width: width, height: proposal.height)
        ) ?? .zero
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        subviews.first?.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: width, height: bounds.height)
        )
    }
}

@MainActor
final class WorkspaceBarViewLayoutTests: XCTestCase {
    private func item(
        _ id: String,
        name: String = "App",
        count: Int = 1,
        hidden: Int = 0,
        minimized: Set<Int> = [],
        focused: Bool = false,
        floating: Bool = false,
        titles: [String]? = nil
    ) -> ShellBarItem {
        let windows = (0 ..< count).map { index in
            ShellBarWindow(
                id: "\(id)_\(index)",
                title: titles?[index] ?? "Window \(index + 1)",
                focused: focused && index == 0,
                hidden: index < hidden,
                minimized: minimized.contains(index)
            )
        }
        return ShellBarItem(
            id: id, bundle: "com.example.app", name: name, focused: focused, count: count, hidden: hidden,
            minimized: minimized.count, floating: floating, windows: windows
        )
    }

    private func bar(
        _ workspaces: [ShellBarWorkspace] = [],
        scratchpads: [ShellBarScratchpad] = [],
        style: (inout ShellBarStyle) -> Void = { _ in }
    ) -> ShellBarData {
        var data = ShellBarData()
        style(&data.style)
        data.workspaces = workspaces
        data.scratchpads = scratchpads
        return data
    }

    private func icons(_ widget: ShellRenderedWidget) -> [TreeNode] {
        widget.tree().filter { $0.kind == .image }
    }

    private func symbols(_ widget: ShellRenderedWidget) -> [String] {
        widget.tree().filter { $0.kind == .symbol }.map { widget.text.string($0.content.text) }
    }

    private func role(_ color: OmniWMShellCore.Color) -> ShellRole? {
        color.role == 0 ? nil : ShellRole(rawValue: Int(color.role & 0xFF) - 1)
    }

    func testConfiguredAndDefaultInactiveIconOpacity() throws {
        let widget = try ShellRenderedWidget("workspaces")
        let workspaces = [
            ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [item("a", focused: true), item("b")]),
            ShellBarWorkspace(id: "2", name: "2", focused: false, windows: [item("c")])
        ]
        widget.render(bar(workspaces))
        XCTAssertEqual(icons(widget).map(\.paint.opacity), [1, 0.4, 0.5])
        widget.render(bar(workspaces) { $0.inactive = 0.27 })
        XCTAssertEqual(icons(widget).map(\.paint.opacity), [1, 0.27, 0.27])
    }

    func testHidingInactiveIconsKeepsTheActiveWorkspaceAndReclaimsTheirWidth() throws {
        let widget = try ShellRenderedWidget("workspaces")
        let active = ShellBarWorkspace(
            id: "1", name: "1", focused: true, windows: [item("a", focused: true), item("b")]
        )
        let inactiveWindows = [item("c"), item("d", count: 3), item("e", floating: true)]
        func render(_ windows: [ShellBarItem], hides: Bool, labels: Bool) -> CGSize {
            widget.set("settings") {
                $0.map(1)
                $0.key("hideInactiveIcons")
                $0.bool(hides)
            }
            let inactive = ShellBarWorkspace(id: "2", name: "2", focused: false, windows: windows)
            widget.render(bar([active, inactive]) { $0.labels = labels })
            return widget.surface.size
        }

        for labels in [true, false] {
            let shown = render(inactiveWindows, hides: false, labels: labels)
            XCTAssertEqual(icons(widget).count, active.windows.count + inactiveWindows.count, "\(labels)")
            let empty = render([], hides: false, labels: labels)
            let hidden = render(inactiveWindows, hides: true, labels: labels)
            XCTAssertEqual(icons(widget).count, active.windows.count, "\(labels)")
            XCTAssertEqual(hidden, empty, "\(labels)")
            XCTAssertLessThan(hidden.width, shown.width, "\(labels)")
            let tree = widget.tree()
            XCTAssertTrue(
                tree.contains { $0.kind == .label && widget.text.string($0.content.text) == "2" }, "\(labels)"
            )
            XCTAssertTrue(
                tree.contains { $0.content.drop && widget.text.string($0.content.target) == "workspace 2" }, "\(labels)"
            )
        }
    }

    func testCompactScratchpadsTruncateTheirNameToTheNativeWidth() throws {
        let widget = try ShellRenderedWidget("scratchpads")
        let scratchpad = ShellBarScratchpad(
            id: 1, name: "Terminal sessions", focused: false, revealed: false, visible: true,
            windows: [item("a"), item("b")], compact: true
        )
        let labels = { widget.tree().filter { $0.kind == .label }.map { widget.text.string($0.content.text) } }
        widget.render(bar(scratchpads: [scratchpad]))
        let label = try XCTUnwrap(
            widget.tree()
                .first { $0.kind == .label && widget.text.string($0.content.text) == "Terminal sessions" }
        )
        XCTAssertEqual(label.content.maxWidth, Float(WorkspaceBarScratchpadLayout.compactLabelMaximumWidth))
        XCTAssertFalse(labels().contains("T"))
        widget.render(bar(scratchpads: [scratchpad]) { $0.vertical = true })
        XCTAssertTrue(labels().contains("T"))
    }

    func testScratchpadIconCountFollowsTheSettingWithinTheWidthEstimate() throws {
        let widget = try ShellRenderedWidget("scratchpads")
        let scratchpad = ShellBarScratchpad(
            id: 1, name: "Notes", focused: false, revealed: false, visible: true,
            windows: (0 ..< 7).map { item("w\($0)") }
        )
        let estimate = WorkspaceBarScratchpadItem(
            index: 1, label: "Notes",
            windows: (0 ..< 7).map { makeWindowItem(
                appName: "App",
                windowCount: 1,
                hiddenWindowCount: 0,
                tokenOffset: $0
            ) },
            isVisible: true
        )
        for shown in [0, 2, 6] {
            widget.set("settings") {
                $0.map(1)
                $0.key("shownWindows")
                $0.number(Double(shown))
            }
            widget.render(bar(scratchpads: [scratchpad]) { $0.height = 24 })
            XCTAssertEqual(icons(widget).count, shown)
            XCTAssertTrue(widget.tree().contains { widget.text.string($0.content.text) == "+\(7 - shown)" }, "\(shown)")
            XCTAssertLessThanOrEqual(
                widget.surface.size.width,
                WorkspaceBarScratchpadLayout.estimatedWidth(of: [estimate], barHeight: 24, icons: shown),
                "\(shown)"
            )
        }
    }

    func testScratchpadIconOpacityDefaultsOverridesAndFocus() throws {
        let widget = try ShellRenderedWidget("scratchpads")
        let scratchpad = ShellBarScratchpad(
            id: 1, name: "Notes", focused: false, revealed: false, visible: true,
            windows: [item("a"), item("b", focused: true)]
        )
        widget.render(bar(scratchpads: [scratchpad]))
        XCTAssertEqual(icons(widget).map(\.paint.opacity), [0.82, 1])
        widget.render(bar(scratchpads: [scratchpad]) { $0.inactive = 0.31 })
        XCTAssertEqual(icons(widget).map(\.paint.opacity), [0.31, 1])
    }

    func testConfiguredInactiveOpacityPreservesHiddenAppStatus() throws {
        let widget = try ShellRenderedWidget("workspaces")
        widget.render(bar([ShellBarWorkspace(id: "1", name: "1", focused: false, windows: [
            item("mail", name: "Mail", count: 2, hidden: 2, floating: true)
        ])]) { $0.inactive = 0.2 })
        let icon = try XCTUnwrap(icons(widget).first)
        XCTAssertEqual(icon.paint.opacity, 0.9)
        XCTAssertEqual(role(icon.content.color), .error)
        XCTAssertTrue(symbols(widget).contains("eye.slash.fill"))
    }

    func testFocusedScratchpadRendersAnAccentOutlineOnlyWithAccents() throws {
        let widget = try ShellRenderedWidget("scratchpads")
        for compact in [false, true] {
            let scratchpad = ShellBarScratchpad(
                id: 1, name: "Notes", focused: true, revealed: false, visible: true,
                windows: [item("a", focused: true)], compact: compact
            )
            for accents in [false, true] {
                widget.render(bar(scratchpads: [scratchpad]) {
                    $0.accents = accents
                    $0.backgrounds = false
                })
                let pill = try XCTUnwrap(
                    widget.tree()
                        .first { widget.text.string($0.content.target) == "scratchpad 1" }
                )
                XCTAssertEqual(role(pill.paint.stroke) == .accent, accents, "compact \(compact)")
            }
        }
    }

    func testSnapshotCopiesKeepTheBackgroundAndSolidBlackPrecedence() {
        let projection = WorkspaceBarProjection(
            items: [WorkspaceBarItem(
                id: WorkspaceDescriptor.ID(), name: "One", rawName: "1", isFocused: true,
                tiledWindows: [], floatingWindows: []
            )],
            scratchpads: [WorkspaceBarScratchpadItem(index: 1, label: "Terminal", windows: [], isVisible: true)]
        )
        let originalWidgets = [WorkspaceBarShellWidget(
            id: "old", size: CGSize(width: 60, height: 20), lane: .leading
        )]
        let replacementWidgets = [WorkspaceBarShellWidget(
            id: "new", size: CGSize(width: 120, height: 21), lane: .trailing
        )]
        let snapshot = WorkspaceBarSnapshot(
            projection: projection, showLabels: true, backgroundOpacity: 0.6,
            transparentBackground: true, solidBlackBackground: true,
            barHeight: 37, orientation: .vertical, secureInputActive: true,
            barFill: ShellThemeColor("background", theme: .native),
            barBorder: ShellThemeColor("border", theme: .native),
            barShader: ShellBarShader(source: "matrix-rain.metal"), shellWidgets: originalWidgets
        )
        let copy = snapshot.replacingShellWidgets(replacementWidgets)
        let expected = WorkspaceBarSnapshot(
            projection: projection, showLabels: true, backgroundOpacity: 0.6,
            transparentBackground: true, solidBlackBackground: true,
            barHeight: 37, orientation: .vertical, secureInputActive: true,
            barFill: ShellThemeColor("background", theme: .native),
            barBorder: ShellThemeColor("border", theme: .native),
            barShader: ShellBarShader(source: "matrix-rain.metal"), shellWidgets: replacementWidgets
        )
        XCTAssertEqual(copy, expected)
        XCTAssertEqual(snapshot.shellWidgets, originalWidgets)
        XCTAssertEqual(copy.backgroundStyle, .solidBlack)
    }

    func testWindowIconsDistinguishAppHiddenAndPartiallyHiddenGroups() throws {
        let widget = try ShellRenderedWidget("workspaces")
        let mail = item("mail", name: "Mail", hidden: 1, focused: true)
        let browser = item("web", name: "Browser", count: 3, hidden: 1, floating: true)
        widget.render(bar([ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [mail, browser])]))
        let icons = icons(widget)
        XCTAssertEqual(icons.map(\.paint.opacity), [0.9, 0.4])
        XCTAssertEqual(icons.map { role($0.content.color) }, [.error, nil])
        XCTAssertEqual(symbols(widget).filter { $0.hasPrefix("eye.slash") }, ["eye.slash.fill", "eye.slash"])
        let helps = widget.tree().map { widget.text.string($0.content.help) }
        XCTAssertTrue(helps.contains("\(mail.name) window"))
        XCTAssertTrue(helps.contains("\(browser.name), \(browser.count) floating windows"))
    }

    func testVisibleWindowsFocusDirectlyAndHiddenGroupsShowTheFullIndicator() throws {
        let widget = try ShellRenderedWidget("workspaces")
        widget.render(bar([ShellBarWorkspace(id: "2", name: "2", focused: false, windows: [
            item("notes", name: "Notes"),
            item("term", name: "Terminal", count: 2, hidden: 2)
        ])]))
        let first = try XCTUnwrap(icons(widget).first)
        XCTAssertEqual(first.paint.opacity, 0.5)
        XCTAssertNil(role(first.content.color))
        XCTAssertEqual(symbols(widget).filter { $0.hasPrefix("eye.slash") }, ["eye.slash.fill"])
        let actions = widget.tree().filter { $0.content.action != 0 }.map { widget.text.string($0.content.action) }
        XCTAssertTrue(actions.contains("window focus notes"))
        XCTAssertFalse(actions.contains("window focus term"))
    }

    func testWindowListRowsDescribeTheRevealAction() throws {
        let widget = try ShellRenderedWidget("workspaces")
        let compose = "Compose"
        let inbox = "Inbox"
        let draft = "Draft"
        let sent = "Sent"
        widget.render(bar([ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [
            item(
                "mail",
                name: "Mail",
                count: 4,
                hidden: 2,
                minimized: [1, 2],
                focused: true,
                titles: [compose, inbox, draft, sent]
            )
        ])]))
        XCTAssertTrue(symbols(widget).contains("arrow.down"))
        XCTAssertTrue(widget.tree().contains { widget.text.string($0.content.help) == "Mail, 4 windows, 2 minimized" })
        let group = try XCTUnwrap(widget.tree().first { widget.text.string($0.content.target) == "window mail" })
        widget.invoke(group.content.action)
        let rows = widget.renderPopout().filter { widget.text.string($0.content.action).hasPrefix("window focus") }
            .map { widget.text.string($0.content.help) }
        XCTAssertEqual(rows, [
            "Unhide and focus \(compose)", "Unhide, restore and focus \(inbox)", "Restore and focus \(draft)",
            "Focus \(sent)"
        ])
    }

    func testIconBadgesStayInsideTheWorkspaceOutlineAtEveryBarHeight() throws {
        for height in [24.0, 28, 32, 40] {
            let widget = try ShellRenderedWidget("workspaces")
            widget.render(bar([ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [
                item("mail", name: "Mail", count: 2, minimized: [1], focused: true)
            ])]) { $0.height = height })
            let tree = widget.tree()
            func index(_ matches: (TreeNode) -> Bool) throws -> Int {
                try XCTUnwrap(tree.firstIndex(where: matches), "height \(height)")
            }
            func parent(of child: Int) throws -> TreeNode {
                try XCTUnwrap(tree.prefix(child).last { Int($0.subtreeEnd) > child }, "height \(height)")
            }
            let pill = tree[try index { widget.text.string($0.content.target) == "workspace 1" }]
            let slot = tree[try index { widget.text.string($0.content.target) == "window mail" }]
            let arrow = try parent(of: index { widget.text.string($0.content.text) == "arrow.down" })
            let count = try parent(of: index { widget.text.string($0.content.text) == "2" })
            let room = pill.layout.height / 2 - pill.paint.strokeWidth
            let (countBottom, arrowTop) = (
                count.layout.dy + count.layout.height, slot.layout.height + arrow.layout.dy - arrow.layout.height
            )
            XCTAssertTrue(arrowTop >= countBottom || arrow.layout.dx == -count.layout.dx, "height \(height)")
            XCTAssertLessThanOrEqual(
                (slot.layout.height / 2 + arrow.layout.dy) * slot.paint.scale,
                room,
                "height \(height)"
            )
            XCTAssertLessThanOrEqual(
                (slot.layout.height / 2 - count.layout.dy) * slot.paint.scale,
                room,
                "height \(height)"
            )
        }
    }

    func testTheMinimizedArrowNeverSharesACornerWithTheWindowCount() throws {
        let shell = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkspaceBarBadges-\(UUID().uuidString)", isDirectory: true)
        XCTAssertEqual(try ShellStyleFixture.prepare(into: shell), [])
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: shell)) }
        for style in [ShellDefaults.profile] + (try ShellStyleFixture.names()) {
            var problems: [String] = []
            let config = try XCTUnwrap(ShellConfig.load(profile: style, shellDirectory: shell, problems: &problems))
            let widget = try ShellRenderedWidget(source: ShellWidgetSourceLoader.build(.init(
                name: "workspaces", shellDirectory: shell,
                sourceURL: XCTUnwrap(config.widget("workspaces") ?? ShellConfig.bundledWidget("workspaces")),
                directories: config.directories, profile: config.profile
            )))
            widget.render(bar([ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [
                item("mail", name: "Mail", count: 2, minimized: [1], focused: true)
            ])]))
            let tree = widget.tree()
            func corner(of text: String) throws -> UInt8 {
                let label = try XCTUnwrap(
                    tree.firstIndex { widget.text.string($0.content.text) == text },
                    "\(style) \(text)"
                )
                return try XCTUnwrap(tree.prefix(label).last { Int($0.subtreeEnd) > label }, style).layout.align
            }
            XCTAssertNotEqual(try corner(of: "arrow.down"), try corner(of: "2"), style)
        }
    }

    func testThePickerWrapsFullTitlesScrollsToItsLastRowAndClosesWithItsGroup() throws {
        let widget = try ShellRenderedWidget("workspaces")
        let titles = (1 ... 20).map { "Window \($0) with a title long enough to need a second line" }
        let group = { (count: Int, style: @escaping (inout ShellBarStyle) -> Void) in
            self.bar([ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [
                self.item("web", name: "Browser", count: count, focused: true, titles: titles)
            ])], style: style)
        }
        widget.render(group(20) { _ in })
        let icon = try XCTUnwrap(widget.tree().first { widget.text.string($0.content.target) == "window web" })
        widget.invoke(icon.content.action)
        widget.layoutPopout()
        let rows = widget.renderPopout().filter { titles.contains(widget.text.string($0.content.text)) }
        XCTAssertEqual(rows.count, 20)
        XCTAssertTrue(rows.allSatisfy { $0.content.lines == 255 && $0.content.maxWidth >= 240 })
        XCTAssertEqual(
            rows.map { role($0.content.color) },
            [.foreground] + Array(repeating: .secondaryForeground, count: 19)
        )

        let natural = widget.surface.naturalSize
        widget.surface.setRootLimit(CGSize(width: natural.width, height: 200))
        XCTAssertEqual(widget.surface.size.height, 200)
        XCTAssertTrue(widget.surface.scroll(
            at: CGPoint(x: 50, y: 150),
            event: ShellEvent(button: .none),
            content: CGPoint(x: 0, y: 100_000)
        ))
        widget.surface.press(at: CGPoint(x: 50, y: 180))
        widget.surface.release(at: CGPoint(x: 50, y: 180))
        XCTAssertEqual(widget.clicks.last?.action, "window focus web_19")

        widget.render(group(20) { $0.textColor = "#FF0000" })
        XCTAssertTrue(
            widget.renderPopout().filter { titles.contains(widget.text.string($0.content.text)) }
                .allSatisfy { role($0.content.color) == .foreground }
        )
        widget.render(group(1) { _ in })
        XCTAssertTrue(widget.renderPopout().isEmpty || widget.renderPopout().allSatisfy { $0.content.text == 0 })
    }

    func testSystemStatsFitsAndScrollsInsideASmallSidePopupArea() throws {
        let widget = try ShellRenderedWidget("system-stats")
        widget.set("system") { writer in
            ShellSystemData(
                memoryUsed: 8 << 30,
                memoryTotal: 16 << 30,
                pressure: .normal,
                diskUsed: 400_000_000_000,
                diskTotal: 1_000_000_000_000,
                uptime: 3600,
                host: SystemStatsHostInfo(
                    chip: "Test chip",
                    modelIdentifier: "Test model",
                    osVersion: "Test OS",
                    hostname: "Test host"
                ),
                displays: [ShellSystemDisplay(width: 380, height: 180, refresh: 60)]
            ).write(into: &writer)
        }
        widget.set("cpu") { $0.number(25) }
        widget.layoutPopout()
        let natural = widget.surface.naturalSize
        let visible = CGRect(x: -800, y: -500, width: 380, height: 180)
        for position in [WorkspaceBarPosition.left, .right] {
            let bar = CGRect(
                x: position == .left ? visible.minX : visible.maxX - 48,
                y: visible.minY, width: 48, height: visible.height
            )
            let anchor = ShellAnchor(
                frame: CGRect(x: bar.minX + 4, y: bar.midY - 11, width: 40, height: 22),
                level: .statusBar,
                container: bar
            )
            let attachment = ShellPopout.attachment(anchor: anchor, edge: position.popupEdge, screen: visible)
            let fitted = ShellPopout.fitted(natural, attachment: attachment, visibleFrame: visible)
            let frame = attachment.frame(size: fitted, visibleFrame: visible)
            XCTAssertTrue(visible.contains(frame))
            XCTAssertFalse(frame.intersects(bar))
            XCTAssertLessThan(fitted.height, natural.height)

            widget.surface.setRootLimit(fitted)
            XCTAssertEqual(widget.surface.size, fitted)
            XCTAssertTrue(widget.surface.scroll(
                at: CGPoint(x: 20, y: 20),
                event: ShellEvent(button: .none),
                content: CGPoint(x: 0, y: 10_000)
            ))
            ShellLayerScene.engineQueue.sync {}
            let scrolled = try XCTUnwrap(widget.layers().first { $0.bounds.origin.y > 0 })
            let bottom = try XCTUnwrap(scrolled.sublayers?.map(\.frame.maxY).max())
            XCTAssertEqual(scrolled.bounds.origin.y, bottom + 16 - fitted.height)
            widget.surface.setRootLimit(nil)
            XCTAssertTrue(widget.surface.scroll(
                at: CGPoint(x: 20, y: 20),
                event: ShellEvent(button: .none),
                content: CGPoint(x: 0, y: -10_000)
            ))
            XCTAssertEqual(widget.surface.size, natural)
        }
    }

    func testFocusedItemsKeepTheirScaleWhileHovered() throws {
        let workspaces = try ShellRenderedWidget("workspaces")
        workspaces.render(bar([ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [
            item("mail", name: "Mail", focused: true),
            item("web", name: "Browser")
        ])]))
        let scales = { (target: String) -> (Float, Float)? in
            workspaces.tree().first { workspaces.text.string($0.content.target) == target }
                .map { ($0.paint.scale, $0.content.hoverScale) }
        }
        XCTAssertEqual(scales("window mail")?.0, 1.1)
        XCTAssertEqual(scales("window mail")?.1, 1.1)
        XCTAssertEqual(scales("window web")?.0, 1)
        XCTAssertEqual(scales("window web")?.1, 1.05)

        let scratchpads = try ShellRenderedWidget("scratchpads")
        scratchpads.render(bar(scratchpads: [
            ShellBarScratchpad(id: 1, name: "Notes", focused: true, revealed: true, visible: true, windows: []),
            ShellBarScratchpad(id: 2, name: "Mail", focused: false, revealed: false, visible: false, windows: [])
        ]))
        let hover = { (target: String) in
            scratchpads.tree().first { scratchpads.text.string($0.content.target) == target }?.content.hoverScale
        }
        XCTAssertEqual(hover("scratchpad 1"), 1.04)
        XCTAssertEqual(hover("scratchpad 2"), 1.03)
    }

    func testRenameAnchorsOnTheWorkspaceLabelWhenOneIsShown() throws {
        let widget = try ShellRenderedWidget("workspaces")
        var events: [ShellMenuEvent] = []
        widget.surface.onMenu = { events.append($0) }
        for labels in [true, false] {
            widget.render(bar([ShellBarWorkspace(id: "1", name: "Mail", focused: true, windows: [
                item("mail", name: "Mail", focused: true)
            ])]) { $0.labels = labels })
            XCTAssertTrue(widget.surface.openMenu(at: CGPoint(x: 8, y: 10)))
        }
        XCTAssertEqual(events.count, 2)
        let label = try XCTUnwrap(events.first?.label)
        XCTAssertLessThan(label.width, try XCTUnwrap(events.first?.anchor.frame.width))
        XCTAssertNil(events.last?.label)
    }

    func testScratchpadSizesKeepTheirFractionsAtCustomBarHeights() throws {
        let widget = try ShellRenderedWidget("scratchpads")
        let sizes = { (height: CGFloat) -> (text: Float, symbol: Float) in
            widget.render(self.bar(scratchpads: [
                ShellBarScratchpad(id: 1, name: "Notes", focused: false, revealed: false, visible: true, windows: [])
            ]) { $0.height = height })
            let nodes = widget.tree()
            let label = nodes.first { $0.kind == .label && widget.text.string($0.content.text) == "Notes" }
            let tray = nodes.first { $0.kind == .symbol && widget.text.string($0.content.text) == "tray.fill" }
            return (
                Float(CTFontGetSize(ShellTextStyle.font(for: label?.content.style ?? 0))),
                ShellTextStyle.symbolSize(for: tray?.content.style ?? 0)
            )
        }
        let custom = sizes(28)
        XCTAssertEqual(custom.text, 11.38)
        XCTAssertEqual(custom.symbol, 10.08)
        let standard = sizes(24)
        XCTAssertEqual(standard.text, 9.75)
        XCTAssertEqual(standard.symbol, 10)
    }

    func testHiddenIndicatorsKeepTheWorkspacesWidth() throws {
        let widget = try ShellRenderedWidget("workspaces")
        let sizes = [0, 1, 3].map { hidden in
            widget.render(bar([ShellBarWorkspace(id: "1", name: "1", focused: true, windows: [
                item("web", name: "Browser", count: 3, hidden: hidden)
            ])]))
            return widget.surface.size
        }
        XCTAssertEqual(sizes[1], sizes[0])
        XCTAssertEqual(sizes[2], sizes[0])
    }

    func testShellSlotsKeepTheirWidthUnderANarrowProposal() {
        var cases = [CGFloat(60), 120, 240].map { width in
            (WorkspaceBarSnapshot(
                projection: WorkspaceBarProjection(items: [], scratchpads: []),
                backgroundOpacity: 0.6, barHeight: 24,
                shellWidgets: [WorkspaceBarShellWidget(
                    id: "workspaces", size: CGSize(width: width, height: 20), lane: .leading
                )]
            ), width + 8)
        }
        cases.append((WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(
                items: [WorkspaceBarItem(
                    id: WorkspaceDescriptor.ID(), name: "1", rawName: "1", isFocused: true,
                    tiledWindows: [], floatingWindows: []
                )],
                scratchpads: [WorkspaceBarScratchpadItem(index: 1, label: nil, windows: [], isVisible: true)]
            ),
            backgroundOpacity: 1, barHeight: 24, shellWidgets: []
        ), 8))
        for (snapshot, expectedWidth) in cases {
            let narrow = NSHostingView(rootView: NarrowWidthLayout(width: 40) {
                WorkspaceBarView(
                    model: WorkspaceBarModel(snapshot: snapshot),
                    motionPolicy: MotionPolicy(animationsEnabled: false)
                )
            })
            narrow.layoutSubtreeIfNeeded()
            XCTAssertEqual(WorkspaceBarContent(snapshot, scale: 1).length(of: .all), expectedWidth)
            XCTAssertEqual(narrow.fittingSize.width, expectedWidth)
            XCTAssertEqual(narrow.fittingSize.height, 24)
        }
    }

    func testTheSummedLengthIsTheLengthOfTheDrawnBar() {
        let failures = ["one", "two"].map {
            ShellWidgetFailure(widget: $0, message: "Broken", source: URL(fileURLWithPath: "/"))
        }
        var widgets: [WorkspaceBarShellWidget] = []
        for slice in WorkspaceBarIslandSlice.allCases {
            for (index, lane) in ShellLane.allCases.enumerated() {
                let name = "\(slice)-\(lane)"
                let size = CGSize(width: 40.25 + CGFloat(index), height: 18.5)
                if lane == .trailing {
                    widgets.append(.init(
                        id: ShellFailureBadge.slot, size: ShellFailureBadge.size, lane: lane, island: slice
                    ))
                }
                widgets += ["", "-second"].map { .init(id: name + $0, size: size, lane: lane, island: slice) }
            }
        }
        for count in 0 ... widgets.count {
            for (solidBlack, listed) in [(false, 1), (true, failures.count)] {
                var snapshot = WorkspaceBarSnapshot(
                    projection: WorkspaceBarProjection(items: [], scratchpads: []), backgroundOpacity: 1,
                    solidBlackBackground: solidBlack, barHeight: 24, shellWidgets: Array(widgets.prefix(count))
                )
                snapshot.shellFailures = Array(failures.prefix(listed))
                let model = WorkspaceBarModel(snapshot: snapshot)
                for slice in WorkspaceBarIslandSlice.allCases {
                    let drawn = NSHostingView(rootView: WorkspaceBarView(
                        model: model, slice: slice, motionPolicy: MotionPolicy(animationsEnabled: false)
                    ).fixedSize(horizontal: true, vertical: false))
                    XCTAssertEqual(model.content.length(of: slice), drawn.fittingSize.width, "\(count) \(slice)")
                }
            }
        }
    }

    func testTheSummedLengthOfAVerticalBarEndsBelowItsLastSlot() throws {
        var snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []), backgroundOpacity: 1, barHeight: 32,
            orientation: .vertical,
            shellWidgets: [
                .init(id: "menu", size: CGSize(width: 28, height: 20), lane: .leading),
                .init(id: ShellFailureBadge.slot, size: ShellFailureBadge.size, lane: .trailing),
                .init(id: "clock", size: CGSize(width: 28, height: 44), lane: .trailing)
            ]
        )
        snapshot.shellFailures = [
            ShellWidgetFailure(widget: "one", message: "Broken", source: URL(fileURLWithPath: "/"))
        ]
        let model = WorkspaceBarModel(snapshot: snapshot)
        let host = NSHostingView(rootView: WorkspaceBarView(
            model: model, motionPolicy: MotionPolicy(animationsEnabled: false)
        ))
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 32, height: 400)
        host.layoutSubtreeIfNeeded()
        func clips(in view: NSView) -> [ShellWidgetClipView] {
            view.subviews.flatMap { child in (child as? ShellWidgetClipView).map { [$0] } ?? clips(in: child) }
        }
        let frames = clips(in: host).map { host.convert($0.bounds, from: $0) }
        XCTAssertEqual(frames.count, 2)
        let slots = try XCTUnwrap(frames.dropFirst().reduce(frames.first) { $0?.union($1) })
        XCTAssertEqual(model.content.length(of: .all), slots.height + 2 * WorkspaceBarZoneLayout.edgeInset)
    }

    func testLongRevealedScratchpadFallsBackToAllCompactWithinSplitSegment() throws {
        let scratchpads = (1 ... 10).map { index in
            WorkspaceBarScratchpadItem(
                index: index,
                label: index == 1 ? String(repeating: "Long revealed scratchpad ", count: 20) : nil,
                windows: (0 ..< 5).map {
                    makeWindowItem(
                        appName: "App \($0)",
                        windowCount: 1,
                        hiddenWindowCount: 0,
                        tokenOffset: index * 100 + $0
                    )
                },
                isVisible: false,
                isRevealed: index == 1
            )
        }
        let result = try splitCompaction(scratchpads)
        XCTAssertEqual(result.compacted, Set(1 ... 10))
        XCTAssertLessThanOrEqual(result.compact.rendered, result.availableWidth)
    }

    func testDefaultScratchpadsCompactBeforeSplitPanelClips() throws {
        let scratchpads = (1 ... 10).map { index in
            WorkspaceBarScratchpadItem(
                index: index,
                label: nil,
                windows: [makeWindowItem(appName: "App", windowCount: 1, hiddenWindowCount: 0, tokenOffset: index)],
                isVisible: false
            )
        }
        let result = try splitCompaction(scratchpads)
        XCTAssertGreaterThan(result.expanded.estimated, result.availableWidth)
        XCTAssertLessThanOrEqual(result.expanded.rendered, result.expanded.estimated)
        XCTAssertEqual(result.compacted, Set(1 ... 10))
        XCTAssertLessThanOrEqual(result.compact.rendered, result.availableWidth)
    }

    func testMixedScratchpadsCompactBeforeFractionalRoundingClips() throws {
        let label = "A practical scratchpad label for notes and terminal work. A practica"
        let scratchpads = (1 ... 8).map { index in
            WorkspaceBarScratchpadItem(
                index: index,
                label: index == 1 ? label : nil,
                windows: [makeWindowItem(appName: "App", windowCount: 1, hiddenWindowCount: 0, tokenOffset: index)],
                isVisible: false,
                isRevealed: index == 1
            )
        }
        let result = try splitCompaction(scratchpads)
        XCTAssertGreaterThan(result.mixed.estimated, result.availableWidth)
        XCTAssertLessThanOrEqual(result.mixed.rendered, result.mixed.estimated)
        XCTAssertEqual(result.compacted, Set(1 ... 8))
        XCTAssertLessThanOrEqual(result.compact.rendered, result.availableWidth)
    }

    func testVerticalWidgetsStackWithinTheBarThickness() throws {
        let workspaces = try ShellRenderedWidget("workspaces")
        let scratchpads = try ShellRenderedWidget("scratchpads")
        let data = bar(
            [ShellBarWorkspace(id: "1", name: "Long workspace label", focused: true, windows: [
                item("a"), item("b"), item("c", floating: true), item("d", floating: true)
            ])],
            scratchpads: [ShellBarScratchpad(
                id: 1, name: "Long scratchpad label", focused: false, revealed: false, visible: true,
                windows: [item("a"), item("b"), item("c"), item("d")]
            )]
        ) {
            $0.height = 32
            $0.vertical = true
        }
        workspaces.render(data)
        scratchpads.render(data)
        XCTAssertLessThanOrEqual(workspaces.surface.size.width, 28)
        XCTAssertGreaterThan(workspaces.surface.size.height, 100)
        XCTAssertLessThanOrEqual(scratchpads.surface.size.width, 28)
        XCTAssertGreaterThan(scratchpads.surface.size.height, 32)
    }

    private func makeWindowItem(
        appName: String,
        windowCount: Int,
        hiddenWindowCount: Int,
        isFocused: Bool = false,
        tokenOffset: Int = 0
    ) -> WorkspaceBarWindowItem {
        let infos = (0 ..< windowCount).map { index in
            let token = WindowToken(
                pid: 42 + Int32(tokenOffset + index),
                windowId: tokenOffset + index + 1
            )
            return WorkspaceBarWindowInfo(
                id: token,
                handle: WindowHandle(id: token),
                windowId: token.windowId,
                title: "Window \(index + 1)",
                isFocused: isFocused && index == 0,
                isAppHidden: index < hiddenWindowCount
            )
        }
        let first = infos[0]
        return WorkspaceBarWindowItem(
            id: first.id,
            handle: first.handle,
            windowId: first.windowId,
            appName: appName,
            bundleId: nil,
            icon: nil,
            isFocused: isFocused,
            windowCount: windowCount,
            hiddenWindowCount: hiddenWindowCount,
            allWindows: infos
        )
    }

    private func splitMonitor() -> Monitor {
        Monitor(
            id: Monitor.ID(displayId: 7_001),
            displayId: 7_001,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
            hasNotch: true,
            notchRange: 656 ... 856,
            name: "Test"
        )
    }

    private func splitBarSettings() -> ResolvedBarSettings {
        ResolvedBarSettings(
            enabled: true,
            showLabels: true,
            showFloatingWindows: false,
            deduplicateAppIcons: false,
            hideEmptyWorkspaces: false,
            excludedBundleIDs: [],
            reserveLayoutSpace: false,
            notchMode: .splitActiveLeft,
            notchActiveZoneWidth: 180,
            systemStatsButton: false,
            position: .overlappingMenuBar,
            windowLevel: .popup,
            height: 24,
            backgroundOpacity: 0.1,
            inactiveIconOpacity: nil,
            transparentBackground: false,
            solidBlackBackground: false,
            showItemBackgrounds: true,
            showAccentHighlights: true,
            xOffset: 0,
            yOffset: 0,
            accentColor: nil,
            textColor: nil
        )
    }

    private func splitCompaction(
        _ scratchpads: [WorkspaceBarScratchpadItem]
    ) throws -> (
        compacted: Set<Int>,
        availableWidth: CGFloat,
        expanded: (estimated: CGFloat, rendered: CGFloat),
        mixed: (estimated: CGFloat, rendered: CGFloat),
        compact: (estimated: CGFloat, rendered: CGFloat)
    ) {
        let monitor = splitMonitor()
        let resolved = splitBarSettings()
        let availableWidth = WorkspaceBarInstance.scratchpadWidth(
            on: .secondary,
            geometry: WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true),
            monitor: monitor,
            resolved: resolved
        )
        let compacted = WorkspaceBarManager.compactScratchpads(
            WorkspaceBarSnapshot(
                projection: WorkspaceBarProjection(items: [], scratchpads: scratchpads),
                backgroundOpacity: 0.6,
                barHeight: 24
            ),
            beside: [],
            availableWidth: availableWidth,
            icons: 3
        )
        let widget = try ShellRenderedWidget("scratchpads")
        func widths(_ compact: (WorkspaceBarScratchpadItem) -> Bool) -> (estimated: CGFloat, rendered: CGFloat) {
            let presented = scratchpads.map { $0.presented(as: compact($0) ? .compact : .expanded) }
            widget.render(bar(scratchpads: presented.map { scratchpad in
                ShellBarScratchpad(
                    id: scratchpad.index,
                    name: scratchpad.name,
                    focused: scratchpad.isFocused,
                    revealed: scratchpad.isRevealed,
                    visible: scratchpad.isVisible,
                    windows: scratchpad.windows.map {
                        item("ow_\($0.windowId)", name: $0.appName, count: $0.windowCount, hidden: $0.hiddenWindowCount)
                    },
                    compact: scratchpad.presentation == .compact
                )
            }))
            return (
                8 + WorkspaceBarScratchpadLayout.estimatedWidth(of: presented, barHeight: 24, icons: 3),
                8 + widget.surface.size.width
            )
        }
        return (
            compacted,
            availableWidth,
            widths { _ in false },
            widths { !$0.isRevealed },
            widths { compacted.contains($0.index) }
        )
    }
}
