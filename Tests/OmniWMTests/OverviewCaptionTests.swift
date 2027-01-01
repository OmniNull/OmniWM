// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewCaptionTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    func testTheNameStandsBelowThePictureOfALargeWindow() throws {
        let (renderer, layout) = try render(shares: [0.5, 0.5])
        let handle = try XCTUnwrap(layout.allWindows.first).handle
        let card = try XCTUnwrap(renderer.windowLayers[handle])
        let picture = try XCTUnwrap(card.thumbnail.superlayer)

        XCTAssertFalse(picture.isHidden)
        XCTAssertEqual(card.caption.root.frame.maxY, picture.frame.minY)
        XCTAssertEqual(picture.frame.maxY, card.root.bounds.maxY)
        XCTAssertEqual(picture.frame.width, card.root.bounds.width)
        for layer in card.caption.motionLayers.dropFirst() where !Fixture.isHidden(layer) {
            XCTAssertTrue(card.caption.root.bounds.contains(layer.frame))
        }
    }

    func testSmallWindowsShowIconAndNameWithoutAPicture() throws {
        let (renderer, layout) = try render(shares: Array(repeating: 0.12, count: 60))
        let window = try XCTUnwrap(layout.allWindows.first)
        let card = try XCTUnwrap(renderer.windowLayers[window.handle])

        XCTAssertTrue(window.isCompact(layout.metrics))
        XCTAssertTrue(Fixture.isHidden(card.thumbnail))
        XCTAssertTrue(Fixture.texts(in: card.root).contains(window.title))
        for layer in card.caption.motionLayers.dropFirst() where !Fixture.isHidden(layer) {
            XCTAssertTrue(card.root.bounds.insetBy(dx: -1, dy: -1).contains(layer.frame), "\(layer.frame)")
        }
    }

    func testTheWholeNameShowsWhenPointedAtOrChosenAndStaysOnTheDisplay() throws {
        let title = "A long document title that never fits below its own small picture"
        for shares in [Array(repeating: CGFloat(0.12), count: 60), Array(repeating: 0.5, count: 9)] {
            let (renderer, layout) = try render(shares: shares, title: title)
            for handle in [layout.allWindows.first, layout.allWindows.last].compactMap({ $0?.handle }) {
                let card = try XCTUnwrap(renderer.windowLayers[handle])
                let window = try XCTUnwrap(layout.window(for: handle))
                for state in [
                    Fixture.renderState(for: layout, selected: handle), Fixture.renderState(
                        for: layout,
                        hovered: handle
                    )
                ] {
                    card.updateEmphasis(window, state: state)
                    let text = try XCTUnwrap(
                        Fixture.layers(in: card.caption.root).compactMap { $0 as? CATextLayer }
                            .first
                    )
                    let frame = card.caption.root.convert(card.caption.root.bounds, to: renderer.root)
                    XCTAssertGreaterThanOrEqual(text.frame.width, text.naturalWidth)
                    XCTAssertTrue(layout.viewportFrame.contains(frame), "\(frame)")
                }
                card.updateEmphasis(window, state: Fixture.renderState(for: layout))
                XCTAssertLessThanOrEqual(card.caption.root.frame.width, card.root.bounds.width)
            }
        }
    }

    func testOnlyANameThatDoesNotFitGetsAnEndMark() throws {
        let title = "A long document title that never fits below its own small picture"
        let (renderer, layout) = try render(shares: Array(repeating: 0.5, count: 9), title: title)
        let window = try XCTUnwrap(layout.allWindows.first)
        let card = try XCTUnwrap(renderer.windowLayers[window.handle])
        let text = try XCTUnwrap(Fixture.layers(in: card.caption.root).compactMap { $0 as? CATextLayer }.first)

        XCTAssertLessThan(text.frame.width, text.naturalWidth)
        XCTAssertEqual(text.truncationMode, .end)
        card.updateEmphasis(window, state: Fixture.renderState(for: layout, hovered: window.handle))
        XCTAssertGreaterThanOrEqual(text.frame.width, text.naturalWidth)
        XCTAssertEqual(text.truncationMode, .none)
        card.updateEmphasis(window, state: Fixture.renderState(for: layout))
        XCTAssertEqual(text.truncationMode, .end)
    }

    func testFullScreenIsPartOfTheName() throws {
        let (_, layout) = try render(shares: [0.5, 0.5])
        var window = try XCTUnwrap(layout.allWindows.first)
        window.isNativeFullscreen = true
        let card = OverviewWindowLayer()
        card.updateContent(window, state: Fixture.renderState(for: layout), contentsScale: 2)

        XCTAssertEqual(card.caption.string, "\(window.title) · Full Screen")
    }

    func testFoundLettersAreMarkedInTheName() throws {
        let (_, layout) = try render(shares: [0.5, 0.5], title: "Invoice December")
        let window = try XCTUnwrap(layout.allWindows.first)
        for (query, isMarked) in [("inv", true), ("DEC", true), ("App", false), ("", false)] {
            let state = Fixture.renderState(for: layout, query: query)
            let card = OverviewWindowLayer()
            card.updateContent(window, state: state, contentsScale: 2)
            card.updateGeometry(window, frame: window.overviewFrame, state: state)
            let text = try XCTUnwrap(Fixture.layers(in: card.caption.root).compactMap { $0 as? CATextLayer }.first)
            let mark = try XCTUnwrap(card.caption.motionLayers.last)

            XCTAssertEqual(text.string is NSAttributedString, isMarked)
            XCTAssertEqual(!mark.isHidden, isMarked)
            if isMarked { XCTAssertGreaterThan(mark.frame.width, 0) }
        }
    }

    func testTransparentBorderDoesNotMakeTheSelectedNameTransparent() throws {
        let clear = SettingsColor(red: 1, green: 1, blue: 1, alpha: 0)
        let palette = OverviewRenderPalette(
            backdropColor: clear, normalBorderColor: clear, hoveredBorderColor: clear, selectedBorderColor: clear
        )
        let (_, layout) = try render(shares: [1], title: "A long label for a small card")
        let window = try XCTUnwrap(layout.allWindows.first)
        let caption = OverviewCaptionLayer()
        caption.updateContent(window, state: Fixture.renderState(for: layout, palette: palette), contentsScale: 2)
        let side = layout.metrics.compactSize
        caption.updateGeometry(
            in: CGRect(x: 0, y: 0, width: side, height: side),
            compact: true,
            emphasis: .chosen,
            limits: 0 ... layout.viewportFrame.width
        )
        XCTAssertEqual(palette.selectedBorder.alpha, 0)
        XCTAssertEqual(caption.root.backgroundColor?.alpha, 1)
    }

    func testACompactSearchResultStillMarksTheMatchedLetters() throws {
        let metrics = OverviewMetrics()
        let side = metrics.compactSize - metrics.padding
        let (_, layout) = try render(shares: [1], title: "Mail")
        let window = try XCTUnwrap(layout.allWindows.first)
        let caption = OverviewCaptionLayer()
        caption.updateContent(window, state: Fixture.renderState(for: layout, query: "mai"), contentsScale: 2)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        for emphasis in [OverviewCaptionLayer.Emphasis.chosen, .pointed, .none] {
            caption.updateGeometry(in: bounds, compact: true, emphasis: emphasis, limits: 0 ... side)
            let mark = try XCTUnwrap(caption.motionLayers.last)
            XCTAssertFalse(mark.isHidden)
            XCTAssertTrue(caption.root.bounds.contains(mark.frame))
        }
    }

    func testSearchingForTheLastFolderKeepsItVisibleInANarrowBlock() throws {
        let (_, layout) = try render(shares: [1], title: "~/A very long folder name/Projects/Invoice")
        let window = try XCTUnwrap(layout.allWindows.first)
        let caption = OverviewCaptionLayer()
        caption.updateContent(window, state: Fixture.renderState(for: layout, query: "inv"), contentsScale: 2)
        let side = layout.metrics.compactSize * 2
        let bounds = CGRect(x: 0, y: 0, width: side, height: layout.metrics.caption)
        for emphasis in [OverviewCaptionLayer.Emphasis.none, .chosen, .pointed] {
            caption.updateGeometry(in: bounds, compact: false, emphasis: emphasis, limits: 0 ... side)
            let mark = try XCTUnwrap(caption.motionLayers.last)
            XCTAssertFalse(mark.isHidden)
            XCTAssertTrue(caption.root.bounds.contains(mark.frame))
        }
    }

    private func render(
        shares: [CGFloat], title: String? = nil
    ) throws -> (OverviewLayerRenderer, OverviewLayout) {
        var fixture = Fixture()
        fixture.addNiri(shares: shares)
        if let title {
            for (handle, data) in fixture.windows {
                fixture.windows[handle] = OverviewWindowLayoutData(
                    token: data.token, workspaceId: data.workspaceId, title: title, appName: data.appName,
                    appIcon: nil, frame: data.frame
                )
            }
        }
        let layout = fixture.layout()
        return (Fixture.renderer(layout), layout)
    }
}
