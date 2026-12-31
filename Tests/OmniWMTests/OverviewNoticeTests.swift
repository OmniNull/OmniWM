// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewNoticeTests: XCTestCase {
    func testAMoveSaysWhereItWentAndUndoSaysWhereItIsBack() async throws {
        let stage = try OverviewStage(self, rooms: [.niri(windows: 2), .dwindle(windows: 1)])
        let overview = stage.overview, moved = stage.handles[0][0]
        overview.windowSession.createWindows(controller: overview, monitors: stage.monitors, palette: .default)
        overview.windowSession.updateWindowDisplays(state: .open, update: .immediate)
        defer { overview.windowSession.closeWindows() }
        let view = try view(of: stage)
        let title = try XCTUnwrap(stage.layout().window(for: moved)).title
        let target = OverviewDragTarget.dwindleInsert(
            workspaceId: stage.workspaces[1], targetHandle: stage.handles[1][0], direction: .left
        )

        overview.announce(try XCTUnwrap(overview.placeWindow(moved, at: target)))
        await stage.settle()
        XCTAssertEqual(
            view.layerRenderer.notice.notice,
            OverviewNotice(text: "\(title) is now in 2.", offersUndo: true)
        )

        var undone = 0
        view.onUndo = { undone += 1 }
        let button = try XCTUnwrap(
            OverviewMapFixture.layers(in: view.layerRenderer.notice.root)
                .compactMap { $0 as? CATextLayer }.first { $0.string as? String == OverviewNoticeLayer.undoLabel }
        )
        let point = button.convert(button.bounds.center, to: view.layerRenderer.root)
        view.mouseDown(with: try OverviewMapFixture.mouse(
            .leftMouseDown,
            at: point,
            in: try XCTUnwrap(view.window as? NSPanel)
        ))
        XCTAssertEqual(undone, 1)

        overview.stepBack(redo: false)
        await stage.settle()
        XCTAssertEqual(view.layerRenderer.notice.notice?.text, "\(title) is back in 1.")
        XCTAssertFalse(view.layerRenderer.notice.offersUndo(at: point))
        overview.stepBack(redo: false)
        XCTAssertEqual(view.layerRenderer.notice.notice?.text, "There’s nothing to take back.")
        overview.stepBack(redo: true)
        await stage.settle()
        XCTAssertEqual(view.layerRenderer.notice.notice?.text, "\(title) is now in 2.")
    }

    func testANoticeStaysOnTheDisplayAndIsGoneByItself() throws {
        for width: CGFloat in [700, 2_560] {
            let layout = OverviewMapFixture(screen: CGRect(x: 0, y: 0, width: width, height: 1_440)).layout()
            let layer = OverviewNoticeLayer()
            let text = String(repeating: "A very long title ", count: 12)
            layer.show(
                OverviewNotice(text: text, offersUndo: true),
                layout: layout,
                palette: .default,
                contentsScale: 2
            )

            XCTAssertTrue(layout.viewportFrame.contains(layer.root.frame))
            XCTAssertEqual(layer.root.opacity, 0)
            XCTAssertEqual(layer.root.animationKeys()?.count, 1)
        }
    }

    private func view(of stage: OverviewStage) throws -> OverviewView {
        let window = try XCTUnwrap(stage.overview.windowSession.primaryOverviewWindow())
        return try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? OverviewView }.first)
    }
}
