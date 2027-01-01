// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

extension CrossDisplayDragTests {
    private func landingDrop(_ token: WindowToken, at point: CGPoint, in fixture: Fixture) throws -> CrossDisplayDrop {
        let location = fixture.handler.classifyMoveLocation(
            point,
            sourceToken: token,
            sourceWorkspaceId: fixture.source
        )
        let result: CrossDisplayDrop? = if case let .crossDisplay(drop) = location { drop } else { nil }
        return try XCTUnwrap(result)
    }

    func testStackLandingUsesTheReleaseFitCheckInBothOrientations() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            let fixture = try makeFixture([.niri, .niri], orientations: [.horizontal, orientation])
            let moved = addWindow(1, to: fixture.source, fixture)
            let target = addWindow(2, to: fixture.target, fixture)
            let neighbor = addWindow(3, to: fixture.target, fixture)
            fixture.layout()
            let direction: Direction = orientation == .horizontal ? .down : .left
            let frame = try XCTUnwrap(fixture.frame(target))
            let drop = try landingDrop(moved, at: dropPoint(in: frame, direction), in: fixture)
            let fitting = try XCTUnwrap(fixture.controller.crossDisplayLanding(for: drop))
            XCTAssertEqual(fitting.place, .beside(target, direction))
            XCTAssertEqual(fitting.frame, WindowMoveGeometry.targetFrame(in: frame, direction: direction))
            XCTAssertNil(fitting.refusal)

