// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

final class OverviewStructuralMotionTests: XCTestCase {
    @MainActor
    func testStructuralUpdateAnimatesFromDisplayedGeometryAndCommitsDestination() throws {
        let fixture = Fixture()
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let start = card.root.position
        let destination = fixture.layout(x: 330, width: 250)

        fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .structural)

        let animation = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CASpringAnimation)
        XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue, start)
        XCTAssertEqual(card.root.frame, destination.window(for: fixture.handle)?.overviewFrame)
        XCTAssertEqual(animation.damping, 2 * sqrt(animation.stiffness * animation.mass))
        XCTAssertTrue(fixture.renderer.isReflowing)
        XCTAssertNil(fixture.renderer.activeTransition)
    }

    @MainActor
    func testRetargetBeforeFirstCompositorCommitRetainsInitialDisplayedPosition() throws {
        let fixture = Fixture()
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let start = card.root.position
        fixture.renderer.updateLayout(
            fixture.layout(x: 330),
            state: fixture.state,
            caretAnimated: false,
            update: .structural
        )
        fixture.renderer.updateLayout(
            fixture.layout(x: 460),
            state: fixture.state,
            caretAnimated: false,
            update: .structural
        )

        let animation = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CASpringAnimation)
        XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue, start)
        XCTAssertEqual((animation.toValue as? NSValue)?.pointValue, card.root.position)
        XCTAssertTrue(card.root.position.x.isFinite)
    }

    @MainActor
    func testPreservedLayoutHoverAndPreviewDoNotRestartCardMotion() throws {
        let fixture = Fixture()
        let layout = fixture.layout(x: 330, width: 250)
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        let before = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CASpringAnimation)
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false)
        fixture.renderer.updatePresentation(layout, state: fixture.state)
        fixture.renderer.updateHover(from: nil, layout: layout, state: fixture.state)
        fixture.renderer.updatePreview(try makeOverviewPreviewFrame(), for: fixture.handle)

        let after = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CASpringAnimation)
        XCTAssertEqual(after.beginTime, before.beginTime)
        XCTAssertEqual(after.duration, before.duration)
        XCTAssertEqual((after.fromValue as? NSValue)?.pointValue, (before.fromValue as? NSValue)?.pointValue)
        XCTAssertTrue(fixture.renderer.isReflowing)
    }

    @MainActor
    func testImmediateUpdateAndReduceMotionCancelStructuralMotion() throws {
        for reduceMotion in [false, true] {
            let fixture = Fixture()
            let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
            let layout = fixture.layout(x: 330)
            fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
            fixture.renderer.updateLayout(
                layout,
                state: fixture.state,
                caretAnimated: false,
                update: reduceMotion ? .preserve : .immediate,
                animationsEnabled: !reduceMotion
            )
            fixture.renderer.updatePresentation(layout, state: fixture.state)

            XCTAssertFalse(fixture.renderer.isReflowing)
            XCTAssertNil(card.root.animation(forKey: "overview.position"))
            XCTAssertEqual(card.root.frame, layout.window(for: fixture.handle)?.overviewFrame)
        }
    }

    @MainActor
    func testIncomingCardFadesAtDestinationWithoutFlyingAcrossDisplays() throws {
        let fixture = Fixture()
        let handle = WindowHandle(id: WindowToken(pid: 2, windowId: 2))
        let layout = fixture.layout(x: 330, handle: handle)
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        let card = try XCTUnwrap(fixture.renderer.windowLayers[handle])
        let fade = try XCTUnwrap(card.root.animation(forKey: "overview.opacity") as? CASpringAnimation)

        XCTAssertEqual((fade.fromValue as? NSNumber)?.floatValue, 0)
        XCTAssertEqual((fade.toValue as? NSNumber)?.floatValue, 1)
        XCTAssertNil(card.root.animation(forKey: "overview.position"))
        XCTAssertNil(card.root.animation(forKey: "overview.bounds"))
        XCTAssertEqual(card.root.frame, layout.window(for: handle)?.overviewFrame)
        XCTAssertNil(fixture.renderer.windowLayers[fixture.handle])
    }

    @MainActor
    func testAFloatingWindowStaysClippedToItsBlockWhileItMoves() throws {
        let fixture = Fixture()
        let initial = fixture.layout(x: 60, floating: true)
        fixture.renderer.updateLayout(initial, state: fixture.state, caretAnimated: false, update: .immediate)
        fixture.renderer.updatePresentation(initial, state: fixture.state)
        let layout = fixture.layout(x: 430, width: 230, floating: true)
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let mask = try XCTUnwrap(card.root.mask)
        let displayed = OverviewLayerMotion.displayedFrame(of: mask)
            .offsetBy(dx: card.displayedFrame.minX, dy: card.displayedFrame.minY)

        XCTAssertEqual(displayed, fixture.block)
        XCTAssertEqual(mask.frame.offsetBy(dx: card.root.frame.minX, dy: card.root.frame.minY), fixture.block)
    }

    @MainActor
    func testTabControlMovesAndHitsWithItsClippedCard() throws {
        let fixture = Fixture()
        var initial = fixture.layout(x: 70, tabbed: true)
        initial.scrollOffset = CGPoint(x: 0, y: 40)
        fixture.renderer.updateLayout(initial, state: fixture.state, caretAnimated: false)
        fixture.renderer.updatePresentation(initial, state: fixture.state)
        let oldControl = try XCTUnwrap(initial.tabControls(for: initial.workspaceSections[0]).first)
        let controlLayer = try XCTUnwrap(fixture.renderer.tabControlLayers[fixture.handle])
        let displayedFrame = oldControl.frame.offsetBy(dx: 0, dy: -initial.scrollOffset.y)
        let point = CGPoint(x: displayedFrame.midX, y: displayedFrame.midY)
        var destination = fixture.layout(x: 330, tabbed: true)
        destination.scrollOffset = CGPoint(x: 0, y: 140)
        fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .structural)

        XCTAssertTrue(fixture.renderer.tabControlLayers[fixture.handle] === controlLayer)
        let hit = try XCTUnwrap(fixture.renderer.tabControl(at: point, layout: destination))
        XCTAssertEqual(hit.frame, displayedFrame)
        XCTAssertTrue(hit.handle === fixture.handle)
        XCTAssertNil(fixture.renderer.tabControl(at: CGPoint(x: 400, y: point.y), layout: destination))
        let frozen = fixture.renderer.freezingReflow(in: destination)
        fixture.renderer.cancelAnimation()
        fixture.renderer.updatePresentation(frozen, state: fixture.state)
        XCTAssertEqual(fixture.renderer.tabControl(at: point, layout: frozen)?.frame, displayedFrame)
    }

    @MainActor
    func testRenderedChevronsKeepTheirHitTargetsWhileControlResizesAndFreezes() throws {
        for shrinking in [true, false] {
            let fixture = Fixture()
            var initial = fixture.layout(x: shrinking ? 330 : 400, tabbed: true)
            initial.scrollOffset = CGPoint(x: 0, y: 40)
            fixture.renderer.updateLayout(initial, state: fixture.state, caretAnimated: false, update: .immediate)
            fixture.renderer.updatePresentation(initial, state: fixture.state)
            let expected = try XCTUnwrap(initial.tabControls(for: initial.workspaceSections[0]).first)
            var destination = fixture.layout(x: shrinking ? 400 : 330, tabbed: true)
            destination.scrollOffset = CGPoint(x: 0, y: 60)
            fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .structural)
            let control = try XCTUnwrap(fixture.renderer.tabControlLayers[fixture.handle])
            let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
            for _ in 0 ..< 2 {
                for symbol in ["‹", "›"] {
                    let text = try XCTUnwrap(
                        control.sublayers?.compactMap { $0 as? CATextLayer }
                            .first { $0.string as? String == symbol }
                    )
                    let glyph = OverviewLayerMotion.displayedFrame(of: text)
                    let frame = OverviewLayerMotion.displayedFrame(of: control)
                    let content = OverviewLayerMotion.displayedFrame(of: fixture.renderer.content)
                    let point = CGPoint(
                        x: content.minX + card.displayedFrame.minX + frame.minX + glyph.midX,
                        y: content.minY + card.displayedFrame.minY + frame.minY + glyph.midY
                    )
                    let hit = try XCTUnwrap(fixture.renderer.tabControl(at: point, layout: destination))
                    XCTAssertEqual(
                        hit.steppedHandle(at: point),
                        symbol == "‹" ? expected.previousHandle : expected.nextHandle
                    )
                }
                destination = fixture.renderer.freezingReflow(in: destination)
                fixture.renderer.cancelAnimation()
                fixture.renderer.updatePresentation(destination, state: fixture.state)
            }
        }
    }

    @MainActor
    func testInteractiveTakeoverFreezesDisplayedOverviewEndpoint() throws {
        let fixture = Fixture()
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let displayed = card.root.frame
        let layout = fixture.layout(x: 330, width: 250)
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        let frozen = fixture.renderer.freezingReflow(in: layout)
        fixture.renderer.cancelAnimation()
        fixture.renderer.updatePresentation(frozen, state: fixture.state)

        XCTAssertEqual(card.root.frame, displayed)
        XCTAssertEqual(frozen.window(for: fixture.handle)?.overviewFrame, displayed)
        XCTAssertFalse(fixture.renderer.isReflowing)
        let interactive = fixture.state(progress: 0.5)
        fixture.renderer.updatePresentation(frozen, state: interactive)
        XCTAssertEqual(card.root.frame, frozen.window(for: fixture.handle)?.interpolatedFrame(progress: 0.5))
    }

    @MainActor
    func testStructuralScrollRetargetAndGestureFreezeKeepScreenPosition() throws {
        let fixture = Fixture()
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let start = card.root.frame
        var layout = fixture.layout(x: 330)
        layout.scrollOffset = CGPoint(x: 0, y: 140)
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        let displayedContent = OverviewLayerMotion.displayedFrame(of: fixture.renderer.content)
        let displayedCard = card.displayedFrame.offsetBy(dx: displayedContent.minX, dy: displayedContent.minY)

        XCTAssertEqual(displayedCard, start)
        XCTAssertEqual(
            fixture.renderer.windowHit(at: CGPoint(x: 150, y: 150), layout: layout)?.window.handle,
            fixture.handle
        )
        let chromePoint = fixture.renderer.layoutPoint(at: CGPoint(x: 150, y: 320), layout: layout)
        XCTAssertEqual(layout.workspaceSection(at: chromePoint)?.workspaceId, fixture.workspaceId)
        let frozen = fixture.renderer.freezingReflow(in: layout)
        XCTAssertEqual(frozen.scrollOffset, .zero)
        fixture.renderer.cancelAnimation()
        fixture.renderer.updatePresentation(frozen, state: fixture.state)
        XCTAssertEqual(card.root.frame, start)
        XCTAssertEqual(fixture.renderer.content.frame.minY, 0)
    }

    @MainActor
    func testStructuralScrollKeepsCardsAndChromeVisibleAlongPresentationPath() throws {
        let fixture = Fixture()
        var layout = fixture.layout(x: 70)
        layout.scrollOffset = CGPoint(x: 0, y: -500)
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let block = try XCTUnwrap(fixture.renderer.blockLayers[fixture.workspaceId]).root

        XCTAssertFalse(card.root.isHidden)
        XCTAssertFalse(block.isHidden)
        XCTAssertTrue(
            fixture.renderer.visibleContentRect(for: layout, state: fixture.state)
                .contains(card.displayedFrame)
        )
    }

    @MainActor
    func testCloseSpringStartsFromReflowPresentation() throws {
        let fixture = Fixture()
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let displayed = card.root.position
        let layout = fixture.layout(x: 330, width: 250)
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        let item = try XCTUnwrap(layout.window(for: fixture.handle))
        let close = OverviewNativeTransition(generation: 1, startTime: CACurrentMediaTime(), from: 1, to: 0)
        let state = fixture.state(progress: 0)
        card.updateGeometry(item, frame: item.originalFrame, state: state, transition: close, replacing: true)

        let animation = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CASpringAnimation)
        XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue, displayed)
        XCTAssertEqual(card.root.frame, item.originalFrame)
    }

    @MainActor
    func testNativeCompletionAndRemovalEndReflowWithoutScheduledWork() throws {
        let fixture = Fixture()
        let layout = fixture.layout(x: 330)
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        fixture.renderer.updateLayout(layout, state: fixture.state, caretAnimated: false, update: .structural)
        card.cancelAnimation()
        for layer in fixture.renderer.chromeMotionLayers { OverviewLayerMotion.remove(from: layer) }
        XCTAssertFalse(fixture.renderer.isReflowing)
        fixture.renderer.updatePresentation(layout, state: fixture.state)
        XCTAssertNil(card.root.animation(forKey: "overview.position"))
        fixture.renderer.updateLayout(
            fixture.layout(x: 460),
            state: fixture.state,
            caretAnimated: false,
            update: .structural
        )
        fixture.renderer.updateLayout(.init(), state: fixture.state, caretAnimated: false, update: .immediate)
        XCTAssertFalse(fixture.renderer.isReflowing)
        XCTAssertTrue(fixture.renderer.windowLayers.isEmpty)
        XCTAssertNil(card.root.superlayer)
    }

    @MainActor
    func testReducedMotionFinishesAndDisablesPreviewReveal() throws {
        let fixture = Fixture()
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        fixture.renderer.updatePreview(try makeOverviewPreviewFrame(), for: fixture.handle)
        XCTAssertNotNil(card.thumbnail.animation(forKey: "overview.previewReveal"))
        fixture.renderer.updateLayout(
            fixture.layout(x: 70), state: fixture.state, caretAnimated: false, animationsEnabled: false
        )
        XCTAssertNil(card.thumbnail.animation(forKey: "overview.previewReveal"))
        fixture.renderer.updatePreview(nil, for: fixture.handle)
        fixture.renderer.updatePreview(try makeOverviewPreviewFrame(), for: fixture.handle)
        XCTAssertNil(card.thumbnail.animation(forKey: "overview.previewReveal"))
    }

    @MainActor
    func testViewportEntrySlidesAnExistingCardWithoutStructuralArrivalFade() throws {
        let fixture = Fixture()
        let initial = fixture.layout(x: 900)
        fixture.renderer.updateLayout(initial, state: fixture.state, caretAnimated: false, update: .immediate)
        fixture.renderer.updatePresentation(initial, state: fixture.state)
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        XCTAssertTrue(card.root.isHidden)
        fixture.renderer.updateLayout(
            fixture.layout(x: 150), state: fixture.state, caretAnimated: false, update: .viewport
        )
        let motion = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CABasicAnimation)
        XCTAssertEqual(
            (motion.fromValue as? NSValue)?.pointValue.x,
            initial.window(for: fixture.handle)?.overviewFrame.midX
        )
        XCTAssertFalse(card.root.isHidden)
        XCTAssertNil(card.root.animation(forKey: "overview.opacity"))
    }

    @MainActor
    func testViewportRetargetPreservesHitsAndCloseStartsAtDisplayedPosition() throws {
        let fixture = Fixture()
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
        let start = card.root.position
        var destination = fixture.layout(x: 330)
        destination.scrollOffset = CGPoint(x: 0, y: 100)
        fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .viewport)
        destination = fixture.layout(x: 200)
        destination.scrollOffset = CGPoint(x: 0, y: 40)
        fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .viewport)
        let motion = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CABasicAnimation)
        XCTAssertEqual((motion.fromValue as? NSValue)?.pointValue, start)
        XCTAssertEqual(
            fixture.renderer.windowHit(at: CGPoint(x: 150, y: 150), layout: destination)?.window.handle,
            fixture.handle
        )
        let frozen = fixture.renderer.freezingReflow(in: destination)
        XCTAssertEqual(frozen.scrollOffset, .zero)
        XCTAssertEqual(frozen.window(for: fixture.handle)?.overviewFrame, card.displayedFrame)
        let close = OverviewNativeTransition(generation: 2, startTime: CACurrentMediaTime(), from: 1, to: 0)
        let item = try XCTUnwrap(destination.window(for: fixture.handle))
        card.updateGeometry(
            item,
            frame: item.originalFrame,
            state: fixture.state(progress: 0),
            transition: close,
            replacing: true
        )
        let closing = try XCTUnwrap(card.root.animation(forKey: "overview.position") as? CABasicAnimation)
        XCTAssertEqual((closing.fromValue as? NSValue)?.pointValue, start)
    }

    @MainActor
    func testABlockGrowsAndMovesWithItsWindows() throws {
        let fixture = Fixture()
        let small = CGRect(x: 100, y: 100, width: 300, height: 250)
        let initial = fixture.layout(x: 120, width: 160, block: small)
        fixture.renderer.updateLayout(initial, state: fixture.state, caretAnimated: false, update: .immediate)
        fixture.renderer.updatePresentation(initial, state: fixture.state)
        let block = try XCTUnwrap(fixture.renderer.blockLayers[fixture.workspaceId])
        for target in [CGRect(x: 60, y: 80, width: 500, height: 300), CGRect(x: 200, y: 90, width: 420, height: 280)] {
            let destination = fixture.layout(x: target.minX + 20, block: target)
            fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .viewport)

            XCTAssertTrue(fixture.renderer.blockLayers[fixture.workspaceId] === block)
            XCTAssertEqual(OverviewLayerMotion.displayedFrame(of: block.root), small)
            XCTAssertEqual(block.root.frame, target)
            let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle])
            for layer in [block.root, card.root] {
                let spring = try XCTUnwrap(layer.animation(forKey: "overview.position") as? CASpringAnimation)
                let frequency = CGFloat(2 * Double.pi / OverviewNativeTransition.response)
                XCTAssertEqual(spring.stiffness, frequency * frequency)
                XCTAssertEqual(spring.damping, 2 * sqrt(spring.stiffness * spring.mass))
            }
        }
    }

    @MainActor
    func testTakingOverMidwayFreezesBlocksAndWindowsTogether() throws {
        let fixture = Fixture()
        let initial = fixture.layout(x: 120)
        let destination = fixture.layout(x: 410, width: 240, block: CGRect(x: 380, y: 80, width: 300, height: 300))
        fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .viewport)
        let block = try XCTUnwrap(fixture.renderer.blockLayers[fixture.workspaceId]).root
        let card = try XCTUnwrap(fixture.renderer.windowLayers[fixture.handle]).root
        let shownBlock = CGRect(x: 220, y: 90, width: 350, height: 275)
        let shownCard = CGRect(x: 265, y: 120, width: 220, height: 180)
        setDisplayedFrame(shownBlock, on: block)
        setDisplayedFrame(shownCard, on: card)

        let frozen = fixture.renderer.freezingReflow(in: destination)
        fixture.renderer.cancelAnimation()

        XCTAssertEqual(frozen.window(for: fixture.handle)?.overviewFrame, shownCard)
        XCTAssertEqual(block.frame, shownBlock)
        XCTAssertFalse(fixture.renderer.isReflowing)
        for layer in [block, card] {
            XCTAssertNil(layer.animation(forKey: "overview.position"))
            XCTAssertNil(layer.animation(forKey: "overview.bounds"))
        }
        XCTAssertEqual(initial.workspaceSections.count, frozen.workspaceSections.count)
    }

    @MainActor
    private func setDisplayedFrame(_ frame: CGRect, on layer: CALayer) {
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: CGPoint(x: frame.midX, y: frame.midY))
        position.toValue = NSValue(point: layer.position)
        layer.add(position, forKey: "overview.position")
        let bounds = CABasicAnimation(keyPath: "bounds")
        bounds.fromValue = NSValue(rect: CGRect(origin: .zero, size: frame.size))
        bounds.toValue = NSValue(rect: layer.bounds)
        layer.add(bounds, forKey: "overview.bounds")
    }

    @MainActor
    func testBlockMotionEndsForImmediateAndReducedMotionUpdatesAndWithItsWorkspace() throws {
        for reducedMotion in [false, true] {
            let fixture = Fixture()
            let destination = fixture.layout(x: 270, block: CGRect(x: 250, y: 80, width: 300, height: 300))
            fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .viewport)
            let block = try XCTUnwrap(fixture.renderer.blockLayers[fixture.workspaceId])
            XCTAssertTrue(fixture.renderer.isReflowing)
            fixture.renderer.updateLayout(
                destination, state: fixture.state, caretAnimated: false,
                update: reducedMotion ? .preserve : .immediate, animationsEnabled: !reducedMotion
            )

            XCTAssertFalse(fixture.renderer.isReflowing)
            for layer in block.motionLayers { XCTAssertNil(layer.animation(forKey: "overview.position")) }
            XCTAssertEqual(block.root.frame, destination.workspaceSections[0].sectionFrame)
            fixture.renderer.updateLayout(.init(), state: fixture.state, caretAnimated: false, update: .immediate)
            XCTAssertTrue(fixture.renderer.blockLayers.isEmpty)
            XCTAssertNil(block.root.superlayer)
            XCTAssertNil(block.header.superlayer)
        }
    }

    @MainActor
    func testMotionOfBlocksAloneKeepsTheMovementAliveUntilItEnds() throws {
        let fixture = Fixture()
        let destination = fixture.layout(x: 70, block: CGRect(x: 60, y: 80, width: 500, height: 300))
        fixture.renderer.updateLayout(destination, state: fixture.state, caretAnimated: false, update: .viewport)
        for card in fixture.renderer.windowLayers.values { card.cancelAnimation() }
        XCTAssertTrue(fixture.renderer.isReflowing)
        for layer in fixture.renderer.chromeMotionLayers { OverviewLayerMotion.remove(from: layer) }
        XCTAssertFalse(fixture.renderer.isReflowing)
        fixture.renderer.updatePresentation(destination, state: fixture.state)
        XCTAssertNil(fixture.renderer.reflowTransition)
    }

    @MainActor
    private struct Fixture {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let tabHandle = WindowHandle(id: WindowToken(pid: 1, windowId: 2))
        let workspaceId = UUID()
        let renderer = OverviewLayerRenderer()
        let block = CGRect(x: 100, y: 100, width: 400, height: 250)
        let state = OverviewRenderState(
            searchQuery: "",
            selectedWindowHandle: nil,
            hoveredWindowHandle: nil,
            closeButtonHovered: false,
            progress: 1,
            bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
            palette: .default
        )

        init() {
            let layout = layout(x: 70)
            renderer.updateLayout(layout, state: state, caretAnimated: false)
            renderer.updatePresentation(layout, state: state)
        }

        func state(progress: Double) -> OverviewRenderState {
            OverviewRenderState(
                searchQuery: state.searchQuery,
                selectedWindowHandle: state.selectedWindowHandle,
                hoveredWindowHandle: state.hoveredWindowHandle,
                closeButtonHovered: state.closeButtonHovered,
                progress: progress,
                bounds: state.bounds,
                palette: state.palette
            )
        }

        func layout(
            x: CGFloat,
            y: CGFloat = 120,
            width: CGFloat = 200,
            handle: WindowHandle? = nil,
            tabbed: Bool = false,
            floating: Bool = false,
            block: CGRect? = nil
        ) -> OverviewLayout {
            var item = OverviewWindowItem(
                handle: handle ?? self.handle,
                windowId: 1,
                workspaceId: workspaceId,
                title: "Window",
                appName: "App",
                appIcon: nil,
                originalFrame: CGRect(x: 50, y: 50, width: 600, height: 400),
                overviewFrame: CGRect(x: x, y: y, width: width, height: 180),
                matchesSearch: true
            )
            item.isTiled = !floating
            var section = OverviewWorkspaceSection(
                workspaceId: workspaceId,
                number: "1",
                name: "Workspace",
                windows: [item],
                sectionFrame: block ?? self.block,
                labelFrame: .zero,
                contentFrame: block ?? self.block,
                isActive: true,
                visibleFrame: block ?? self.block
            )
            var layout = OverviewLayout()
            if tabbed {
                var inactive = self.layout(x: x, y: y, width: width, handle: tabHandle).allWindows[0]
                inactive.isDisplayed = false
                section.windows.append(inactive)
                layout.niriColumnsByWorkspace[workspaceId] = [OverviewNiriColumn(
                    workspaceId: workspaceId,
                    columnIndex: 0,
                    frame: item.overviewFrame,
                    windowHandles: [self.handle, tabHandle],
                    isTabbed: true
                )]
            }
            layout.replaceWorkspaceSections([section])
            return layout
        }
    }
}
