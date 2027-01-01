// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewSearchFieldTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    func testWordsAndCountShareOneCenteredRowOnEveryDisplay() throws {
        for screen in [CGRect(x: 0, y: 0, width: 1_440, height: 900), CGRect(x: 0, y: 0, width: 2_560, height: 1_440)] {
            for query in ["", "Window"] {
                let (search, layout) = field(screen: screen, query: query)
                let rounding = CGFloat.rounding(operations: 4, at: screen.width)

                XCTAssertEqual(search.root.frame, layout.searchBarFrame)
                for text in [search.text, search.status] where !text.isHidden {
                    XCTAssertEqual(text.frame.midY, search.root.bounds.midY, accuracy: rounding)
                    XCTAssertTrue(search.root.bounds.contains(text.frame))
                }
                XCTAssertEqual(search.text.string as? String, query.isEmpty ? OverviewSearchLayer.placeholder : query)
                XCTAssertGreaterThanOrEqual(search.text.frame.width, search.text.naturalWidth)
                XCTAssertEqual(search.status.isHidden, query.isEmpty)
                XCTAssertEqual(search.clear.isHidden, query.isEmpty)
                if !query.isEmpty { XCTAssertLessThanOrEqual(search.text.frame.maxX, search.status.frame.minX) }
            }
        }
    }

    func testTheCountSaysHowManyOfAllWindowsWereFound() {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 11))
        for (query, words) in [("Window 1", "3 of 11"), ("Window 11", "1 of 11"), ("Missing", "No windows"), ("", "")] {
            XCTAssertEqual(fixture.layout(query: query).searchFeedback(query: query), words)
        }
    }

    func testChosenTextFollowsTheColorOfTheChosenWindow() throws {
        let green = SettingsColor(red: 0, green: 1, blue: 0, alpha: 0.5)
        let palette = OverviewRenderPalette(
            backdropColor: green, normalBorderColor: green, hoveredBorderColor: green, selectedBorderColor: green
        )
        for shown in [OverviewRenderPalette.default, palette] {
            let (search, _) = field(query: "Window", isSelected: true, palette: shown)
            let color = try XCTUnwrap(search.selection.backgroundColor)
            XCTAssertFalse(search.selection.isHidden)
            XCTAssertEqual(color.copy(alpha: 1), shown.selectedBorder.copy(alpha: 1))
            XCTAssertLessThan(color.alpha, 1)
            XCTAssertEqual(search.caret.backgroundColor, shown.selectedBorder.copy(alpha: 1))
        }
    }

    func testCaretFollowsTypingAndHidesWhileAllTextIsChosen() {
        let layout = Fixture().layout()
        let search = OverviewSearchLayer()
        func update(_ query: String, blink: Bool, isSelected: Bool = false) {
            var state = Fixture.renderState(for: layout, query: query)
            state.isSearchTextSelected = isSelected
            search.update(layout, state: state, caretAnimated: blink, contentsScale: 2)
        }

        update("Safari", blink: true)
        let typed = search.caret.frame
        XCTAssertNotNil(search.caret.animation(forKey: "blink"))
        update("Safari", blink: true, isSelected: true)
        XCTAssertTrue(search.text.frame.contains(search.selection.frame))
        XCTAssertGreaterThan(search.selection.frame.width, 0)
        XCTAssertTrue(search.caret.isHidden)
        XCTAssertNil(search.caret.animation(forKey: "blink"))
        update("Safari", blink: false)
        XCTAssertTrue(search.selection.isHidden)
        XCTAssertFalse(search.caret.isHidden)
        XCTAssertNil(search.caret.animation(forKey: "blink"))
        XCTAssertEqual(search.caret.frame, typed)
        update("", blink: true, isSelected: true)
        XCTAssertTrue(search.selection.isHidden)
        XCTAssertFalse(search.caret.isHidden)
        XCTAssertLessThan(search.caret.frame.minX, typed.minX)
    }

    private func field(
        screen: CGRect = Fixture.display, query: String, isSelected: Bool = false,
        palette: OverviewRenderPalette = .default
    ) -> (OverviewSearchLayer, OverviewLayout) {
        var fixture = Fixture(screen: screen)
        fixture.addNiri(shares: [0.5, 0.5])
        let layout = fixture.layout(query: query)
        var state = Fixture.renderState(for: layout, query: query, palette: palette)
        state.isSearchTextSelected = isSelected
        let search = OverviewSearchLayer()
        search.update(layout, state: state, caretAnimated: false, contentsScale: 2)
        return (search, layout)
    }
}
