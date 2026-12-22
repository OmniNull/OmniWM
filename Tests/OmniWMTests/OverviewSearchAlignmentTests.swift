// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewSearchAlignmentTests: XCTestCase {
    func testSearchTextAndCountShareOneCenteredRow() throws {
        let viewport = CGRect(x: 0, y: 0, width: 800, height: 600)
        let fixtures: [(zoom: CGFloat, fontSize: CGFloat)] = [
            (0.5, OverviewLayoutMetrics.searchMinimumFontSize),
            (1, OverviewLayoutMetrics.searchFontSize),
            (1.5, OverviewLayoutMetrics.searchMaximumFontSize)
        ]
        for (zoom, fontSize) in fixtures {
            let field = OverviewLayoutGeometry(screenFrame: viewport, scale: zoom).searchBarFrame
            for scale: CGFloat in [1, 2] {
                for query in ["", "Safari"] {
                    let renderer = OverviewLayerRenderer()
                    renderer.contentsScale = scale
                    var layout = OverviewLayout()
                    layout.scale = zoom
                    layout.searchBarFrame = field
                    let state = OverviewRenderState(
                        searchQuery: query,
                        selectedWindowHandle: nil,
                        hoveredWindowHandle: nil,
                        closeButtonHovered: false,
                        progress: 1,
                        bounds: viewport,
                        palette: .default
                    )

                    renderer.updateLayout(layout, state: state, caretAnimated: false, animationsEnabled: false)

                    let font = NSFont.systemFont(ofSize: fontSize, weight: query.isEmpty ? .regular : .medium)
                    XCTAssertEqual(renderer.searchText.fontSize, fontSize)
                    let inkRows = try renderedInkRows(renderer: renderer, field: field, scale: scale)
                    XCTAssertGreaterThanOrEqual(
                        inkRows.count,
                        Int(ceil(font.capHeight * scale)),
                        "Expected readable search text for query \(query.debugDescription)"
                    )
                    let topMargin = try XCTUnwrap(inkRows.first)
                    let lastInkRow = try XCTUnwrap(inkRows.last)
                    let bottomMargin = Int(field.height * scale) - 1 - lastInkRow
                    XCTAssertGreaterThan(min(topMargin, bottomMargin), 0, "Search text should remain inset")
                    XCTAssertLessThanOrEqual(
                        abs(topMargin - bottomMargin),
                        Int(-font.descender * scale),
                        "Search text block is vertically offset at height \(field.height), scale \(scale), query \(query.debugDescription)"
                    )

                    XCTAssertLessThanOrEqual(lastInkRow - topMargin, Int(font.pointSize * scale))
                    XCTAssertEqual(renderer.searchText.alignmentMode, .left)
                    XCTAssertEqual(renderer.searchStatus.alignmentMode, .right)
                    XCTAssertLessThan(renderer.searchText.frame.maxX, renderer.searchStatus.frame.minX)
                    XCTAssertEqual(renderer.searchClear.isHidden, query.isEmpty)
                    XCTAssertFalse(renderer.caret.isHidden)
                }
            }
        }
    }

    func testSearchTintFollowsOnlyPaletteChanges() throws {
        let renderer = OverviewLayerRenderer()
        var layout = OverviewLayout()
        layout.scale = 1
        layout.searchBarFrame = CGRect(
            x: 0, y: 0, width: OverviewLayoutMetrics.searchBarMinimumWidth,
            height: OverviewLayoutMetrics.searchBarHeight
        )
        func apply(_ palette: OverviewRenderPalette) {
            let state = OverviewRenderState(
                searchQuery: "Safari", isSearchTextSelected: true, selectedWindowHandle: nil, hoveredWindowHandle: nil,
                closeButtonHovered: false, progress: 1, bounds: layout.searchBarFrame, palette: palette
            )
            renderer.updateSearch(layout, state: state, caretAnimated: false)
        }

        apply(.default)
        let initial = try XCTUnwrap(renderer.searchSelection.backgroundColor)
        apply(.default)
        XCTAssertTrue(renderer.searchSelection.backgroundColor === initial)
        let green = SettingsColor(red: 0, green: 1, blue: 0, alpha: 0.5)
        let palette = OverviewRenderPalette(
            backdropColor: green, normalBorderColor: green, hoveredBorderColor: green, selectedBorderColor: green
        )
        apply(palette)
        let updated = try XCTUnwrap(renderer.searchSelection.backgroundColor)
        XCTAssertNotEqual(updated, initial)
        XCTAssertEqual(updated, palette.selectedBorder.copy(alpha: OverviewRenderStyle.Colors.searchSelectionAlpha))
        XCTAssertEqual(renderer.caret.backgroundColor, palette.selectedBorder.copy(alpha: 1))
    }

    func testSearchKeepsCaretAndStatusCurrentWhenReusingTheField() {
        let renderer = OverviewLayerRenderer()
        var layout = OverviewLayout()
        layout.scale = 1
        layout.searchBarFrame = CGRect(
            x: 0, y: 0, width: OverviewLayoutMetrics.searchBarMinimumWidth,
            height: OverviewLayoutMetrics.searchBarHeight
        )
        func update(_ query: String, blink: Bool, selected: Bool = false) {
            let state = OverviewRenderState(
                searchQuery: query, isSearchTextSelected: selected, selectedWindowHandle: nil, hoveredWindowHandle: nil,
                closeButtonHovered: false, progress: 1, bounds: layout.searchBarFrame, palette: .default
            )
            renderer.updateSearch(layout, state: state, caretAnimated: blink)
        }

        update("Safari", blink: true)
        let typed = renderer.caret.frame
        XCTAssertNotNil(renderer.caret.animation(forKey: "blink"))
        XCTAssertFalse(renderer.searchClear.isHidden)
        XCTAssertEqual(renderer.searchStatus.string as? String, "No matching windows")
        update("Safari", blink: true, selected: true)
        XCTAssertFalse(renderer.searchSelection.isHidden)
        XCTAssertGreaterThan(renderer.searchSelection.frame.width, 0)
        XCTAssertTrue(renderer.searchText.frame.contains(renderer.searchSelection.frame))
        XCTAssertTrue(renderer.caret.isHidden)
        XCTAssertNil(renderer.caret.animation(forKey: "blink"))
        update("Safari", blink: true)
        XCTAssertTrue(renderer.searchSelection.isHidden)
        XCTAssertFalse(renderer.caret.isHidden)
        XCTAssertNotNil(renderer.caret.animation(forKey: "blink"))
        update("Safari", blink: false)
        XCTAssertNil(renderer.caret.animation(forKey: "blink"))
        XCTAssertEqual(renderer.caret.frame, typed)

        layout.searchBarFrame.size.width -= 1
        renderer.contentsScale = 2
        update("Safari", blink: true)
        XCTAssertNotNil(renderer.caret.animation(forKey: "blink"))
        XCTAssertEqual(renderer.searchStatus.string as? String, "No matches")
        XCTAssertEqual(renderer.searchText.contentsScale, renderer.contentsScale)
        update("", blink: false, selected: true)
        XCTAssertTrue(renderer.searchSelection.isHidden)
        XCTAssertFalse(renderer.caret.isHidden)
        XCTAssertTrue(renderer.searchClear.isHidden)
        XCTAssertTrue(renderer.searchStatus.isHidden)
        XCTAssertLessThan(renderer.caret.frame.minX, typed.minX)
    }

    private func renderedInkRows(
        renderer: OverviewLayerRenderer,
        field: CGRect,
        scale: CGFloat
    ) throws -> [Int] {
        let pixelWidth = Int(field.width * scale)
        let pixelHeight = Int(field.height * scale)
        let antialiasingFloor: UInt8 = 16
        let bytesPerRow = pixelWidth
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        context.scaleBy(x: scale, y: scale)
        for layer in [renderer.searchText, renderer.searchStatus] {
            context.saveGState()
            context.translateBy(x: layer.frame.minX, y: layer.frame.minY)
            layer.render(in: context)
            context.restoreGState()
        }
        return (0 ..< pixelHeight).filter { row in
            (0 ..< pixelWidth).contains { data[row * bytesPerRow + $0] > antialiasingFloor }
        }
    }
}