            let minimum = fixture.monitors[1].frame.size
            fixture.manager.setCachedConstraints(.init(minSize: minimum, maxSize: .zero, isFixed: false), for: moved)
            let before = fixture.manager.worldSeq
            let fallback = try XCTUnwrap(fixture.controller.crossDisplayLanding(for: drop))
            XCTAssertEqual(fallback, DragLanding(
                token: moved, workspaceId: fixture.target, place: .last(orientation), frame: .zero,
                refusal: .stackIsFull
            ))
            XCTAssertEqual(fixture.manager.worldSeq, before)
            XCTAssertEqual(fixture.columns(fixture.target), [[target], [neighbor]])
            fixture.controller.performCrossDisplayDrop(drop)
            XCTAssertEqual(fixture.columns(fixture.target), [[target], [neighbor], [moved]])
        }
    }

    func testSwapLandingChecksBothIncomingWindowsWithoutMovingEither() throws {
        for fitsOnSource in [true, false] {
            let fixture = try makeFixture([.niri, .niri], sourceOrientation: .horizontal)
            let moved = addWindow(1, to: fixture.source, fixture)
            let partner = addWindow(2, to: fixture.target, fixture)
            fixture.layout()
            let frame = try XCTUnwrap(fixture.frame(partner))
            let drop = try landingDrop(moved, at: frame.center, in: fixture)
            let fitting = try XCTUnwrap(fixture.controller.crossDisplayLanding(for: drop))
            XCTAssertEqual(fitting.place, .swap(partner))
            XCTAssertEqual(fitting.frame, frame)
            XCTAssertNil(fitting.refusal)

            let monitor = fixture.monitors[fitsOnSource ? 1 : 0]
            let minimum = CGSize(width: 0, height: monitor.frame.height + fixture.controller.innerGap(for: monitor))
            fixture.manager.setCachedConstraints(
                .init(minSize: minimum, maxSize: .zero, isFixed: false), for: fitsOnSource ? moved : partner
            )
            let before = fixture.manager.worldSeq
            let rejected = try XCTUnwrap(fixture.controller.crossDisplayLanding(for: drop))
            XCTAssertEqual(rejected.refusal, .cannotSwap)
            XCTAssertTrue(rejected.frame.isEmpty)
            fixture.controller.performCrossDisplayDrop(drop)
            XCTAssertEqual(fixture.manager.worldSeq, before)
            XCTAssertEqual(fixture.columns(fixture.source), [[moved]])
            XCTAssertEqual(fixture.columns(fixture.target), [[partner]])
        }
    }

    func testModifierSwapBackIntoAStackChecksItsOriginalSlotAfterLeavingThatStack() throws {
        let fixture = try makeFixture([.niri, .dwindle], sourceOrientation: .horizontal)
        fixture.controller.settings.gestures.mouseMoveModifier = .option
        fixture.controller.settings.gestures.dwindleGroupDragAcrossDisplays = .group
        let moved = addWindow(1, to: fixture.source, fixture)
        let mate = addWindow(2, to: fixture.source, fixture)
        let first = addWindow(3, to: fixture.target, fixture)
        let partner = addWindow(4, to: fixture.target, fixture)
        try stack(mate, onto: moved, in: fixture.source, fixture)
        fixture.manager.withEngineMutationScope(in: fixture.target) {
            XCTAssertTrue(fixture.dwindle.groupWindow(partner, into: first, in: fixture.target))
        }
        fixture.layout()
        let source = try XCTUnwrap(fixture.frame(moved))
        let destination = try XCTUnwrap(fixture.frame(partner)).center
        let original = fixture.columns(fixture.source)
        XCTAssertTrue(fixture.handler.beginModifierMouseInteraction(
            .left, at: source.center, modifiers: .maskAlternate, windowIdUnderPointer: moved.windowId
        ))
        let context = try XCTUnwrap(fixture.handler.liveColumnContext(for: fixture.source))
        fixture.manager.withNiriViewportState(for: fixture.source) { state in
            let step = fixture.niri.liveColumnMoveUpdate(
                cursor: CGPoint(x: source.maxX, y: source.midY), at: fixture.controller.animationClock.now(),
                context: context, state: &state
            )
            XCTAssertTrue(step.changesLayout)
        }
        XCTAssertNotEqual(fixture.niriNode(moved)?.parent?.id, fixture.niriNode(mate)?.parent?.id)
        let drop = try landingDrop(moved, at: destination, in: fixture)
        let landing = try XCTUnwrap(fixture.controller.crossDisplayLanding(for: drop))
        XCTAssertEqual(landing.refusal, .cannotSwap)
        XCTAssertTrue(landing.frame.isEmpty)
        fixture.handler.handleModifierMouseMove(at: destination, released: true)
        XCTAssertEqual(fixture.columns(fixture.source), original)
        XCTAssertEqual(fixture.dwindleTile(partner), [first, partner])
    }

    func testColumnAndTabLandingsNameTheDestinationInTheTargetLayout() throws {
        let fixture = try makeFixture([.dwindle, .niri])
        let moved = addWindow(1, to: fixture.source, fixture)
        let first = addWindow(2, to: fixture.target, fixture)
        let second = addWindow(3, to: fixture.target, fixture)
        fixture.layout()
        let frame = try XCTUnwrap(fixture.frame(first))
        let column = try landingDrop(moved, at: dropPoint(in: frame, .right), in: fixture)
        XCTAssertEqual(fixture.controller.crossDisplayLanding(for: column)?.place, .between(first, second))

        let destination = try XCTUnwrap(fixture.niri.columns(in: fixture.target).first)
        fixture.manager.withEngineMutationScope(in: fixture.target) {
            XCTAssertTrue(fixture.niri.setColumnDisplay(
                .tabbed, for: destination, in: fixture.target,
                motion: fixture.controller.motionPolicy.snapshot(), orientation: .horizontal
            ))
        }
        fixture.layout()
        let tabFrame = try XCTUnwrap(fixture.frame(first))
        let tab = try landingDrop(moved, at: dropPoint(in: tabFrame, .up), in: fixture)
        let landing = try XCTUnwrap(fixture.controller.crossDisplayLanding(for: tab))
        XCTAssertEqual(landing.place, .tab(first))
        XCTAssertEqual(landing.frame, tabFrame)
        fixture.controller.performCrossDisplayDrop(tab)
        XCTAssertTrue(destination.isTabbed)
        XCTAssertEqual(destination.activeWindow?.token, moved)
    }

    func testWorkspaceLandingShowsAnEmptyDisplayWithoutClaimingAStackFailure() throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try makeFixture([.niri, layout])
            let moved = addWindow(1, to: fixture.source, fixture)
            fixture.layout()
            let monitor = fixture.monitors[1]
            let drop = try landingDrop(moved, at: monitor.frame.center, in: fixture)
            let landing = try XCTUnwrap(fixture.controller.crossDisplayLanding(for: drop))
            XCTAssertEqual(landing.workspaceId, fixture.target)
            XCTAssertEqual(landing.place, .workspace)
            XCTAssertNil(landing.refusal)
            XCTAssertTrue(landing.frame.contains(monitor.frame.center))
            fixture.controller.performCrossDisplayDrop(drop)
            XCTAssertEqual(fixture.manager.workspace(for: moved), fixture.target)
        }
    }

    func testDwindleLandingNamesTheTargetSideAndTheDivider() throws {
        let fixture = try makeFixture([.niri, .dwindle])
        let moved = addWindow(1, to: fixture.source, fixture)
        let first = addWindow(2, to: fixture.target, fixture)
        let second = addWindow(3, to: fixture.target, fixture)
        fixture.layout()
        let left = try XCTUnwrap(fixture.frame(first))
        let right = try XCTUnwrap(fixture.frame(second))
        let beside = try landingDrop(moved, at: dropPoint(in: left, .up), in: fixture)
        XCTAssertEqual(fixture.controller.crossDisplayLanding(for: beside)?.place, .beside(first, .up))
        let middle = CGPoint(x: (left.maxX + right.minX) / 2, y: left.midY)
        let divider = try landingDrop(moved, at: middle, in: fixture)
        XCTAssertEqual(fixture.controller.crossDisplayLanding(for: divider)?.place, .between(first, second))
        fixture.controller.performCrossDisplayDrop(divider)
        fixture.layout()
        let landed = try XCTUnwrap(fixture.frame(moved))
        XCTAssertLessThan(try XCTUnwrap(fixture.frame(first)).midX, landed.midX)
        XCTAssertLessThan(landed.midX, try XCTUnwrap(fixture.frame(second)).midX)
    }
}
