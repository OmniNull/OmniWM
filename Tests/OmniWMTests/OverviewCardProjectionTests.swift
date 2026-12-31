// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewCardProjectionTests: XCTestCase {
    func testPreviewRemainsTopAlignedAsCaptionGrowsAndShrinks() throws {
        var fixture = OverviewMapFixture()
        let room = fixture.addNiri(shares: [0.5, 0.5])
        var layout = fixture.layout()
        layout.settleRestFrames(anchorWorkspaceId: room)
        let renderer = OverviewMapFixture.renderer(layout)
        let item = try XCTUnwrap(layout.allWindows.first)
        let card = try XCTUnwrap(renderer.windowLayers[item.handle])
        let picture = try XCTUnwrap(card.thumbnail.superlayer)
        let size = item.originalFrame.size
        let preview = try makeOverviewPreviewFrame(width: Int(size.width), height: Int(size.height))
        renderer.updatePreview(preview, for: item.handle, animated: false)
        XCTAssertFalse(item.isCompact(layout.metrics))
        let half: Double = 0.5
        for progress in [0, half, 1, half, 0] {
            let state = OverviewRenderState(
                searchQuery: "", selectedWindowHandle: nil, hoveredWindowHandle: nil,
                closeButtonHovered: false, progress: progress, bounds: layout.viewportFrame, palette: .default
            )
            renderer.updatePresentation(layout, state: state)
            let frame = item.interpolatedFrame(progress: progress)
            XCTAssertEqual(card.root.frame, frame)
            XCTAssertEqual(card.root.opacity, 1)
            XCTAssertEqual(picture.frame.minY, progress * state.metrics.caption)
            XCTAssertEqual(picture.frame.maxY, frame.height)
            XCTAssertEqual(card.thumbnail.frame.maxY, picture.bounds.maxY)
            XCTAssertEqual(card.thumbnail.frame.height, frame.width * size.height / size.width)
        }
    }

    func testMovingOnlyTheOutlineUpdatesTheLabelAndRemovesTheOldMark() throws {
        var fixture = OverviewMapFixture()
        let source = fixture.addNiri(shares: [0.5, 0.5])
        fixture.addDwindle(tiles: [CGRect(x: 0, y: 0, width: 1, height: 1)])
        let layout = fixture.layout()
        let handle = try XCTUnwrap(fixture.allHandles.first)
        let monitor = try XCTUnwrap(fixture.monitorId)
        let item = try XCTUnwrap(layout.window(for: handle))
        let places = OverviewPlacements(layout: layout, draggedHandle: handle, sourceWorkspaceId: source)
        let view = OverviewView(frame: layout.viewportFrame)
        view.moving = OverviewMoveState(handle: handle, title: item.title, appIcon: nil, monitorId: monitor)
        view.updateLayout(layout, state: .open, searchQuery: "", selectedWindowHandle: handle)
        view.updateLayer()
        let renderer = view.layerRenderer
        for place in places.places where layout.dropMark(for: place.target) != nil {
            view.moving?.place = place
            view.updateDropTarget(place.target)
            XCTAssertEqual(view.layout.dragTarget, place.target)
            XCTAssertNotNil(renderer.dropTarget.path)
            XCTAssertFalse(renderer.placeLabel.root.isHidden)
            XCTAssertNil(renderer.reflowTransition)
        }
        view.updateDropTarget(nil)
        XCTAssertNil(renderer.dropTarget.path)
        XCTAssertTrue(renderer.placeLabel.root.isHidden)
    }

    func testOrderAndMembershipAfterSwappingRemovingAndReturning() throws {
        var fixture = OverviewMapFixture()
        fixture.addNiri(shares: [0.5, 0.5])
        fixture.addDwindle(tiles: [CGRect(x: 0, y: 0, width: 1, height: 1)])
        var layout = fixture.layout()
        let renderer = OverviewMapFixture.renderer(layout)
        var sections = layout.workspaceSections
        let original = sections
        let first = try XCTUnwrap(fixture.allHandles.first)
        let card = try XCTUnwrap(renderer.windowLayers[first])
        let parent = try XCTUnwrap(card.root.superlayer)
        let state = OverviewMapFixture.renderState(for: layout)
        func check() {
            layout.replaceWorkspaceSections(sections)
            renderer.updateLayout(layout, state: state, caretAnimated: false)
            XCTAssertTrue(renderer.windowLayers[first] === card)
            XCTAssertEqual(Set(renderer.blockLayers.keys), Set(sections.map(\.workspaceId)))
            let handles = sections.flatMap { $0.windows.map(\.handle) }
            XCTAssertEqual(Set(renderer.windowLayers.keys), Set(handles))
            XCTAssertEqual(parent.sublayers, handles.compactMap { renderer.windowLayers[$0]?.root })
        }
        check()
        sections.reverse()
        sections[1].windows.reverse()
        check()
        sections.removeFirst()
        sections[0].windows.removeFirst()
        check()
        sections = original
        check()
    }
}
