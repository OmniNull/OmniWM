// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewRedrawTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ state >> 31
        }
    }

    func testAScrolledMapLooksLikeAFreshlyDrawnOne() {
        var generator = SeededGenerator(state: 2_026)
        var fixture = Fixture()
        fixture.addNiri("Code", shares: Array(repeating: 0.5, count: 8), rows: [1, 2, 3, 1], scrolledBy: 1)
        let design = fixture.addDwindle("Design", tiles: [
            CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        ])
        fixture.addNiri("Trip", shares: [0.6, 0.4], rows: [2, 1], tabbed: true)
        fixture.addEmpty()
        let floating = CGRect(x: 1_300, y: 100, width: 600, height: 400)
        let notes = fixture.addWindow(to: design, frame: floating, floating: floating)
        fixture.windows[notes]?.isFloating = true
        let kept = OverviewLayerRenderer()
        for round in 0 ..< 12 {
            let zoom: CGFloat = [1.6, 3, 5].randomElement(using: &generator) ?? 3
            var layout = fixture.layout(zoom: zoom, query: round.isMultiple(of: 3) ? "Window 1" : "")
            let state = state(of: layout, using: &generator)
            draw(layout, state: state, in: kept)
            for step in 0 ..< 5 {
                let pictures = wantedPictures(in: layout)
                layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(CGPoint(
                    x: CGFloat.random(in: 0 ... 3_000, using: &generator),
                    y: CGFloat.random(in: -1_500 ... 0, using: &generator)
                ), layout: layout)
                let outcome = kept.scroll(to: layout, state: state)
                XCTAssertNotEqual(outcome, .refused)
                if wantedPictures(in: layout) != pictures { XCTAssertEqual(outcome, .changedVisibleWindows) }
                let fresh = OverviewLayerRenderer()
                draw(layout, state: state, in: fresh)
                let (scrolled, drawn) = (picture(of: kept.root), picture(of: fresh.root))
                XCTAssertEqual(scrolled.count, drawn.count, "round \(round), step \(step)")
                let difference = zip(scrolled, drawn).first { $0 != $1 }
                XCTAssertNil(difference, "round \(round), step \(step)")
            }
        }
    }

    func testScrollingMovesTheMapAndLeavesWindowsAndBlocksAlone() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 8))
        fixture.addNiri(shares: [0.5, 0.5])
        var layout = fixture.layout(zoom: 3)
        let (view, panel) = Fixture.view(layout)
        defer { panel.close() }
        let renderer = view.layerRenderer
        let card = try XCTUnwrap(renderer.windowLayers[fixture.allHandles[0]]).root
        let block = try XCTUnwrap(renderer.blockLayers[fixture.items[0].id]).root
        let frames = (card.frame, block.frame)

        layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(CGPoint(x: 90, y: -60), layout: layout)
        XCTAssertNotEqual(layout.scrollOffset, .zero)
        XCTAssertNotEqual(view.scroll(to: layout), .refused)
        XCTAssertEqual(view.scroll(to: layout), .moved)

        XCTAssertEqual(view.layout.scrollOffset, layout.scrollOffset)
        XCTAssertEqual(renderer.content.frame.origin, CGPoint(x: -layout.scrollOffset.x, y: -layout.scrollOffset.y))
        XCTAssertEqual(card.frame, frames.0)
        XCTAssertEqual(block.frame, frames.1)
    }

    func testTheHighlightStaysUnderARestingPointer() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 8))
        var layout = fixture.layout(zoom: 3)
        let (view, panel) = Fixture.view(layout)
        defer { panel.close() }
        let windows = layout.workspaceSections[0].windows
        let (first, second) = (windows[0], windows[1])
        func highlighted() -> [WindowHandle] {
            windows.map(\.handle).filter { view.layerRenderer.windowLayers[$0]?.root.zPosition == 2 }
        }
        let point = CGPoint(x: first.overviewFrame.midX, y: first.overviewFrame.midY)
        XCTAssertTrue(layout.areaFrame.contains(point))
        try view.mouseMoved(with: Fixture.mouse(.mouseMoved, at: point, in: panel))
        XCTAssertEqual(highlighted(), [first.handle])

        layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(
            CGPoint(x: second.overviewFrame.midX - first.overviewFrame.midX, y: 0), layout: layout
        )
        XCTAssertNotEqual(view.scroll(to: layout), .refused)
        XCTAssertEqual(highlighted(), [second.handle])

        try view.mouseExited(with: Fixture.mouse(.mouseMoved, at: point, in: panel))
        XCTAssertEqual(highlighted(), [])
        layout.scrollOffset = .zero
        XCTAssertNotEqual(view.scroll(to: layout), .refused)
        XCTAssertEqual(highlighted(), [])
    }

    func testALightOrDarkSwitchChangesTheWholeOpenMap() throws {
        let stage = try OverviewStage(self, rooms: [.niri(windows: 3), .dwindle(windows: 2), .niri(windows: 0)])
        let overview = stage.overview
        func open(dark: Bool) throws -> OverviewView {
            stage.controller.borderUsesDarkAppearance = dark
            overview.updateSettings()
            let appearance = OverviewAppearance(settings: stage.controller.settings, isDark: dark)
            overview.windowSession.createWindows(
                controller: overview, monitors: stage.monitors, palette: appearance.renderPalette
            )
            overview.windowSession.updateWindowDisplays(state: .open, update: .immediate)
            return try shownView()
        }
        func shownView() throws -> OverviewView {
            let window = try XCTUnwrap(overview.windowSession.primaryOverviewWindow())
            let view = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? OverviewView }.first)
            view.updateLayer()
            return view
        }
        defer { overview.windowSession.closeWindows() }
        let light = try picture(of: open(dark: false).layerRenderer.root)
        overview.windowSession.closeWindows()
        let view = try open(dark: true)
        XCTAssertNotEqual(picture(of: view.layerRenderer.root), light)

        stage.controller.refreshEffectiveAppearance(dark: false)
        overview.updateSettings()
        XCTAssertEqual(try picture(of: shownView().layerRenderer.root), light)
    }

    func testAShrinkingWindowCannotBeClosedOnceItsButtonIsGone() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 20))
        let near = fixture.layout(zoom: 3)
        let (view, panel) = Fixture.view(near)
        defer { panel.close() }
        let window = near.workspaceSections[0].windows[0]
        let card = try XCTUnwrap(view.layerRenderer.windowLayers[window.handle])
        let metrics = near.metrics
        let corner = CGPoint(
            x: window.overviewFrame.maxX - metrics.padding, y: window.overviewFrame.maxY - metrics.padding
        )
        try view.mouseMoved(with: Fixture.mouse(.mouseMoved, at: corner, in: panel))
        XCTAssertTrue(card.showsCloseButton)

        view.updateLayout(
            fixture.layout(), state: .open, searchQuery: "", selectedWindowHandle: nil, update: .viewport
        )
        XCTAssertTrue(card.isAnimating)
        XCTAssertEqual(card.hit(at: corner), true)
        XCTAssertFalse(card.showsCloseButton)
        view.onWindowClosed = { _ in XCTFail("Closed a window without a visible button") }
        try view.mouseDown(with: Fixture.mouse(.leftMouseDown, at: corner, in: panel))
    }

    func testScrollingWaitsForAMovingMap() {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 8))
        var layout = fixture.layout(zoom: 3)
        let state = Fixture.renderState(for: layout)
        let renderer = Fixture.renderer(layout, state: state)
        renderer.updateLayout(layout, state: state, caretAnimated: false, update: .viewport)
        XCTAssertNotNil(renderer.reflowTransition)
        let before = renderer.content.frame

        layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(CGPoint(x: 90, y: 0), layout: layout)
        XCTAssertEqual(renderer.scroll(to: layout, state: state), .refused)
        XCTAssertEqual(renderer.content.frame, before)
    }

    private func draw(_ layout: OverviewLayout, state: OverviewRenderState, in renderer: OverviewLayerRenderer) {
        renderer.updateLayout(layout, state: state, caretAnimated: false, update: .immediate)
        renderer.updatePresentation(layout, state: state)
    }

    private func wantedPictures(in layout: OverviewLayout) -> [OverviewPreviewRequest] {
        OverviewThumbnailSizing.captureRequests(projections: [
            OverviewPreviewProjection(layout: layout, viewportFrame: layout.viewportFrame, backingScaleFactor: 2)
        ])
    }

    private var palettes: [OverviewRenderPalette] {
        let gray = SettingsColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        let green = SettingsColor(red: 0, green: 0.8, blue: 0.2, alpha: 1)
        func palette(
            normal: SettingsColor? = nil, hovered: SettingsColor? = nil, selected: SettingsColor? = nil,
            isDark: Bool = true
        ) -> OverviewRenderPalette {
            OverviewRenderPalette(
                backdropColor: gray, normalBorderColor: normal ?? gray, hoveredBorderColor: hovered ?? gray,
                selectedBorderColor: selected ?? gray, style: .matching(isDark: isDark)
            )
        }
        return [
            palette(), palette(normal: green), palette(hovered: green), palette(selected: green), palette(isDark: false)
        ]
    }

    private func state(of layout: OverviewLayout, using generator: inout SeededGenerator) -> OverviewRenderState {
        let windows = layout.allWindows.filter(\.isDisplayed).map(\.handle)
        let palette = palettes.randomElement(using: &generator) ?? .default
        var state = OverviewRenderState(
            searchQuery: layout.searchResultCount < layout.allWindows.count ? "Window 1" : "",
            selectedWindowHandle: windows.randomElement(using: &generator),
            hoveredWindowHandle: Bool.random(using: &generator) ? windows.randomElement(using: &generator) : nil,
            closeButtonHovered: Bool.random(using: &generator),
            progress: 1, bounds: layout.viewportFrame, palette: palette
        )
        if Bool.random(using: &generator) { state.takenHandle = windows.randomElement(using: &generator) }
        if Bool.random(using: &generator) { state.hoveredName = layout.workspaceSections.first?.workspaceId }
        return state
    }

    private func picture(of root: CALayer, indent: Int = 0) -> [String] {
        (root.sublayers ?? []).filter { !$0.isHidden && $0.opacity > 0 }.flatMap { layer in
            let text = (layer as? CATextLayer).map {
                "\(($0.string as? NSAttributedString)?.string ?? "\($0.string ?? "")") \($0.fontSize) \(name($0.foregroundColor))"
            }
            let path = (layer as? CAShapeLayer)?.path.map { "\($0.boundingBox)" }
            let gradient = (layer as? CAGradientLayer)?.colors.map { colors in
                colors.map { name(($0 as AnyObject?) as! CGColor?) }.joined(separator: ", ")
            }
            let own = [
                "\(indent)", "\(layer.frame)", "\(layer.opacity)", "\(layer.zPosition)", name(layer.backgroundColor),
                name(layer.borderColor), "\(layer.borderWidth)", "\(layer.cornerRadius)", "\(layer.mask != nil)",
                text ?? "", path ?? "", gradient ?? ""
            ].joined(separator: " | ")
            return [own] + picture(of: layer, indent: indent + 1)
        }
    }

    private func name(_ color: CGColor?) -> String {
        color?.components.map { "\($0)" } ?? "none"
    }
}
