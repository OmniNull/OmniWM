// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewTabControlTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    private func tabs(_ count: Int) -> OverviewMapFixture {
        var fixture = Fixture()
        fixture.addNiri(shares: [0.6], rows: [count], tabbed: true)
        return fixture
    }

    func testTabControlsRevealOneMemberWithoutChangingItsGeometry() throws {
        let fixture = tabs(2)
        let handles = fixture.allHandles
        var layout = fixture.layout()
        let section = try XCTUnwrap(layout.workspaceSections.first)
        XCTAssertEqual(layout.allWindows.filter(\.isDisplayed).map(\.handle), [handles[0]])
        let next = try XCTUnwrap(layout.tabControls(for: section).last)
        XCTAssertTrue(next.nextHandle === handles[1])
        let originalFrame = layout.window(for: handles[0])?.overviewFrame

        layout.revealTab(try XCTUnwrap(next.nextHandle))

        XCTAssertEqual(layout.allWindows.filter(\.isDisplayed).map(\.handle), [handles[1]])
        XCTAssertEqual(layout.window(for: handles[1])?.overviewFrame, originalFrame)
        let renderer = Fixture.renderer(layout)
        XCTAssertEqual(renderer.windowLayers[handles[0]]?.root.isHidden, true)
        XCTAssertEqual(renderer.windowLayers[handles[1]]?.root.isHidden, false)
    }

    func testSearchRevealsMatchingInactiveTab() throws {
        let fixture = tabs(2)
        let layout = fixture.layout(query: "Window 2")
        let matching = try XCTUnwrap(layout.window(for: fixture.allHandles[1]))

        XCTAssertTrue(matching.matchesSearch)
        XCTAssertTrue(matching.isDisplayed)
        XCTAssertEqual(layout.window(for: fixture.allHandles[0])?.isDisplayed, false)
        XCTAssertTrue(layout.windowAt(point: matching.overviewFrame.center)?.handle === matching.handle)
        XCTAssertTrue(layout.tabControls(for: try XCTUnwrap(layout.workspaceSections.first)).isEmpty)
    }

    func testTabControlsOnlyCycleMatchingMembersDuringSearch() throws {
        let fixture = tabs(12)
        var layout = fixture.layout(query: "Window 1")
        let controls = layout.tabControls(for: try XCTUnwrap(layout.workspaceSections.first))
        let control = try XCTUnwrap(controls.first)

        XCTAssertEqual(controls.count, 1)
        XCTAssertEqual([control.previousHandle, control.nextHandle], [nil, fixture.allHandles[9]])
        let next = try XCTUnwrap(control.nextHandle)
        layout.revealTab(next)
        XCTAssertTrue(try XCTUnwrap(layout.window(for: next)).isDisplayed)
    }

    func testSearchUpdatesCachedTabControlsWhenTheShownTabStaysTheSame() {
        let fixture = tabs(2)
        let renderer = Fixture.renderer(fixture.layout())
        XCTAssertTrue(Fixture.texts(in: renderer.root).contains("1 / 2"))

        let filtered = fixture.layout(query: "Window 1")
        let state = Fixture.renderState(for: filtered, query: "Window 1")
        renderer.updateLayout(filtered, state: state, caretAnimated: false)
        renderer.updatePresentation(filtered, state: state)

        XCTAssertFalse(Fixture.texts(in: renderer.root).contains("1 / 2"))
    }

    func testCombinedTabControlHasSeparateStepAndPickerTargets() throws {
        let fixture = tabs(4)
        let handles = fixture.allHandles
        var layout = fixture.layout()
        layout.revealTab(handles[1])
        let control = try XCTUnwrap(layout.tabControls(for: try XCTUnwrap(layout.workspaceSections.first)).first)

        XCTAssertEqual(control.positionLabel, "2 / 4")
        XCTAssertEqual(control.steppedHandle(at: control.frame(for: .previous).center), handles[0])
        XCTAssertNil(control.steppedHandle(at: control.frame(for: .picker).center))
        XCTAssertEqual(control.steppedHandle(at: control.frame(for: .next).center), handles[2])
        let renderer = Fixture.renderer(layout)
        let card = try XCTUnwrap(renderer.windowLayers[control.handle]).root
        XCTAssertTrue(renderer.tabControlLayers[control.handle]?.superlayer?.superlayer === card)
    }

    func testTabPickerUsesMatchingTitlesAndCheckedPreviewWithoutActivating() throws {
        _ = NSApplication.shared
        var fixture = tabs(12)
        let icon = try XCTUnwrap(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        for (handle, data) in fixture.windows {
            fixture.windows[handle] = OverviewWindowLayoutData(
                token: data.token, workspaceId: data.workspaceId, title: data.title, appName: data.appName,
                appIcon: icon, frame: data.frame
            )
        }
        let layout = fixture.layout(query: "Window 1")
        let members = layout.tabMembers(for: fixture.allHandles[0])
        var selected: [WindowHandle] = []
        let picker = OverviewTabPicker(handle: fixture.allHandles[0], members: members) { selected.append($0) }

        XCTAssertEqual(picker.menu.items.map(\.title), ["Window 1", "Window 10", "Window 11", "Window 12"])
        XCTAssertEqual(picker.menu.items.map(\.state), [.on, .off, .off, .off])
        XCTAssertTrue(picker.menu.items.allSatisfy { $0.image != nil && $0.preferredImageVisibility == .visible })
        picker.menu.performActionForItem(at: 1)
        XCTAssertEqual(selected, [fixture.allHandles[9]])
        XCTAssertEqual(layout.searchResultCount, members.count)
        XCTAssertEqual(layout.searchFeedback(query: "Window 1"), "4 of 12")
    }

    func testRenderedChevronCentersSelectTabsAtEveryControlWidthAndZoom() throws {
        for count in [2, 12] {
            for zoom: CGFloat in [1, 2] {
                for shown in [0, count - 1] {
                    let fixture = tabs(count)
                    var layout = fixture.layout(zoom: zoom)
                    layout.revealTab(fixture.allHandles[shown])
                    layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(
                        CGPoint(x: 35, y: -35), layout: layout
                    )
                    try assertChevrons(layout, handles: fixture.allHandles, shown: shown)
                }
            }
        }
    }

    private func assertChevrons(_ layout: OverviewLayout, handles: [WindowHandle], shown: Int) throws {
        let (view, panel) = Fixture.view(layout)
        defer { panel.close() }
        let control = try XCTUnwrap(view.layerRenderer.tabControlLayers[handles[shown]])
        let texts = control.sublayers?.compactMap { $0 as? CATextLayer } ?? []
        func center(_ label: String) throws -> (CATextLayer, CGPoint) {
            let text = try XCTUnwrap(texts.first { $0.string as? String == label })
            return (text, text.convert(text.bounds.center, to: view.layerRenderer.root))
        }
        var selected: [WindowHandle] = []
        view.onTabSelected = { selected.append($0) }
        for (symbol, segment, target) in [
            ("‹", OverviewTabControl.Segment.previous, shown - 1), ("›", .next, shown + 1)
        ] {
            let (text, point) = try center(symbol)
            let hit = try XCTUnwrap(view.layerRenderer.tabControl(at: point, layout: layout))
            XCTAssertEqual(hit.steppedHandle(at: point), handles.indices.contains(target) ? handles[target] : nil)
            XCTAssertEqual(text.opacity < 1, !hit.isEnabled(segment))
            view.mouseDown(with: try Fixture.mouse(.leftMouseDown, at: point, in: panel))
        }
        XCTAssertEqual(selected, [handles[shown == 0 ? 1 : handles.count - 2]])
        XCTAssertFalse(view.isTabPickerOpen)
        let (_, middle) = try center("\(shown + 1) / \(handles.count)")
        XCTAssertNil(try XCTUnwrap(view.layerRenderer.tabControl(at: middle, layout: layout)).steppedHandle(at: middle))
    }
}
