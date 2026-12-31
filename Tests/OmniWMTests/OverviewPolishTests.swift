// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewPolishTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    private let path = "Macintosh HD/Users/someone/Projects/Dependencies"

    func testALongNameNeverLeavesItsWorkspace() throws {
        var fixture = Fixture()
        fixture.addNiri("Code", shares: Array(repeating: 0.5, count: 9))
        fixture.addNiri("Files", shares: [0.25, 0.25, 0.25, 0.25])
        fixture.addNiri("Web", shares: Array(repeating: 0.5, count: 9))
        for (index, handle) in fixture.allHandles.enumerated() {
            fixture.retitle(handle, to: index.isMultiple(of: 2) ? path : "A very long name without any folders in it")
        }
        for zoom: CGFloat in [1, 1.8] {
            let layout = fixture.layout(zoom: zoom)
            let renderer = Fixture.renderer(layout)
            for section in layout.workspaceSections {
                for window in section.windows {
                    let card = try XCTUnwrap(renderer.windowLayers[window.handle])
                    for selected in [true, false] {
                        card.updateEmphasis(window, state: Fixture.renderState(
                            for: layout, selected: selected ? window.handle : nil,
                            hovered: selected ? nil : window.handle
                        ))
                        let name = card.caption.root.frame.offsetBy(dx: card.root.frame.minX, dy: card.root.frame.minY)
                        XCTAssertGreaterThanOrEqual(name.minX, section.contentFrame.minX - rounding)
                        XCTAssertLessThanOrEqual(name.maxX, section.contentFrame.maxX + rounding)
                    }
                }
            }
        }
    }

    func testALongNameStaysOnScreenWhenItsLeftEdgeIsPannedOutOfSight() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 8))
        let handle = try XCTUnwrap(fixture.allHandles.first)
        fixture.retitle(handle, to: String(repeating: path, count: 3))
        var layout = fixture.layout(zoom: 2)
        let state = Fixture.renderState(for: layout, hovered: handle)
        let renderer = Fixture.renderer(layout, state: state)
        let card = try XCTUnwrap(renderer.windowLayers[handle])
        layout.scrollOffset.x = try XCTUnwrap(layout.window(for: handle)).overviewFrame.midX
        _ = renderer.scroll(to: layout, state: state)
        let label = card.caption.root.convert(card.caption.root.bounds, to: renderer.root)
        XCTAssertGreaterThanOrEqual(label.minX, layout.viewportFrame.minX - rounding)
    }

    func testALongEmptyWorkspaceNameCannotCoverTheNextBlock() throws {
        var fixture = Fixture()
        let id = fixture.addEmpty("Development and Infrastructure")
        fixture.addNiri(shares: [1])
        let layout = fixture.layout()
        let renderer = Fixture.renderer(layout)
        let block = try XCTUnwrap(renderer.blockLayers[id])
        let section = try XCTUnwrap(layout.workspaceSections.first)
        for item in try XCTUnwrap(block.header.sublayers) where !item.isHidden {
            XCTAssertLessThanOrEqual(item.frame.maxX, section.sectionFrame.width + rounding)
        }
    }

    func testTheBracketDoesNotRunThroughTheSignOnALongRow() throws {
        var fixture = Fixture()
        fixture.addNiri("Code", shares: Array(repeating: 1, count: 10))
        let layout = fixture.layout()
        let renderer = Fixture.renderer(layout)
        let block = try XCTUnwrap(renderer.blockLayers[fixture.items[0].id])
        let bracket = try XCTUnwrap(self.bracket(in: block.root))
        let sign = try XCTUnwrap(
            Fixture.layers(in: block.root).compactMap { $0 as? CATextLayer }
                .first { $0.string as? String == "You’re here" }
        )
        let text = sign.convert(sign.bounds, to: block.root)
        let stroke = try XCTUnwrap(bracket.path).boundingBox
        XCTAssertFalse(text.intersects(stroke))
    }

    func testASeparateDwindleGapStillProducesTheOverviewSpacing() throws {
        let stage = try OverviewStage(self, rooms: [.dwindle(windows: 2)])
        let monitor = stage.monitors[0]
        let workspace = stage.workspaces[0]
        let metrics = try stage.layout().metrics
        let gap = CGFloat(stage.manager.gaps) + metrics.spacing * 2
        stage.controller.settings.dwindle.update(
            MonitorDwindleSettings(
                monitorName: monitor.name,
                monitorDisplayId: monitor.displayId,
                useGlobalGaps: false,
                innerGap: Double(gap)
            ), for: monitor
        )
        let engine = try XCTUnwrap(stage.controller.dwindleEngine)
        let area = stage.controller.insetWorkingFrame(for: monitor)
        stage.manager.withEngineMutationScope(in: workspace) {
            engine.settings.innerGap = gap
            _ = engine.calculateLayout(for: workspace, screen: area)
        }
        stage.overview.refreshCachedOverviewProjection(affectedWorkspaceIds: [workspace])
        let windows = try stage.section(0).windows.map(\.overviewFrame).sorted { $0.minX < $1.minX }
        XCTAssertEqual(windows.count, stage.handles[0].count)
        let left = try XCTUnwrap(windows.first), right = try XCTUnwrap(windows.last)
        XCTAssertEqual(right.minX - left.maxX, metrics.spacing, accuracy: rounding)
    }

    func testFullScreenCardsLeaveRoomForTheBlockHeaderInEitherOrientation() {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            let display = Fixture.display
            let geometry = OverviewLayoutGeometry(screenFrame: display, zoom: 1, orientation: orientation)
            let metrics = geometry.metrics
            let working = display.insetBy(dx: metrics.header, dy: metrics.header)
            let extent = geometry.extent(of: [working], workingFrame: working)
            let blocks = geometry.blocks(
                for: [geometry.axis.span(extent)],
                unitBreadth: orientation == .horizontal ? working.height : working.width,
                keeping: [], whileOpen: false
            )
            let placement = geometry.placement(in: blocks.frames[0], extent: extent, scale: blocks.scales[0])
            let frame = geometry.card(display, into: placement)
            XCTAssertTrue(placement.content.contains(frame), "\(frame) outside \(placement.content)")
        }
    }

    func testTheNewWorkspaceLabelFitsBesideAnEmptyWorkspaceOnASmallScreen() throws {
        var fixture = Fixture(screen: CGRect(x: 0, y: 0, width: 1280, height: 800))
        fixture.addEmpty()
        let layout = fixture.layout()
        let renderer = Fixture.renderer(layout)
        let control = renderer.newWorkspace.root
        for layer in try XCTUnwrap(control.sublayers) where layer is CATextLayer && !layer.isHidden {
            XCTAssertTrue(control.bounds.contains(layer.frame), "\(layer.frame) outside \(control.bounds)")
        }
    }

    func testNarrowVerticalTilesShowThePlusWhenTheWordCannotFit() throws {
        var fixture = Fixture(screen: CGRect(x: 0, y: 0, width: 800, height: 1280), orientation: .vertical)
        fixture.addNiri(shares: [1])
        fixture.addEmpty()
        fixture.addNiri(shares: [1])
        fixture.addNiri(shares: [1, 1])
        fixture.addNiri(shares: [1, 1])
        fixture.addEmpty()
        fixture.addEmpty()
        let control = Fixture.renderer(fixture.layout()).newWorkspace.root
        XCTAssertEqual(visibleTexts(in: control), ["+"])
    }

    func testTheTopFadeUpdatesAfterChangingAppearanceWhileHidden() {
        var fixture = Fixture()
        fixture.addNiri(shares: [1])
        var layout = fixture.layout(zoom: OverviewLayoutCalculator.closestZoom)
        let renderer = Fixture.renderer(layout)
        layout.scrollOffset.y = -layout.metrics.header
        renderer.placeTopBand(layout, style: .dark)
        XCTAssertEqual((renderer.topBand.colors as? [CGColor])?.last, OverviewRenderStyle.dark.topBand)
        layout.scrollOffset = .zero
        renderer.placeTopBand(layout, style: .light)
        XCTAssertTrue(renderer.topBand.isHidden)
        layout.scrollOffset.y = -layout.metrics.header
        renderer.placeTopBand(layout, style: .light)
        XCTAssertFalse(renderer.topBand.isHidden)
        XCTAssertEqual((renderer.topBand.colors as? [CGColor])?.last, OverviewRenderStyle.light.topBand)
    }

    func testChangingTheTargetUpdatesBothBordersWithoutRedrawingTheBracket() throws {
        var fixture = Fixture()
        let code = fixture.addNiri("Code", shares: [1, 1])
        let empty = fixture.addEmpty()
        var layout = fixture.layout()
        let renderer = Fixture.renderer(layout)
        let active = try XCTUnwrap(renderer.blockLayers[code])
        let destination = try XCTUnwrap(renderer.blockLayers[empty])
        let initial = active.root.borderColor
        let bracket = try XCTUnwrap(self.bracket(in: active.root))
        let original = try XCTUnwrap(bracket.path)
        let state = Fixture.renderState(for: layout)
        renderer.setDropTarget(.workspaceMove(workspaceId: code), in: &layout, state: state)
        XCTAssertEqual(active.root.borderColor, state.palette.selectedBorder)
        renderer.setDropTarget(.workspaceMove(workspaceId: empty), in: &layout, state: state)
        XCTAssertEqual(active.root.borderColor, initial)
        XCTAssertEqual(destination.root.borderColor, state.palette.selectedBorder)
        XCTAssertTrue(bracket.path === original)
    }

    func testShrinkingTheEmptyGroupsSurvivesAnotherProjection() {
        var fixture = Fixture(screen: CGRect(x: 0, y: 0, width: 1280, height: 800))
        for displays in [3, 3, 1, 3, 0, 0, 0, 1, 1, 0] {
            if displays == 0 { fixture.addEmpty() } else {
                fixture.addNiri(shares: Array(repeating: 1, count: displays))
            }
        }
        let opened = fixture.layout()
        let starts = OverviewLineMemory(starts: opened.lineStarts, isOpen: true)
        let searched = fixture.layout(query: "App", lines: starts)
        XCTAssertEqual(opened.workspaceSections.map(\.sectionFrame), searched.workspaceSections.map(\.sectionFrame))
    }

    func testAShortenedPathKeepsItsLastFolder() throws {
        XCTAssertEqual(OverviewCaptionLayer.shortPath(path), "Macintosh HD/…/Dependencies")
        XCTAssertEqual(OverviewCaptionLayer.shortPath("~/a/b/c/"), "~/…/c")
        XCTAssertNil(OverviewCaptionLayer.shortPath("Budget 2027"))
        XCTAssertNil(OverviewCaptionLayer.shortPath("OmniNull/OmniWM"))

        var fixture = Fixture()
        fixture.addNiri(shares: [0.5, 0.5, 0.5, 0.5])
        fixture.addNiri(shares: Array(repeating: 1, count: 3))
        let handle = fixture.allHandles[1]
        fixture.retitle(handle, to: path)
        let small = fixture.layout()
        let renderer = Fixture.renderer(small)
        XCTAssertTrue(
            Fixture.texts(in: try XCTUnwrap(renderer.windowLayers[handle]).root)
                .contains("Macintosh HD/…/Dependencies")
        )
        let large = fixture.layout(zoom: 3)
        renderer.updateLayout(large, state: Fixture.renderState(for: large), caretAnimated: false, update: .immediate)
        renderer.updatePresentation(large, state: Fixture.renderState(for: large))
        XCTAssertTrue(Fixture.texts(in: try XCTUnwrap(renderer.windowLayers[handle]).root).contains(path))
    }

    func testYoureHereMarksOnlyTheWorkspaceAndPartTheDisplayShows() throws {
        for scrolled: CGFloat in [0, 1] {
            var fixture = Fixture()
            fixture.addNiri("Code", shares: [0.5, 0.5, 0.5, 0.5], scrolledBy: scrolled)
            fixture.addNiri("Office", shares: [0.5, 0.5, 0.5, 0.5])
            let layout = fixture.layout()
            let renderer = Fixture.renderer(layout)
            let (here, other) = (layout.workspaceSections[0], layout.workspaceSections[1])
            let marked = try XCTUnwrap(renderer.blockLayers[here.workspaceId])
            XCTAssertEqual(visibleTexts(in: marked.root), ["You’re here"])
            XCTAssertEqual(visibleTexts(in: try XCTUnwrap(renderer.blockLayers[other.workspaceId]).root), [])

            let bracket = try XCTUnwrap(self.bracket(in: marked.root))
            let path = try XCTUnwrap(bracket.path).boundingBox.offsetBy(
                dx: here.sectionFrame.minX, dy: here.sectionFrame.minY
            )
            let shown = here.visibleFrame.insetBy(dx: -rounding, dy: 0)
            XCTAssertTrue((shown.minX ... shown.maxX).contains(path.minX))
            XCTAssertTrue((shown.minX ... shown.maxX).contains(path.maxX))
            XCTAssertGreaterThan(path.minY, here.contentFrame.maxY)
            let label = try XCTUnwrap(Fixture.layers(in: marked.header).compactMap { $0 as? CATextLayer }.first {
                $0.string as? String == "Code"
            })
            XCTAssertLessThan(label.convert(label.bounds, to: renderer.content).maxX, path.minX)
        }
    }

    func testAWorkspaceNameThatMovesAlongCoversWhatItPasses() throws {
        var fixture = Fixture()
        fixture.addNiri("Code", shares: Array(repeating: 0.5, count: 8))
        fixture.addNiri(shares: [0.5])
        var layout = fixture.layout(zoom: 3)
        let renderer = Fixture.renderer(layout)
        let block = try XCTUnwrap(renderer.blockLayers[fixture.items[0].id])
        XCTAssertNil(block.header.backgroundColor)
        XCTAssertEqual(visibleTexts(in: block.root), ["You’re here"])
        let label = try XCTUnwrap(Fixture.layers(in: block.root).first { $0 is CATextLayer })
        let place = label.convert(label.bounds, to: renderer.content)

        layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(
            CGPoint(x: place.midX - layout.areaFrame.minX, y: 0), layout: layout
        )
        XCTAssertEqual(layout.scrollOffset.x, place.midX - layout.areaFrame.minX, accuracy: rounding)
        XCTAssertNotEqual(renderer.scroll(to: layout, state: Fixture.renderState(for: layout)), .refused)
        XCTAssertEqual(block.header.backgroundColor, OverviewRenderStyle.dark.plate)
        XCTAssertEqual(visibleTexts(in: block.root), [])

        layout.scrollOffset = .zero
        XCTAssertNotEqual(renderer.scroll(to: layout, state: Fixture.renderState(for: layout)), .refused)
        XCTAssertNil(block.header.backgroundColor)
        XCTAssertEqual(visibleTexts(in: block.root), ["You’re here"])
    }

    func testTheZoomControlAlwaysLooksTheSame() throws {
        var fixture = Fixture()
        fixture.addNiri(shares: Array(repeating: 0.5, count: 8))
        func zoomItems(_ zoom: CGFloat) -> [OverviewControls.Item] {
            fixture.layout(zoom: zoom).controls.items.filter { if case .zoom = $0.control { true } else { false } }
        }
        let (everything, closer) = (zoomItems(1), zoomItems(2))
        XCTAssertEqual(everything.map(\.frame), closer.map(\.frame))
        XCTAssertEqual(everything.map(\.control), closer.map(\.control))
        XCTAssertEqual(everything.filter(\.isEnabled).map(\.control), [.zoom(.closer)])
        XCTAssertTrue(closer.allSatisfy(\.isEnabled))
        let layout = fixture.layout()
        for item in everything where !item.isEnabled {
            XCTAssertNil(layout.controls.item(at: item.frame.center))
        }
    }

    func testEveryControlFitsBesideTheSearchFieldOnNarrowDisplays() throws {
        for size in [
            CGSize(width: 800, height: 1_280), CGSize(width: 1_080, height: 1_920), CGSize(width: 1_280, height: 800),
            Fixture.display.size
        ] {
            var fixture = Fixture(screen: CGRect(origin: .zero, size: size))
            fixture.addNiri(shares: [0.5, 0.5, 0.5])
            for moving in [false, true] {
                let layout = fixture.layout()
                let items = OverviewControls(layout: layout, isMoving: moving).items
                let frames = items.map(\.frame) + [layout.searchBarFrame]
                XCTAssertEqual(items.map(\.control).filter { $0 == .move }.count, 1, "\(size)")
                for (index, frame) in frames.enumerated() {
                    XCTAssertTrue(layout.viewportFrame.contains(frame))
                    XCTAssertFalse(frames[..<index].contains { $0.insetBy(dx: rounding, dy: 0).intersects(frame) })
                }
            }
        }
    }

    func testWindowsMovedOutOfALongRowGetLargerPicturesAtOnce() async throws {
        for destinations in [[1, 2, 2], [1, 2, 3, 1, 2, 3], [4, 4, 4, 4]] {
            let stage = try OverviewStage(self, rooms: [
                .niri(windows: 7), .niri(windows: 0), .niri(windows: 0), .niri(windows: 0), .niri(windows: 0)
            ])
            for (handle, room) in zip(stage.handles[0], destinations) {
                let target = OverviewDragTarget.workspaceMove(workspaceId: stage.workspaces[room])
                XCTAssertNotNil(stage.overview.placeWindow(handle, at: target))
                await stage.settle()
            }
            let now = try smallestScale(stage)
            stage.projection.resetLayouts()
            stage.overview.prepareOpenState()
            let best = try smallestScale(stage)
            XCTAssertGreaterThanOrEqual(now, best * OverviewArrangement.keptShareOfBest - rounding, "\(destinations)")
        }
    }

    private func smallestScale(_ stage: OverviewStage) throws -> CGFloat {
        try XCTUnwrap(stage.layout().workspaceSections.filter { !$0.isEmpty }.map(\.contentScale).min())
    }

    private func visibleTexts(in root: CALayer) -> [String] {
        Fixture.layers(in: root).compactMap { layer in
            guard let text = layer as? CATextLayer, !Fixture.isHidden(text) else { return nil }
            return text.string as? String
        }
    }

    private func bracket(in root: CALayer) -> CAShapeLayer? {
        Fixture.layers(in: root).compactMap { $0 as? CAShapeLayer }.first { !$0.isHidden && $0.path != nil }
    }

    private var rounding: CGFloat {
        .rounding(operations: 64, at: Fixture.display.width * 10)
    }
}
