// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewNoticeTests: XCTestCase {
    func testOverviewAlwaysSaysWhyItShowsIconsUnlessTheOfferWasDeclined() {
        for declined in [true, false] {
            for practicing in [true, false] {
                func notice(_ answer: PrivacyAnswer) -> OverviewNotice? {
                    .aboutPictures(answer, whilePracticing: practicing, offerDeclined: declined)
                }
                XCTAssertNil(notice(.granted))
                for (answer, offer) in [
                    (PrivacyAnswer.unknown, OverviewNotice.pictures), (.denied, .pictures),
                    (.afterRestart, .picturesAfterRestart)
                ] {
                    let shown = notice(answer)
                    XCTAssertEqual(shown?.text, practicing || !declined ? offer.text : nil, "\(answer)")
                    XCTAssertEqual(shown?.buttons, practicing ? [] : declined ? nil : offer.buttons, "\(answer)")
                    XCTAssertNotEqual(shown?.stays, false, "\(answer)")
                }
            }
        }
    }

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
            OverviewNotice(text: "\(title) is now in 2.", buttons: [.undo])
        )

        var pressed: [OverviewNotice.Button] = []
        view.onNoticeButton = { pressed.append($0) }
        let point = try press(.undo, in: view)
        XCTAssertEqual(pressed, [.undo])

        overview.stepBack(redo: false)
        await stage.settle()
        XCTAssertEqual(view.layerRenderer.notice.notice?.text, "\(title) is back in 1.")
        XCTAssertNil(view.layerRenderer.notice.button(at: point))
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
                OverviewNotice(text: text, buttons: [.undo]),
                layout: layout,
                palette: .default,
                contentsScale: 2
            )

            XCTAssertTrue(layout.viewportFrame.contains(layer.root.frame))
            XCTAssertEqual(layer.root.opacity, 0)
            XCTAssertEqual(layer.root.animationKeys()?.count, 1)
        }
    }

    func testMissingPicturesAreOfferedUntilSomeoneSaysNo() throws {
        let stage = try OverviewStage(self, rooms: [.niri(windows: 2)])
        var asked = 0, isMissing = true
        var environment = OverviewEnvironment()
        environment.frontmostApplicationPID = { nil }
        environment.activateOmniWM = {}
        environment.addLocalEventMonitor = { _, _ in nil }
        environment.schedulePostCloseHandoff = { _ in }
        environment.windowTitle = { _ in "Window" }
        environment.picturesNotice = {
            isMissing && !$0.settings.runtimeState.previewsOfferDeclined ? .pictures : nil
        }
        environment.askForPictures = { _ in asked += 1 }
        let controller = stage.controller
        let overview = OverviewController(
            wmController: controller, motionPolicy: controller.motionPolicy, environment: environment,
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        func shown() throws -> OverviewView {
            let window = try XCTUnwrap(overview.windowSession.primaryOverviewWindow())
            return try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? OverviewView }.first)
        }

        overview.open()
        var view = try shown()
        XCTAssertEqual(view.layerRenderer.notice.notice, .pictures)
        XCTAssertEqual(view.layerRenderer.notice.root.opacity, 1)
        try press(.pictures, in: view)
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(overview.isOpen)

        overview.open()
        view = try shown()
        let placement = OverviewNotice(text: "Mail moved.", buttons: [.undo])
        overview.windowSession.show(placement)
        overview.resumeOpening()
        overview.onAnimationComplete(state: .open)
        XCTAssertEqual(view.layerRenderer.notice.notice, placement)
        overview.dismiss(animated: false)

        overview.open()
        view = try shown()
        try press(.notNow, in: view)
        XCTAssertTrue(controller.settings.runtimeState.previewsOfferDeclined)
        XCTAssertNil(view.layerRenderer.notice.notice)
        XCTAssertEqual(view.layerRenderer.notice.root.opacity, 0)
        XCTAssertTrue(overview.isOpen)
        overview.dismiss(animated: false)

        overview.open()
        XCTAssertNil(try shown().layerRenderer.notice.notice)
        overview.dismiss(animated: false)

        controller.settings.runtimeState.previewsOfferDeclined = false
        isMissing = false
        overview.open()
        XCTAssertNil(try shown().layerRenderer.notice.notice)
        overview.dismiss(animated: false)
        XCTAssertEqual(asked, 1)
    }

    @discardableResult
    private func press(_ button: OverviewNotice.Button, in view: OverviewView) throws -> CGPoint {
        let label = try XCTUnwrap(
            OverviewMapFixture.layers(in: view.layerRenderer.notice.root)
                .compactMap { $0 as? CATextLayer }.first { $0.string as? String == button.rawValue }
        )
        let point = label.convert(label.bounds.center, to: view.layerRenderer.root)
        view.mouseDown(with: try OverviewMapFixture.mouse(
            .leftMouseDown, at: point, in: try XCTUnwrap(view.window as? NSPanel)
        ))
        return point
    }

    private func view(of stage: OverviewStage) throws -> OverviewView {
        let window = try XCTUnwrap(stage.overview.windowSession.primaryOverviewWindow())
        return try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? OverviewView }.first)
    }
}
