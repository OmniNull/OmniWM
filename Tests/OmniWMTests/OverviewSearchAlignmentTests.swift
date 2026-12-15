// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewSearchAlignmentTests: XCTestCase {
    func testSearchTextAndCountShareOneCenteredRow() throws {
        for zoom: CGFloat in [0.5, 1, 1.5] {
            let height = max(36, 44 * zoom)
            for scale: CGFloat in [1, 2] {
                for query in ["", "Safari"] {
                    let renderer = OverviewLayerRenderer()
                    renderer.contentsScale = scale
                    var layout = OverviewLayout()
                    layout.scale = zoom
                    layout.searchBarFrame = CGRect(x: 0, y: 0, width: 500, height: height)
                    let state = OverviewRenderState(
                        searchQuery: query,
                        selectedWindowHandle: nil,
                        hoveredWindowHandle: nil,
                        closeButtonHovered: false,
                        progress: 1,
                        bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
                        palette: .default
                    )

                    renderer.updateLayout(layout, state: state, caretAnimated: false, animationsEnabled: false)

                    let inkRows = try renderedInkRows(renderer: renderer, height: height, scale: scale)
                    XCTAssertGreaterThan(
                        inkRows.count,
                        3,
                        "Expected readable search text for query \(query.debugDescription)"
                    )
                    let topMargin = try XCTUnwrap(inkRows.first)
                    let lastInkRow = try XCTUnwrap(inkRows.last)
                    let bottomMargin = Int(height * scale) - 1 - lastInkRow
                    XCTAssertGreaterThan(min(topMargin, bottomMargin), 0, "Search text should remain inset")
                    XCTAssertLessThanOrEqual(
                        abs(topMargin - bottomMargin),
                        Int(4 * scale),
                        "Search text block is vertically offset at height \(height), scale \(scale), query \(query.debugDescription)"
                    )

                    XCTAssertLessThanOrEqual(lastInkRow - topMargin, Int(18 * scale))
                    XCTAssertEqual(renderer.searchText.alignmentMode, .left)
                    XCTAssertEqual(renderer.searchStatus.alignmentMode, .right)
                    XCTAssertLessThan(renderer.searchText.frame.maxX, renderer.searchStatus.frame.minX)
                    XCTAssertEqual(renderer.searchClear.isHidden, query.isEmpty)
                    XCTAssertFalse(renderer.caret.isHidden)
                }
            }
        }
    }

    func testSearchKeepsCaretAndStatusCurrentWhenReusingTheField() {
        let renderer = OverviewLayerRenderer()
        var layout = OverviewLayout()
        layout.scale = 1
        layout.searchBarFrame = CGRect(
            x: 0, y: 0, width: OverviewLayoutMetrics.searchBarMinimumWidth,
            height: OverviewLayoutMetrics.searchBarHeight
        )
        func update(_ query: String, blink: Bool) {
            let state = OverviewRenderState(
                searchQuery: query, selectedWindowHandle: nil, hoveredWindowHandle: nil,
                closeButtonHovered: false, progress: 1, bounds: layout.searchBarFrame, palette: .default
            )
            renderer.updateSearch(layout, state: state, caretAnimated: blink)
        }

        update("Safari", blink: true)
        let typed = renderer.caret.frame
        XCTAssertNotNil(renderer.caret.animation(forKey: "blink"))
        XCTAssertFalse(renderer.searchClear.isHidden)
        XCTAssertEqual(renderer.searchStatus.string as? String, "No matching windows")
        update("Safari", blink: false)
        XCTAssertNil(renderer.caret.animation(forKey: "blink"))
        XCTAssertEqual(renderer.caret.frame, typed)

        layout.searchBarFrame.size.width -= 1
        renderer.contentsScale = 2
        update("Safari", blink: true)
        XCTAssertNotNil(renderer.caret.animation(forKey: "blink"))
        XCTAssertEqual(renderer.searchStatus.string as? String, "No matches")
        XCTAssertEqual(renderer.searchText.contentsScale, renderer.contentsScale)
        update("", blink: false)
        XCTAssertTrue(renderer.searchClear.isHidden)
        XCTAssertTrue(renderer.searchStatus.isHidden)
        XCTAssertLessThan(renderer.caret.frame.minX, typed.minX)
    }

    private func renderedInkRows(
        renderer: OverviewLayerRenderer,
        height: CGFloat,
        scale: CGFloat
    ) throws -> [Int] {
        let pixelWidth = 500 * Int(scale)
        let pixelHeight = Int(height * scale)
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
            (0 ..< pixelWidth).contains { data[row * bytesPerRow + $0] > 16 }
        }
    }
}
