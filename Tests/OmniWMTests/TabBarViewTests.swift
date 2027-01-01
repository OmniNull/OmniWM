// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class TabBarViewTests: XCTestCase {
    private let midY = TabBarMetrics.height / 2

    func testClickingATabSelectsIt() throws {
        let view = makeView(width: 800, tabs: makeTabs(4))
        var selected: [Int] = []
        view.onSelect = { selected.append($0) }
        let point = CGPoint(x: 450, y: midY)
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: point))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: point))
        XCTAssertEqual(selected, [2])
    }

    func testTheBarItselfTakesTheFirstClick() throws {
        let view = makeView(width: 800, tabs: makeTabs(4))
        let container = NSView(frame: view.frame)
        container.addSubview(view)
        let hit = try XCTUnwrap(container.hitTest(CGPoint(x: 450, y: midY)))
        XCTAssertIdentical(hit, view)
        XCTAssertTrue(hit.acceptsFirstMouse(for: nil))
        XCTAssertNil(view.hitTest(CGPoint(x: 900, y: midY)))
    }

    func testClippedBarKeepsTabsWhereTheWholeBarPutsThem() throws {
        let view = makeView(width: 400, tabs: makeTabs(4))
        view.setBarGeometry(barWidth: 600, clipOrigin: CGPoint(x: 200, y: 0))
        XCTAssertEqual(try XCTUnwrap(view.tabRect(for: 2)).minX, 100)
        XCTAssertEqual(try XCTUnwrap(view.tabRect(for: 2)).width, 150)
        var selected: [Int] = []
        view.onSelect = { selected.append($0) }
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: CGPoint(x: 110, y: midY)))
        XCTAssertEqual(selected, [2])
        XCTAssertEqual(view.dragTarget(at: CGPoint(x: 110, y: midY))?.visualIndex, 2)
    }

    func testHoverCardOnlyForTruncatedTitles() throws {
        let short = makeView(width: 800, tabs: makeTabs(4, title: "Notes"))
        var shortReports: [Int?] = []
        short.onHoverChange = { tab, _ in shortReports.append(tab?.visualIndex) }
        short.mouseMoved(with: try mouseEvent(.mouseMoved, at: CGPoint(x: 450, y: midY)))
        XCTAssertEqual(shortReports, [nil])

        let long = makeView(width: 800, tabs: makeTabs(4, title: String(repeating: "A long window title ", count: 4)))
        XCTAssertTrue(long.barLayout.showsTitles)
        var longReports: [(Int?, CGRect?)] = []
        long.onHoverChange = { tab, rect in longReports.append((tab?.visualIndex, rect)) }
        long.mouseMoved(with: try mouseEvent(.mouseMoved, at: CGPoint(x: 450, y: midY)))
        XCTAssertEqual(longReports.map(\.0), [2])
        XCTAssertEqual(longReports.first?.1, long.tabRect(for: 2))
    }

    func testHoverCardShowsWhenTheBarEdgeCutsOffTheTitle() throws {
        let cases: [(name: String, clipX: CGFloat, width: CGFloat, cursorX: CGFloat, reported: Int?)] = [
            ("cut off at the left", 220, 380, 40, 1),
            ("cut off at the right", 0, 500, 460, 3),
            ("only padding cut off", 160, 440, 40, nil),
            ("whole tab visible", 220, 380, 150, nil)
        ]
        for (name, clipX, width, cursorX, reported) in cases {
            let view = makeView(width: width, tabs: makeTabs(4, title: "Notes"))
            view.setBarGeometry(barWidth: 600, clipOrigin: CGPoint(x: clipX, y: 0))
            var reports: [Int?] = []
            view.onHoverChange = { tab, _ in reports.append(tab?.visualIndex) }
            view.mouseMoved(with: try mouseEvent(.mouseMoved, at: CGPoint(x: cursorX, y: midY)))
            XCTAssertEqual(reports, [reported], name)
        }
    }

    func testHoverCardMeasuresEachTitleInTheFontItIsDrawnWith() throws {
        let title = "Quarterly planning notes and minutes"
        let regular = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
        let medium = (title as NSString).size(
            withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]
        ).width
        XCTAssertGreaterThan(medium - regular, 2)
        let chrome: CGFloat = 10 * 2 + TabBarMetrics.iconSize + 6
        let tabWidth = (regular + medium) / 2 + chrome
        let view = makeView(width: tabWidth * 4, tabs: makeTabs(4, active: 0, title: title))
        var reports: [Int?] = []
        view.onHoverChange = { tab, _ in reports.append(tab?.visualIndex) }
        view.mouseMoved(with: try mouseEvent(.mouseMoved, at: CGPoint(x: tabWidth * 2.5, y: midY)))
        view.mouseMoved(with: try mouseEvent(.mouseMoved, at: CGPoint(x: tabWidth * 0.5, y: midY)))
        XCTAssertEqual(reports, [nil, 0])
    }

    func testAccessibilityListsEveryTabWithLabels() throws {
        let view = makeView(width: 400, tabs: makeTabs(4))
        var selected: [Int] = []
        view.onSelect = { selected.append($0) }
        let children = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(
            children.map { $0.accessibilityLabel() },
            (0 ..< 4).map { "Tab \($0 + 1), Window \($0 + 1), App" }
        )
        XCTAssertEqual(view.accessibilityRole(), .group)
        XCTAssertTrue(children[2].accessibilityPerformPress())
        XCTAssertEqual(selected, [2])
    }

    func testClippedTabsKeepAZeroWidthFrameAtTheNearestBarEdge() throws {
        let view = makeView(width: 300, tabs: makeTabs(4))
        let window = NSWindow(
            contentRect: CGRect(x: 500, y: 300, width: 300, height: TabBarMetrics.height),
            styleMask: .borderless, backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        let screen = window.convertToScreen(view.convert(view.bounds, to: nil))

        view.setBarGeometry(barWidth: 600, clipOrigin: .zero)
        var children = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(
            children[3].accessibilityFrame(),
            CGRect(x: screen.maxX, y: screen.minY, width: 0, height: screen.height)
        )

        view.setBarGeometry(barWidth: 600, clipOrigin: CGPoint(x: 300, y: 0))
        children = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(
            children[0].accessibilityFrame(),
            CGRect(x: screen.minX, y: screen.minY, width: 0, height: screen.height)
        )
    }

    func testIconStaysInsideANarrowTab() throws {
        let iconSize = TabBarMetrics.iconSize
        let narrow = CGRect(x: 100, y: 0, width: iconSize + 9, height: TabBarMetrics.height)
        let icon = try XCTUnwrap(TabBarView.iconRect(in: narrow, contentWidth: iconSize, showsTitle: false))
        XCTAssertEqual(icon.midX, narrow.midX)
        XCTAssertTrue(narrow.contains(icon))
        let tooNarrow = CGRect(x: 100, y: 0, width: iconSize - 1, height: TabBarMetrics.height)
        XCTAssertNil(TabBarView.iconRect(in: tooNarrow, contentWidth: iconSize, showsTitle: false))
    }

    func testRemovingATabClearsTheOldHoverAndCardUntilThePointerMoves() throws {
        let title = String(repeating: "A long window title ", count: 4)
        let tabs = makeTabs(3, title: title)
        let view = makeView(width: TabBarMetrics.minimumTitledTabWidth * CGFloat(tabs.count), tabs: tabs)
        let middle = try XCTUnwrap(view.tabRect(for: 1))
        let point = CGPoint(x: (middle.minX + middle.midX) / 2, y: middle.midY)
        var reports: [Int?] = []
        view.onHoverChange = { tab, _ in reports.append(tab?.visualIndex) }
        view.mouseMoved(with: try mouseEvent(.mouseMoved, at: point))
        XCTAssertEqual(view.hoveredVisualIndex, 1)

        view.update(tabs: Array(tabs.dropLast()), activeVisualIndex: 0, style: .topBar)
        XCTAssertEqual(view.visualIndex(at: point), 0)
        XCTAssertNil(view.hoveredVisualIndex)
        XCTAssertEqual(reports, [1, nil])

        view.mouseMoved(with: try mouseEvent(.mouseMoved, at: point))
        XCTAssertEqual(view.hoveredVisualIndex, 0)
        XCTAssertEqual(reports, [1, nil, 0])
    }

    func testRepeatedUpdateKeepsTheLayoutAndHover() throws {
        let title = String(repeating: "A long window title ", count: 4)
        let tabs = makeTabs(8, title: title)
        let view = makeView(width: 800, tabs: tabs)
        var reports: [Int?] = []
        view.onHoverChange = { tab, _ in reports.append(tab?.visualIndex) }
        let rect = try XCTUnwrap(view.tabRect(for: 2))
        view.mouseMoved(with: try mouseEvent(.mouseMoved, at: CGPoint(x: rect.midX, y: rect.midY)))
        let layout = view.barLayout
        view.tabsView.needsDisplay = false

        view.update(tabs: tabs, activeVisualIndex: 0, style: .topBar)
        view.setBarGeometry(barWidth: view.bounds.width, clipOrigin: .zero)
        view.setBarGeometry(barWidth: view.bounds.width, clipOrigin: .zero)

        XCTAssertEqual(view.barLayout, layout)
        XCTAssertEqual(view.hoveredVisualIndex, 2)
        XCTAssertEqual(reports, [2])
        XCTAssertFalse(view.tabsView.needsDisplay)
    }

    func testTabWithoutAnAppIconDrawsAWindowSymbol() throws {
        for (name, isDark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
            let view = makeView(width: 160, tabs: makeTabs(4))
            view.appearance = NSAppearance(named: name)
            let brightness = try iconBrightness(of: 2, in: view)
            let symbol = try XCTUnwrap(isDark ? brightness.max() : brightness.min(), name.rawValue)
            XCTAssertTrue(isDark ? symbol > 0.5 : symbol < 0.5, "\(name.rawValue)")
        }
    }

    func testBlankDropPlaceholderHasNoIconOrAccessibilityElement() throws {
        var tabs = makeTabs(4)
        let view = makeView(width: 160, tabs: tabs)
        let appearances = [NSAppearance.Name.aqua, .darkAqua]
        for name in appearances {
            view.appearance = NSAppearance(named: name)
            XCTAssertFalse(try iconBrightness(of: 2, in: view).isEmpty, name.rawValue)
        }
        tabs[2] = TabRailTabInfo(visualIndex: 2, token: nil, windowId: nil, appName: nil, title: nil, isActive: false)
        view.update(tabs: tabs, activeVisualIndex: 0, style: .topBar)
        for name in appearances {
            view.appearance = NSAppearance(named: name)
            XCTAssertTrue(try iconBrightness(of: 2, in: view).isEmpty, name.rawValue)
        }

        XCTAssertEqual(view.accessibilityTabElements.map(\.visualIndex), [0, 1, 3])
        let elements = view.accessibilityTabElements
        view.refreshAccessibilityFrames()
        XCTAssertTrue(zip(elements, view.accessibilityTabElements).allSatisfy { $0 === $1 })

        tabs = makeTabs(4)
        view.update(tabs: tabs, activeVisualIndex: 0, style: .topBar)
        XCTAssertEqual(view.accessibilityTabElements.map(\.visualIndex), [0, 1, 2, 3])
    }

    func testWideTabsDrawTheirTitleAndFillTheActiveOne() throws {
        let title = String(repeating: "A long window title ", count: 4)
        for (name, isDark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
            let view = makeView(width: 800, tabs: makeTabs(4, active: 0, title: title))
            view.appearance = NSAppearance(named: name)
            XCTAssertTrue(view.barLayout.showsTitles)
            for visualIndex in [0, 2] {
                let label = "\(name.rawValue) tab \(visualIndex)"
                let tab = try XCTUnwrap(view.tabRect(for: visualIndex))
                let pastCenteredIcon = tab.midX + TabBarMetrics.iconSize
                let titleArea = CGRect(x: pastCenteredIcon, y: tab.midY - 6, width: tab.width / 4, height: 12)
                let minimumAlpha: CGFloat = visualIndex == 0 ? 0.5 : 0.25
                let text = try drawnColors(in: titleArea, of: view).filter { $0.alphaComponent > minimumAlpha }
                    .map(\.brightnessComponent)
                let ink = try XCTUnwrap(isDark ? text.max() : text.min(), label)
                XCTAssertTrue(isDark ? ink > 0.5 : ink < 0.5, label)
                let besideIcon = CGRect(x: tab.minX + 5, y: tab.midY - 1, width: 2, height: 2)
                let background = try drawnColors(in: besideIcon, of: view)
                XCTAssertFalse(background.isEmpty, label)
                XCTAssertEqual(background.allSatisfy { $0.alphaComponent > 0.1 }, visualIndex == 0, label)
            }
        }
    }

    private func iconBrightness(of visualIndex: Int, in view: TabBarView) throws -> [CGFloat] {
        let iconRect = try XCTUnwrap(TabBarView.iconRect(
            in: XCTUnwrap(view.tabRect(for: visualIndex)), contentWidth: TabBarMetrics.iconSize, showsTitle: false
        ))
        return try drawnColors(in: iconRect, of: view).filter { $0.alphaComponent > 0.5 }.map(\.brightnessComponent)
    }

    private func drawnColors(in rect: CGRect, of view: TabBarView) throws -> [NSColor] {
        view.tabsView.layer?.backgroundColor = nil
        let rep = try XCTUnwrap(view.tabsView.bitmapImageRepForCachingDisplay(in: view.tabsView.bounds))
        view.tabsView.cacheDisplay(in: view.tabsView.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.tabsView.bounds.width
        var colors: [NSColor] = []
        for x in Int(rect.minX * scale) ..< Int(rect.maxX * scale) {
            for y in Int(rect.minY * scale) ..< Int(rect.maxY * scale) {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) { colors.append(color) }
            }
        }
        return colors
    }

    func makeView(
        width: CGFloat,
        height: CGFloat = TabBarMetrics.height,
        tabs: [TabRailTabInfo],
        active: Int = 0,
        style: TabRailStyle = .topBar
    ) -> TabBarView {
        let view = TabBarView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        view.update(tabs: tabs, activeVisualIndex: active, style: style)
        return view
    }

    func makeTabs(_ count: Int, active: Int = 0, title: String? = nil) -> [TabRailTabInfo] {
        (0 ..< count).map { index in
            TabRailTabInfo(
                visualIndex: index,
                token: WindowToken(pid: .max, windowId: 3000 + index),
                windowId: 3000 + index,
                appName: "App",
                title: title ?? "Window \(index + 1)",
                isActive: index == active
            )
        }
    }

    func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint, windowNumber: Int = 0) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0
        ))
    }
}
