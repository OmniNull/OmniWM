// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class TrackpadWorkspaceGestureTests: XCTestCase {
    private static let recoveringDeviceSenderId: UInt64 = 0x637
    private static let sampleInterval: TimeInterval = 0.008
    private static let recognitionDistance = TrackpadGestureIntent.recognitionThreshold
        / MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits

    func testOverviewSwipesOpenAndCloseOncePerContactWithoutSwitchingWorkspace() throws {
        for fingerCount in [ThreeOrFourFingerCount.three, .four] {
            for invertDirection in [false, true] {
                let fixture = try makeFixture(workspaceSwipeEnabled: false)
                fixture.controller.setAnimationsEnabled(false)
                fixture.controller.settings.gestures.overviewGestureEnabled = true
                fixture.controller.settings.gestures.overviewGestureFingerCount = fingerCount
                fixture.controller.settings.gestures.invertDirection = invertDirection
                let fingers = fingerCount.rawValue
                defer {
                    if fixture.controller.isOverviewOpen() { fixture.controller.windowActionHandler.toggleOverview() }
                }
                sendFrame(fixture, phase: .began, fingers: fingers, x: 0.5, y: 0.2, at: 100)
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.6, at: 100.1)
                XCTAssertTrue(fixture.controller.isOverviewOpen())
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.1, at: 100.2)
                XCTAssertTrue(fixture.controller.isOverviewOpen())

                fixture.controller.windowActionHandler.toggleOverview()
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.2, at: 100.3)
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.6, at: 100.4)
                XCTAssertFalse(fixture.controller.isOverviewOpen(), "Opening again requires lifting all fingers")
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.5)

                sendFrame(fixture, phase: .began, fingers: fingers, x: 0.5, y: 0.8, at: 101)
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.4, at: 101.1)
                XCTAssertFalse(fixture.controller.isOverviewOpen(), "Downward swipes must not open Overview")
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 101.2)

                sendFrame(fixture, phase: .began, fingers: fingers, x: 0.5, y: 0.2, at: 102)
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.6, at: 102.1)
                XCTAssertTrue(fixture.controller.isOverviewOpen())
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 102.2)

                sendFrame(fixture, phase: .began, fingers: fingers, x: 0.5, y: 0.8, at: 103)
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.4, at: 103.1)
                XCTAssertFalse(fixture.controller.isOverviewOpen())
                sendFrame(fixture, phase: .changed, fingers: fingers - 1, x: 0.5, y: 0.4, at: 103.15)
                sendFrame(fixture, phase: .changed, fingers: fingers, x: 0.5, y: 0.9, at: 103.2)
                XCTAssertFalse(fixture.controller.isOverviewOpen(), "Closing consumes the contact until full lift")
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 103.3)
                _ = performVerticalSwipe(fixture, fingers: fingers, totalUnits: 40, startTime: 104)
                XCTAssertTrue(fixture.controller.isOverviewOpen())
                XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
            }
        }
    }

    func testKeyboardOpenedOverviewOnlyClosesForEnabledDownwardGesture() throws {
        let fixture = try makeFixture(enableNiri: false)
        let controller = fixture.controller
        controller.setAnimationsEnabled(false)
        controller.settings.gestures.overviewGestureEnabled = true
        controller.windowActionHandler.toggleOverview()
        defer { controller.windowActionHandler.dismissOverview() }

        let rejectedGestures: [(fingers: Int, x: CGFloat, y: CGFloat)] = [
            (fingers: 3, x: 0.5, y: 0.3),
            (fingers: 4, x: 0.5, y: 0.7),
            (fingers: 4, x: 0.7, y: 0.5),
            (fingers: 4, x: 0.75, y: 0.25),
            (fingers: 4, x: 0.5, y: 0.454)
        ]
        for (index, gesture) in rejectedGestures.enumerated() {
            let time = 100 + Double(index)
            sendFrame(fixture, phase: .began, fingers: gesture.fingers, x: 0.5, y: 0.5, at: time)
            sendFrame(
                fixture, phase: .changed, fingers: gesture.fingers,
                x: gesture.x, y: gesture.y, at: time + 0.1
            )
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + 0.2)
            XCTAssertTrue(controller.isOverviewOpen())
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        }

        controller.settings.gestures.overviewGestureEnabled = false
        _ = performVerticalSwipe(fixture, fingers: 4, from: 0.8, totalUnits: -40, startTime: 106)
        XCTAssertTrue(controller.isOverviewOpen())
        controller.settings.gestures.overviewGestureEnabled = true
        _ = performVerticalSwipe(fixture, fingers: 4, from: 0.8, totalUnits: -25, startTime: 107)
        XCTAssertFalse(controller.isOverviewOpen())
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testOverviewStateChangeInvalidatesArmedAndCommittedGestureUntilLift() throws {
        for initiallyOpen in [false, true] {
            for committed in [false, true] {
                let fixture = try makeFixture(workspaceSwipeEnabled: false)
                let controller = fixture.controller
                let handler = controller.mouseEventHandler
                controller.setAnimationsEnabled(false)
                controller.settings.gestures.overviewGestureEnabled = true
                if initiallyOpen { controller.windowActionHandler.toggleOverview() }
                defer { controller.windowActionHandler.dismissOverview() }
                let direction: CGFloat = initiallyOpen ? -1 : 1
                sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.5, at: 100)
                if committed {
                    sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.5 + direction * 0.04, at: 100.1)
                }
                XCTAssertEqual(handler.tapInputs.gesturePhase, committed ? .committed : .armed)

                controller.windowActionHandler.toggleOverview()
                sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.5 + direction * 0.2, at: 100.2)
                sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.5 - direction * 0.2, at: 100.3)
                XCTAssertEqual(controller.isOverviewOpen(), !initiallyOpen)
                XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.4)
                _ = performVerticalSwipe(
                    fixture, fingers: 4, from: 0.5, totalUnits: -direction * 40, startTime: 101
                )
                XCTAssertEqual(controller.isOverviewOpen(), initiallyOpen)
            }
        }
    }

    func testOpeningOverviewStopsWorkspaceGestureUntilLift() throws {
        for committed in [false, true] {
            let fixture = try makeFixture()
            let controller = fixture.controller
            let handler = controller.mouseEventHandler
            controller.setAnimationsEnabled(false)
            controller.settings.gestures.overviewGestureEnabled = true
            defer { controller.windowActionHandler.dismissOverview() }
            sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
            if committed {
                sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.24, at: 100.1)
            }
            XCTAssertEqual(handler.tapInputs.gesturePhase, committed ? .committed : .armed)

            controller.windowActionHandler.toggleOverview()
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.6, at: 100.2)
            XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
            XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
            controller.windowActionHandler.dismissOverview()
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.8, at: 100.3)
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.4)
            _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 101)
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
        }
    }

    func testOverviewCloseOverOwnedSurfaceBlocksViewportGestureAndPreparesSelection() throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let controller = fixture.controller
        controller.setAnimationsEnabled(false)
        controller.settings.gestures.overviewGestureEnabled = true
        try addColumnGestureWindows(to: fixture)
        controller.windowActionHandler.toggleOverview()
        let surfaceId = "overview-gesture-close-test"
        let frame = fixture.monitor.frame
        controller.ownedWindowRegistry.registerWindowNumber(
            surfaceId: surfaceId,
            policy: SurfacePolicy(
                kind: .overview, hitTestPolicy: .interactive, capturePolicy: .included,
                suppressesManagedFocusRecovery: true
            ),
            windowNumber: 999_301,
            frameProvider: { frame },
            visibilityProvider: { true }
        )
        defer {
            controller.ownedWindowRegistry.unregister(surfaceId: surfaceId)
            controller.windowActionHandler.dismissOverview()
        }
        XCTAssertTrue(controller.isPointInOwnWindow(frame.center))
        let offset = controller.workspaceManager.niriViewportState(for: fixture.ws1).viewOffset
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.8, y: 0.5, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.4, y: 0.5, at: 100.1)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.2)
        XCTAssertTrue(controller.isOverviewOpen())
        XCTAssertEqual(controller.workspaceManager.niriViewportState(for: fixture.ws1).viewOffset, offset)
        _ = performVerticalSwipe(fixture, fingers: 4, from: 0.8, totalUnits: -40, startTime: 101)
        XCTAssertFalse(controller.isOverviewOpen())
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        let viewport = controller.workspaceManager.niriViewportState(for: fixture.ws1)
        XCTAssertEqual(viewport.viewOffset, -controller.innerGap(for: fixture.monitor))
        XCTAssertFalse(viewport.hasPendingOffsetAnimation)
        XCTAssertFalse(controller.workspaceManager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(controller.mouseEventHandler.isViewportGestureActive)
    }

    func testOverviewRecognizesShortPhysicalSwipe() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false)
        fixture.controller.setAnimationsEnabled(false)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        defer { if fixture.controller.isOverviewOpen() { fixture.controller.windowActionHandler.toggleOverview() } }

        let points: [CGPoint] = [
            .init(x: 0.46528, y: 0.47502), .init(x: 0.46700, y: 0.48904),
            .init(x: 0.46936, y: 0.50272), .init(x: 0.47186, y: 0.51714),
            .init(x: 0.47439, y: 0.53116), .init(x: 0.47697, y: 0.54634),
            .init(x: 0.47967, y: 0.56112), .init(x: 0.48380, y: 0.58291),
            .init(x: 0.48759, y: 0.60068)
        ]
        for (index, point) in points.enumerated() {
            sendFrame(
                fixture,
                phase: index == 0 ? .began : .changed,
                fingers: 4,
                x: point.x,
                y: point.y,
                at: 100 + Double(index) * 0.008
            )
            if index < 4 { XCTAssertFalse(fixture.controller.isOverviewOpen()) }
        }
        XCTAssertTrue(fixture.controller.isOverviewOpen())
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testArmedOverviewFingerChangeCannotBecomeWorkspaceSwipeUntilLift() throws {
        let fixture = try makeFixture()
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.2, at: 100.1)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.3, at: 100.2)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.8, at: 100.3)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.4)
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 101)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.8, at: 101.1)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    func testLateFourthFingerStartsTheFourFingerGesture() throws {
        let distance = Self.recognitionDistance
        let landings: [(label: String, travel: [CGPoint])] = [
            ("no travel", []),
            ("upward travel below recognition", [CGPoint(x: 0.5, y: 0.2 + distance / 2)]),
            ("horizontal travel", [CGPoint(x: 0.5 + distance / 2, y: 0.2), CGPoint(x: 0.5 + distance * 2, y: 0.2)])
        ]
        for (label, travel) in landings {
            let fixture = try makeThreeFingerOverviewFixture()
            defer { fixture.controller.windowActionHandler.dismissOverview() }
            var time: TimeInterval = 100
            sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
            for point in travel {
                time += Self.sampleInterval
                sendFrame(fixture, phase: .changed, fingers: 3, x: point.x, y: point.y, at: time)
            }
            sendFourFingerSwipe(fixture, from: travel.last ?? CGPoint(x: 0.5, y: 0.2), after: time)
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws2, label)
            XCTAssertFalse(fixture.controller.isOverviewOpen(), label)
        }
    }

    func testFourthFingerAfterAHorizontalDropStartsTheFourFingerGesture() throws {
        let fixture = try makeThreeFingerOverviewFixture()
        let handler = fixture.controller.mouseEventHandler
        let droppedX = 0.3 + Self.recognitionDistance * 2
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.3, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.2, at: 100.1)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.4, at: 100.2)
        sendFrame(fixture, phase: .changed, fingers: 2, x: droppedX, y: 0.4, at: 100.3)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.4, at: 100.4)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(fixture.controller.isOverviewOpen())
        sendFourFingerSwipe(fixture, from: CGPoint(x: droppedX, y: 0.4), after: 100.5)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    func testThirdFingerDuringADroppedTwoFingerScrollStaysDropped() throws {
        let fixture = try makeFixture(workspaceFingers: .two, enableNiri: false)
        fixture.controller.setAnimationsEnabled(false)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        fixture.controller.settings.gestures.overviewGestureFingerCount = .three
        let droppedX = 0.3 + Self.recognitionDistance * 2
        sendFrame(fixture, phase: .began, fingers: 2, x: 0.3, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 2, x: droppedX, y: 0.2, at: 100.1)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.2, at: 100.2)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.6, at: 100.3)
        XCTAssertFalse(fixture.controller.isOverviewOpen())
        XCTAssertTrue(fixture.controller.mouseEventHandler.state.suppressGestureStartUntilAllTouchesLift)
    }

    func testFourthFingerThatCannotArmKeepsADroppedOverviewLatched() throws {
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false, scrollGestureEnabled: true, columnFingers: .four, enableNiri: false
        )
        fixture.controller.settings.workspaces.configurations = fixture.controller.settings.workspaces.configurations
            .map { $0.with(layoutType: .dwindle) }
        fixture.controller.enableDwindleLayout()
        fixture.controller.setAnimationsEnabled(false)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        fixture.controller.settings.gestures.overviewGestureFingerCount = .three
        let handler = fixture.controller.mouseEventHandler
        let droppedX = 0.3 + Self.recognitionDistance * 2
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.3, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.2, at: 100.1)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)

        sendFrame(fixture, phase: .changed, fingers: 4, x: droppedX, y: 0.2, at: 100.2)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.2, at: 100.3)
        sendFrame(fixture, phase: .changed, fingers: 3, x: droppedX, y: 0.6, at: 100.4)

        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(fixture.controller.isOverviewOpen())
    }

    func testStaggeredOverviewLandingStillLatchesWhenAFingerLifts() throws {
        let fixture = try makeFixture()
        let handler = fixture.controller.mouseEventHandler
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.2, at: 100.008)
        XCTAssertEqual(handler.state.lockedGestureContext?.overviewAction, .open)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.2, at: 100.016)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.2, at: 100.1)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.3, at: 100.2)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.8, at: 100.3)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
    }

    func testFourthFingerOnACaughtOverviewFlightLatchesUntilLift() throws {
        let fixture = try makeFixture(workspaceFingers: .four)
        let handler = fixture.controller.mouseEventHandler
        fixture.controller.setAnimationsEnabled(true)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        fixture.controller.settings.gestures.overviewGestureFingerCount = .three
        defer { dismissInteractiveOverview(fixture) }
        fixture.controller.windowActionHandler.toggleOverview()
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
        XCTAssertEqual(handler.state.lockedGestureContext?.overviewAction, .resume)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.2, at: 100.008)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
        sendFourFingerSwipe(fixture, from: CGPoint(x: 0.5, y: 0.2), after: 100.008)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testOverviewSwipeConsumesTailThenAllowsFreshScrolling() throws {
        for closing in [false, true] {
            let fixture = try makeFixture(workspaceSwipeEnabled: false)
            fixture.controller.setAnimationsEnabled(false)
            fixture.controller.settings.gestures.overviewGestureEnabled = true
            if closing { fixture.controller.windowActionHandler.toggleOverview() }
            let handler = fixture.controller.mouseEventHandler
            defer { fixture.controller.windowActionHandler.dismissOverview() }

            sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: closing ? 0.8 : 0.2, at: 100)
            sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: closing ? 0.4 : 0.6, at: 100.1)

            XCTAssertEqual(fixture.controller.isOverviewOpen(), !closing)
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.changed.rawValue))
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 2, phase: 0))
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.2)
            XCTAssertFalse(handler.state.suppressGestureStartUntilAllTouchesLift)
            XCTAssertFalse(handler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 2, phase: 0))
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            sendFrame(fixture, phase: .began, fingers: 2, x: 0.5, y: 0.5, at: 101)
            XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.began.rawValue))
            XCTAssertFalse(handler.tapInputs.suppressTrackpadMomentumScroll)
        }
    }

    func testInteractiveOverviewSwipeTracksFromRecognitionCommit() throws {
        let fixture = try makeInteractiveOverviewFixture()
        let handler = fixture.controller.mouseEventHandler
        let actions = fixture.controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }

        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .armed)
        XCTAssertFalse(actions.isOverviewGestureActive)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: 100.1)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)
        guard case .opening = actions.overviewState
        else { return XCTFail("Expected the commit frame to begin tracking") }
        XCTAssertTrue(actions.isOverviewGestureActive)
        XCTAssertEqual(actions.overviewTransitionProgress, 0)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.54, at: 100.2)
        XCTAssertEqual(actions.overviewTransitionProgress, 0.5)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.64, at: 100.3)
        XCTAssertEqual(actions.overviewTransitionProgress, 2.0 / 3.0)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)

        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.4)

        XCTAssertFalse(actions.isOverviewGestureActive)
        guard case .opening = actions.overviewState else { return XCTFail("Expected release above half to commit") }
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(handler.tapInputs.suppressTrackpadMomentumScroll)
        XCTAssertFalse(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testInteractiveOverviewSwipeCancelsBelowHalf() throws {
        let fixture = try makeInteractiveOverviewFixture()
        let actions = fixture.controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }

        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: 100.1)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.42, at: 100.2)
        XCTAssertEqual(actions.overviewTransitionProgress, 0.3)

        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.5)

        XCTAssertFalse(actions.isOverviewGestureActive)
        guard case .closing = actions.overviewState
        else { return XCTFail("Expected a slow release below half to cancel") }
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testInteractiveOverviewFlickCommitsFromLowProgress() throws {
        let fixture = try makeInteractiveOverviewFixture()
        let actions = fixture.controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }

        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: 100.1)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.3, at: 100.12)
        let toUnits = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        XCTAssertEqual(
            actions.overviewTransitionProgress,
            TrackpadGestureIntent.overviewProgress(units: (0.3 - 0.2) * toUnits)
                - TrackpadGestureIntent.overviewProgress(units: (0.24 - 0.2) * toUnits)
        )

        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.12)

        XCTAssertFalse(actions.isOverviewGestureActive)
        guard case .opening = actions.overviewState
        else { return XCTFail("Expected a flick to commit from low progress") }
    }

    func testSingleFrameOverviewFlickSurvivesCoalescedPartialLift() throws {
        let fixture = try makeInteractiveOverviewFixture()
        let actions = fixture.controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }
        let mailbox = MultitouchFrameMailbox()
        mailbox.activate(generation: 1)
        for (fingers, y, timestamp): (Int, Float, Double) in [
            (4, 0.2, 100), (4, 0.24, 100.01), (4, 0.56, 100.03), (3, 0.56, 100.04), (0, 0, 100.05)
        ] {
            _ = mailbox.offer(
                .init(touches: Array(repeating: .init(x: 0.5, y: y), count: fingers), timestamp: timestamp),
                generation: 1, slot: 0
            )
        }
        let deliveries = mailbox.take().deliveries
        XCTAssertEqual(deliveries.map(\.frame.touches.count), [4, 4, 3, 0])
        for delivery in deliveries {
            let phase: NSEvent.Phase = switch delivery.kind {
            case .began: .began
            case .changed: .changed
            case .ended: .ended
            case .cancelled: .cancelled
            }
            sendFrame(
                fixture, phase: phase, fingers: delivery.frame.touches.count,
                x: 0.5, y: CGFloat(delivery.frame.touches.first?.y ?? 0), at: delivery.frame.timestamp
            )
            if delivery.frame.timestamp == 100.03 {
                XCTAssertTrue(actions.isOverviewGestureActive)
                XCTAssertEqual(actions.overviewTransitionProgress, 0)
            }
        }
        XCTAssertFalse(actions.isOverviewGestureActive)
        guard case .opening = actions.overviewState else { return XCTFail("Expected the single-frame flick to open") }
    }

    func testOverviewRecognitionAfterHoldUsesLastValidSample() throws {
        for (recognitionY, shouldOpen): (CGFloat, Bool) in [(0.234, false), (0.56, true)] {
            let fixture = try makeInteractiveOverviewFixture()
            let actions = fixture.controller.windowActionHandler
            defer { dismissInteractiveOverview(fixture) }
            sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
            sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.23, at: 100.95)
            sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: recognitionY, at: 101)
            XCTAssertTrue(actions.isOverviewGestureActive)
            XCTAssertEqual(actions.overviewTransitionProgress, 0)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 101.01)
            if shouldOpen {
                guard case .opening = actions.overviewState
                else { return XCTFail("Expected recent fast movement to open") }
            } else {
                guard case .closed = actions.overviewState else { return XCTFail("Expected slow movement to cancel") }
            }
        }
    }

    func testSystemReduceMotionUsesDiscreteOverviewTrigger() throws {
        let fixture = try makeInteractiveOverviewFixture()
        fixture.controller.motionPolicy.systemReducesMotion = true
        let actions = fixture.controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }

        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: 100.1)
        XCTAssertFalse(actions.isOverviewGestureActive)
        XCTAssertFalse(fixture.controller.isOverviewOpen())

        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.6, at: 100.2)

        XCTAssertFalse(actions.isOverviewGestureActive)
        guard case .open = actions.overviewState else {
            return XCTFail("Expected the discrete trigger under Reduce Motion")
        }
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.3)
        XCTAssertTrue(fixture.controller.isOverviewOpen())
    }

    func testHotkeyDuringInteractiveTrackingSuppressesGestureUntilLift() throws {
        let fixture = try makeInteractiveOverviewFixture()
        let handler = fixture.controller.mouseEventHandler
        let actions = fixture.controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }

        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: 100.1)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.64, at: 100.2)
        XCTAssertGreaterThan(actions.overviewTransitionProgress, 0.5)

        actions.toggleOverview()

        XCTAssertFalse(actions.isOverviewGestureActive)
        guard case .closing = actions.overviewState else { return XCTFail("Expected the hotkey above half to close") }
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.7, at: 100.3)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
        guard case .closing = actions.overviewState
        else { return XCTFail("Expected residual frames to leave the flight alone") }
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.4)
        XCTAssertFalse(handler.state.suppressGestureStartUntilAllTouchesLift)
    }

    func testTouchDownDuringOverviewFlightFreezesUntilLift() throws {
        let fixture = try makeInteractiveOverviewFixture()
        let handler = fixture.controller.mouseEventHandler
        let actions = fixture.controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }
        actions.toggleOverview()
        guard case .opening = actions.overviewState
        else { return XCTFail("Expected the hotkey to start an open flight") }

        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)

        XCTAssertEqual(handler.tapInputs.gesturePhase, .armed)
        XCTAssertTrue(actions.isOverviewGestureActive)
        guard case .opening = actions.overviewState
        else { return XCTFail("Expected the caught flight to stay in .opening") }
        let caught = actions.overviewTransitionProgress
        XCTAssertLessThan(caught, 1)

        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: 100.1)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)
        XCTAssertEqual(actions.overviewTransitionProgress, caught)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.9, at: 100.2)
        XCTAssertGreaterThan(actions.overviewTransitionProgress, 1)
        XCTAssertLessThanOrEqual(actions.overviewTransitionProgress, 1.3)

        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.3)

        XCTAssertFalse(actions.isOverviewGestureActive)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        guard case .opening = actions.overviewState
        else { return XCTFail("Expected an overscroll release to reopen") }
    }

    func testHorizontalWorkspaceSwipeSharingOverviewFingersSurvivesCommitWithAnimations() throws {
        let fixture = try makeFixture(
            workspaceFingers: .four,
            workspaceAxis: .horizontal,
            scrollGestureEnabled: true,
            columnFingers: .three
        )
        fixture.controller.setAnimationsEnabled(true)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        let handler = fixture.controller.mouseEventHandler
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 4, x: 0.8, y: 0.5, at: time)
        for step in 1 ... 8 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 4, x: 0.8 - 0.055 * CGFloat(step), y: 0.5, at: time)
            XCTAssertEqual(handler.tapInputs.gesturePhase, .committed, "step \(step)")
            XCTAssertEqual(handler.state.activeGestureMode, .workspaceSwitch(axis: .horizontal), "step \(step)")
        }
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
        XCTAssertFalse(fixture.controller.isOverviewOpen())
    }

    func testInteractiveCloseGestureConsumesScrollTail() throws {
        let fixture = try makeInteractiveOverviewFixture()
        let controller = fixture.controller
        let handler = controller.mouseEventHandler
        let actions = controller.windowActionHandler
        defer { dismissInteractiveOverview(fixture) }
        controller.setAnimationsEnabled(false)
        actions.toggleOverview()
        controller.setAnimationsEnabled(true)
        guard case .open = actions.overviewState else { return XCTFail("Expected an open overview") }

        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.8, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.76, at: 100.1)
        guard case .opening = actions.overviewState
        else { return XCTFail("Expected a close-track to live in .opening") }
        XCTAssertEqual(actions.overviewTransitionProgress, 1)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.4, at: 100.2)
        let toUnits = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        XCTAssertEqual(
            actions.overviewTransitionProgress,
            1 + TrackpadGestureIntent.overviewProgress(units: (0.4 - 0.8) * toUnits)
                - TrackpadGestureIntent.overviewProgress(units: (0.76 - 0.8) * toUnits)
        )
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.changed.rawValue))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 2, phase: 0))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))

        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.5)

        guard case .closing = actions.overviewState else { return XCTFail("Expected release below half to close") }
        XCTAssertFalse(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(handler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 2, phase: 0))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        sendFrame(fixture, phase: .began, fingers: 2, x: 0.5, y: 0.5, at: 101)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.began.rawValue))
        XCTAssertFalse(handler.tapInputs.suppressTrackpadMomentumScroll)
    }

    private func makeThreeFingerOverviewFixture() throws -> Fixture {
        let fixture = try makeFixture(workspaceFingers: .four)
        fixture.controller.setAnimationsEnabled(false)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        fixture.controller.settings.gestures.overviewGestureFingerCount = .three
        return fixture
    }

    private func sendFourFingerSwipe(_ fixture: Fixture, from start: CGPoint, after startTime: TimeInterval) {
        let travel = (TrackpadGestureIntent.workspaceSwipeTriggerUnits + TrackpadGestureIntent.recognitionThreshold)
            / MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let steps = 8
        var time = startTime
        for step in 0 ... steps {
            time += Self.sampleInterval
            sendFrame(
                fixture, phase: .changed, fingers: 4,
                x: start.x, y: start.y + travel * CGFloat(step) / CGFloat(steps), at: time
            )
        }
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + Self.sampleInterval)
    }

    private func makeInteractiveOverviewFixture() throws -> Fixture {
        let fixture = try makeFixture(workspaceSwipeEnabled: false)
        fixture.controller.setAnimationsEnabled(true)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        return fixture
    }

    private func dismissInteractiveOverview(_ fixture: Fixture) {
        fixture.controller.setAnimationsEnabled(false)
        fixture.controller.windowActionHandler.dismissOverview()
    }

    func testAmbiguousUpwardGestureDoesNotOpenOverviewOrSwitchWorkspace() throws {
        let fixture = try makeFixture(workspaceFingers: .four)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        _ = performVerticalSwipe(fixture, fingers: 4, totalUnits: 220, startTime: 100)
        XCTAssertFalse(fixture.controller.isOverviewOpen())
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    private final class GestureLivenessClock {
        var time: TimeInterval

        init(time: TimeInterval) {
            self.time = time
        }
    }

    func testHorizontalDiscreteWheelEventAdvancesOneColumnAndRequestsFocus() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        try addColumnGestureWindows(to: fixture)
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        let manager = fixture.controller.workspaceManager
        let columns = engine.columns(in: fixture.ws1)
        let first = try XCTUnwrap(columns[0].windowNodes.first)
        let second = try XCTUnwrap(columns[1].windowNodes.first)
        manager.withNiriViewportState(for: fixture.ws1) { state in
            state.selectedNodeId = first.id
            state.activeColumnIndex = 0
        }
        let event = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 2,
            wheel1: 0,
            wheel2: 1,
            wheel3: 0
        ))
        let payload = MouseEventHandler.scrollPayload(
            event, at: CGPoint(x: 800, y: 450),
            modifiersRawValue: CGEventFlags([.maskAlternate, .maskShift]).rawValue
        )
        XCTAssertFalse(payload.payload.isContinuous)
        fixture.controller.mouseEventHandler.handleScrollWheelFromTap(payload.payload)
        XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).selectedNodeId, second.id)
        XCTAssertEqual(manager.pendingFocusedToken, second.token)
    }

    func testContinuousWheelHandlerAppliesSensitivityBeforeAdvancingColumns() throws {
        let defaultSensitivity = try XCTUnwrap(SettingsExport.Gestures.defaults().mouseWheelSensitivity)
        let fasterSensitivity = 4.0
        let delta = niriWheelScrollTickAmount / CGFloat(fasterSensitivity)

        for horizontal in [true, false] {
            for sensitivity in [defaultSensitivity, fasterSensitivity] {
                let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
                try addColumnGestureWindows(to: fixture)
                let controller = fixture.controller
                controller.settings.gestures.mouseWheelSensitivity = sensitivity
                let manager = controller.workspaceManager
                let columns = try XCTUnwrap(controller.niriEngine).columns(in: fixture.ws1)
                let first = try XCTUnwrap(columns[0].windowNodes.first)
                let second = try XCTUnwrap(columns[1].windowNodes.first)
                manager.withNiriViewportState(for: fixture.ws1) { state in
                    state.selectedNodeId = first.id
                    state.activeColumnIndex = 0
                }
                let pendingFocusBeforeScroll = manager.pendingFocusedToken
                controller.mouseEventHandler.handleScrollWheelFromTap(MouseScrollIntake(
                    location: CGPoint(x: 800, y: 450),
                    deltaX: horizontal ? delta : 0,
                    deltaY: horizontal ? 0 : delta,
                    momentumPhase: 0, phase: 0,
                    modifiersRawValue: controller.settings.gestures.scrollModifierKey.cgEventFlag.rawValue,
                    isContinuous: true
                ))

                let advancesColumn = sensitivity == fasterSensitivity
                XCTAssertEqual(
                    manager.niriViewportState(for: fixture.ws1).selectedNodeId,
                    advancesColumn ? second.id : first.id
                )
                XCTAssertEqual(manager.pendingFocusedToken, advancesColumn ? second.token : pendingFocusBeforeScroll)
                let state = controller.mouseEventHandler.state
                let tracker = horizontal ? state.horizontalWheelTracker : state.verticalWheelTracker
                XCTAssertEqual(tracker.accumulator, advancesColumn ? 0 : delta * CGFloat(defaultSensitivity))
            }
        }
    }

    func testParkingEdgesAllowGestureFramesAndDrainQueuedInputWhileOtherOwnedSurfacesBlock() throws {
        for kind in [SurfaceKind.parkingEdgeMask, .utility] {
            let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
            try addColumnGestureWindows(to: fixture)
            let controller = fixture.controller
            let handler = controller.mouseEventHandler
            controller.setAnimationsEnabled(false)
            let frame = ParkingEdgeMaskKey.Side.left.frame(in: fixture.monitor.frame)
            let location = frame.center
            let surfaceId = "gesture-edge-input-test"
            controller.ownedWindowRegistry.registerWindowNumber(
                surfaceId: surfaceId,
                policy: SurfacePolicy(
                    kind: kind, hitTestPolicy: .interactive, capturePolicy: .excluded,
                    suppressesManagedFocusRecovery: false
                ),
                windowNumber: 999_302, frameProvider: { frame }, visibilityProvider: { true }
            )
            controller.eventIntake.open(sink: controller.eventInterpreter)
            defer {
                controller.eventIntake.close()
                controller.ownedWindowRegistry.unregister(surfaceId: surfaceId)
            }
            XCTAssertTrue(handler.shouldBlockOwnWindowInput(at: location))
            XCTAssertFalse(handler.dispatchMouseDown(at: location, modifiers: []))
            handler.receiveTapMouseMoved(at: location, modifiersRawValue: 0)
            sendFrame(fixture, phase: .began, fingers: 3, x: 0.8, y: 0.5, at: 100, location: location)
            let allowsGesture = kind == .parkingEdgeMask
            XCTAssertEqual(handler.state.latestFocusFollowsMouseSample?.location, allowsGesture ? location : nil)
            XCTAssertEqual(handler.tapInputs.gesturePhase, allowsGesture ? .armed : .idle)
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.74, y: 0.5, at: 100.1, location: location)
            XCTAssertEqual(handler.isViewportGestureActive, allowsGesture)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.2, location: location)
        }
    }

    func testParkingEdgesAllowWheelClaimAndExecutionWhileOtherOwnedSurfacesBlock() throws {
        for kind in [SurfaceKind.parkingEdgeMask, .utility] {
            let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
            try addColumnGestureWindows(to: fixture)
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let columns = try XCTUnwrap(controller.niriEngine).columns(in: fixture.ws1)
            let first = try XCTUnwrap(columns[0].windowNodes.first)
            let second = try XCTUnwrap(columns[1].windowNodes.first)
            manager.withNiriViewportState(for: fixture.ws1) { state in
                state.selectedNodeId = first.id
                state.activeColumnIndex = 0
            }
            let frame = ParkingEdgeMaskKey.Side.left.frame(in: fixture.monitor.frame)
            let surfaceId = "wheel-edge-input-test"
            controller.ownedWindowRegistry.registerWindowNumber(
                surfaceId: surfaceId,
                policy: SurfacePolicy(
                    kind: kind, hitTestPolicy: .interactive, capturePolicy: .excluded,
                    suppressesManagedFocusRecovery: false
                ),
                windowNumber: 999_303, frameProvider: { frame }, visibilityProvider: { true }
            )
            controller.eventIntake.open(sink: controller.eventInterpreter)
            defer {
                controller.eventIntake.close()
                controller.ownedWindowRegistry.unregister(surfaceId: surfaceId)
            }
            let payload = MouseScrollIntake(
                location: frame.center, deltaX: 120, deltaY: 0, momentumPhase: 0, phase: 0,
                modifiersRawValue: controller.settings.gestures.scrollModifierKey.cgEventFlag.rawValue
            )
            let allowsWheel = kind == .parkingEdgeMask
            XCTAssertEqual(controller.mouseEventHandler.receiveTapScrollWheel(payload), allowsWheel)
            controller.eventIntake.drainNow()
            XCTAssertEqual(
                manager.niriViewportState(for: fixture.ws1).selectedNodeId,
                allowsWheel ? second.id : first.id
            )
        }
    }

    func testScrollModifierChoicesClaimOnlyMatchingVerticalWheelEventsAndAdvanceOneColumn() throws {
        let event = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
            wheel1: 1, wheel2: 0, wheel3: 0
        ))
        for modifier in ScrollModifierKey.allCases {
            let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
            try addColumnGestureWindows(to: fixture)
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let columns = try XCTUnwrap(controller.niriEngine).columns(in: fixture.ws1)
            let first = try XCTUnwrap(columns[0].windowNodes.first)
            let second = try XCTUnwrap(columns[1].windowNodes.first)
            manager.withNiriViewportState(for: fixture.ws1) { state in
                state.selectedNodeId = first.id
                state.activeColumnIndex = 0
            }
            controller.settings.gestures.scrollModifierKey = modifier
            controller.eventIntake.open(sink: controller.eventInterpreter)
            defer { controller.eventIntake.close() }
            let required = modifier.cgEventFlag
            let flags: [CGEventFlags] = [.maskAlternate, .maskControl, .maskCommand, .maskShift]
            let mismatches = flags.map { CGEventFlags(rawValue: required.rawValue ^ $0.rawValue) }
            let pendingFocusBeforeMismatch = manager.pendingFocusedToken
            for mismatch in mismatches {
                let payload = MouseEventHandler.scrollPayload(
                    event, at: CGPoint(x: 800, y: 450), modifiersRawValue: mismatch.rawValue
                )
                XCTAssertFalse(controller.mouseEventHandler.receiveTapScrollWheel(payload.payload), modifier.rawValue)
                controller.eventIntake.drainNow()
                XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).selectedNodeId, first.id)
                XCTAssertEqual(manager.pendingFocusedToken, pendingFocusBeforeMismatch)
            }
            let payload = MouseEventHandler.scrollPayload(
                event, at: CGPoint(x: 800, y: 450), modifiersRawValue: required.rawValue
            )
            XCTAssertTrue(controller.mouseEventHandler.receiveTapScrollWheel(payload.payload), modifier.rawValue)
            controller.eventIntake.drainNow()
            XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).selectedNodeId, second.id)
            XCTAssertEqual(manager.pendingFocusedToken, second.token)
        }
    }

    func testCoalescedDiscreteWheelEventsKeepBothTicksAndFocusOnlyFinalColumn() throws {
        var focusedWindowIds: [UInt32] = []
        var raiseCount = 0
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { _, windowId, _ in focusedWindowIds.append(windowId) },
                raiseWindow: { _ in raiseCount += 1 }
            )
        )
        try addColumnGestureWindows(to: fixture)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let columns = try XCTUnwrap(controller.niriEngine).columns(in: fixture.ws1)
        let first = try XCTUnwrap(columns[0].windowNodes.first)
        let last = try XCTUnwrap(columns[2].windowNodes.first)
        manager.withNiriViewportState(for: fixture.ws1) { state in
            state.selectedNodeId = first.id
            state.activeColumnIndex = 0
        }
        controller.eventIntake.open(sink: controller.eventInterpreter)
        defer { controller.eventIntake.close() }
        for delta: Int32 in [1, 10] {
            let event = try XCTUnwrap(CGEvent(
                scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                wheel1: delta, wheel2: 0, wheel3: 0
            ))
            let payload = MouseEventHandler.scrollPayload(
                event, at: CGPoint(x: 800, y: 450),
                modifiersRawValue: CGEventFlags([.maskAlternate, .maskShift]).rawValue
            )
            XCTAssertTrue(controller.mouseEventHandler.receiveTapScrollWheel(
                payload.payload, traceMetadata: payload.traceMetadata
            ))
        }
        XCTAssertTrue(focusedWindowIds.isEmpty)
        controller.eventIntake.drainNow()
        XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).selectedNodeId, last.id)
        XCTAssertEqual(manager.pendingFocusedToken, last.token)
        XCTAssertEqual(focusedWindowIds, [UInt32(last.token.windowId)])
        XCTAssertEqual(raiseCount, 0)
        let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
        XCTAssertTrue(controller.intentLedger.defersRetryRaise(for: request))
    }

    private struct Fixture {
        let controller: WMController
        let monitor: Monitor
        let ws1: WorkspaceDescriptor.ID
        let ws2: WorkspaceDescriptor.ID
        let ws3: WorkspaceDescriptor.ID
    }

    private func makeSettings() -> SettingsStore {
        let root = TestTemporaryDirectory.make(prefix: "TrackpadWorkspaceGestureTests")
        return SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state", isDirectory: true),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
    }

    private func makeFixture(
        workspaceSwipeEnabled: Bool = true,
        workspaceFingers: GestureFingerCount = .three,
        workspaceAxis: WorkspaceSwipeAxis = .vertical,
        scrollGestureEnabled: Bool = false,
        columnFingers: ThreeOrFourFingerCount = .three,
        enableNiri: Bool = true,
        windowFocusOperations: WindowFocusOperations = WindowFocusOperations(
            activateApp: { _ in },
            focusSpecificWindow: { _, _, _ in },
            raiseWindow: { _ in }
        )
    ) throws -> Fixture {
        let controller = WMController(
            settings: makeSettings(),
            windowFocusOperations: windowFocusOperations
        )
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        controller.layoutRefreshController.workspaceSwipe = WorkspaceSwipePresentation(
            refreshController: controller.layoutRefreshController,
            previewSurface: WorkspaceSwipePreview(
                ownedWindowRegistry: controller.ownedWindowRegistry,
                hasCaptureAccess: { false }
            )
        )
        controller.settings.gestures.scrollEnabled = scrollGestureEnabled
        controller.settings.gestures.fingerCount = columnFingers
        controller.settings.gestures.workspaceSwipeEnabled = workspaceSwipeEnabled
        controller.settings.gestures.workspaceSwipeFingerCount = workspaceFingers
        controller.settings.gestures.workspaceSwipeAxis = workspaceAxis
        if enableNiri {
            controller.enableNiriLayout()
        }
        let fixtureDisplayId = CGDirectDisplayID.max
        let monitor = Monitor(
            id: .init(displayId: fixtureDisplayId),
            displayId: fixtureDisplayId,
            frame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            hasNotch: false,
            name: "Test"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let ws1 = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let ws2 = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "2", createIfMissing: true))
        let ws3 = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "3", createIfMissing: true))
        XCTAssertTrue(controller.workspaceManager.setActiveWorkspace(ws1, on: monitor.id))
        return Fixture(controller: controller, monitor: monitor, ws1: ws1, ws2: ws2, ws3: ws3)
    }

    private func activeWorkspace(_ fixture: Fixture) -> WorkspaceDescriptor.ID? {
        fixture.controller.workspaceManager.activeWorkspaceOrFirst(on: fixture.monitor.id)?.id
    }

    private func addManagedWindow(
        to workspaceId: WorkspaceDescriptor.ID,
        controller: WMController,
        pid: pid_t,
        windowId: Int
    ) -> WindowToken {
        controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId
        )
    }

    @discardableResult
    private func addColumnGestureWindows(to fixture: Fixture, sameApp: Bool = false) throws -> [WindowToken] {
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        let windows = (0 ..< 3).map { index in
            let token = addManagedWindow(
                to: fixture.ws1,
                controller: fixture.controller,
                pid: pid_t(sameApp ? 7_001 : 7_001 + index),
                windowId: 7_101 + index
            )
            _ = engine.addWindow(token: token, to: fixture.ws1, afterSelection: nil)
            return token
        }
        for column in engine.columns(in: fixture.ws1) {
            column.cachedWidth = 700
        }
        return windows
    }

    private static let columnGestureSampleInterval: TimeInterval = 0.01

    private func beginCommittedColumnGesture(
        _ fixture: Fixture,
        location: CGPoint = CGPoint(x: 800, y: 450)
    ) -> TimeInterval {
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.8, y: 0.5, at: time, location: location)
        for step in 1 ... 4 {
            time += Self.columnGestureSampleInterval
            sendFrame(
                fixture,
                phase: .changed,
                fingers: 3,
                x: 0.8 - 0.03 * CGFloat(step),
                y: 0.5,
                at: time,
                location: location
            )
        }
        XCTAssertTrue(fixture.controller.mouseEventHandler.isViewportGestureActive)
        for _ in 0 ..< 20 {
            time += Self.columnGestureSampleInterval
            sendFrame(
                fixture,
                phase: .changed,
                fingers: 3,
                x: 0.68,
                y: 0.5,
                at: time,
                location: location
            )
        }
        return time
    }

    private func configureSecondMonitor(
        _ fixture: Fixture,
        workspaceNames: Set<String> = ["6", "7"]
    ) throws -> (monitor: Monitor, workspaceIds: [WorkspaceDescriptor.ID]) {
        let monitor = Monitor(
            id: .init(displayId: 2),
            displayId: 2,
            frame: CGRect(x: 1600, y: 0, width: 1600, height: 900),
            visibleFrame: CGRect(x: 1600, y: 0, width: 1600, height: 900),
            hasNotch: false,
            name: "TestB"
        )
        let controller = fixture.controller
        controller.settings.workspaces.configurations = controller.settings.workspaces.configurations
            .map { configuration in
                var configuration = configuration
                configuration.monitorAssignment = workspaceNames.contains(configuration.name)
                    ? .specificDisplay(OutputId(from: monitor))
                    : .specificDisplay(OutputId(from: fixture.monitor))
                return configuration
            }
        controller.workspaceManager.applyMonitorConfigurationChange([fixture.monitor, monitor])
        controller.workspaceManager.applySettings()
        let workspaceIds = try workspaceNames.sorted().map { name in
            try XCTUnwrap(controller.workspaceManager.workspaceId(for: name, createIfMissing: true))
        }
        return (monitor, workspaceIds)
    }

    private func withBlockedLayoutRefreshes<T>(
        _ fixture: Fixture,
        _ body: () throws -> T
    ) throws -> T {
        try LayoutRefreshTestSupport.withBlocked(
            fixture.controller, in: fixture.ws1, reason: .workspaceTransition, body
        )
    }

    private func touches(_ count: Int, x: CGFloat, y: CGFloat) -> [MouseEventHandler.GestureTouchSample] {
        (0 ..< count).map { _ in
            MouseEventHandler.GestureTouchSample(phase: .moved, normalizedPosition: CGPoint(x: x, y: y))
        }
    }

    private func sendFrame(
        _ fixture: Fixture,
        phase: NSEvent.Phase,
        fingers: Int,
        x: CGFloat,
        y: CGFloat,
        at timestamp: TimeInterval,
        location: CGPoint = CGPoint(x: 800, y: 450),
        senderId: UInt64? = 0x637,
        slot: Int = 0
    ) {
        let handler = fixture.controller.mouseEventHandler
        var contacts = handler.state.contactSessions
        if contacts.generation == 0 { contacts.generation = 1 }
        if fingers > 0, phase == .began || contacts.sessions[slot] == 0 {
            contacts.sessions[slot] += 1
            handler.updateContactSessions(contacts)
        }
        let contact = MultitouchContactSession(
            generation: contacts.generation, slot: slot, session: contacts.sessions[slot], senderId: senderId
        )
        let snapshot = MouseEventHandler.GestureEventSnapshot(
            location: location,
            phaseRawValue: phase.rawValue,
            timestamp: timestamp,
            touches: phase == .ended || phase == .cancelled ? [] : touches(fingers, x: x, y: y),
            contactSession: contact
        )
        fixture.controller.mouseEventHandler.receiveTapGestureEvent(snapshot)
    }

    private func performVerticalSwipe(
        _ fixture: Fixture,
        fingers: Int = 3,
        from startY: CGFloat = 0.2,
        totalUnits: CGFloat,
        startTime: TimeInterval,
        endPhase: NSEvent.Phase = .ended,
        location: CGPoint = CGPoint(x: 800, y: 450)
    ) -> TimeInterval {
        let steps = 8
        let stepNormalized = totalUnits / 500.0 / CGFloat(steps)
        var time = startTime
        sendFrame(fixture, phase: .began, fingers: fingers, x: 0.5, y: startY, at: time, location: location)
        for step in 1 ... steps {
            time += 0.01
            sendFrame(
                fixture,
                phase: .changed,
                fingers: fingers,
                x: 0.5,
                y: startY + stepNormalized * CGFloat(step),
                at: time,
                location: location
            )
        }
        time += 0.01
        sendFrame(fixture, phase: endPhase, fingers: 0, x: 0, y: 0, at: time, location: location)
        return time
    }

    func testVerticalSwipeSwitchesToNextWorkspaceExactlyOnce() throws {
        let fixture = try makeFixture()
        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    private func sendDiagonalStart(_ fixture: Fixture, fingers: Int) {
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: fingers, x: 0.5, y: 0.2, at: time)
        for (x, y) in [(0.528, 0.22), (0.53, 0.26), (0.53, 0.36), (0.53, 0.46), (0.53, 0.56), (0.53, 0.66)] {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: fingers, x: x, y: y, at: time)
        }
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + 0.01)
    }

    func testDiagonalStartWaitsForItsDirectionInsteadOfDroppingTheSwipe() throws {
        let fixture = try makeFixture(enableNiri: false)
        sendDiagonalStart(fixture, fingers: 3)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    func testTwoFingerDiagonalStartStillDropsLikeAnAppScroll() throws {
        let fixture = try makeFixture(workspaceFingers: .two, enableNiri: false)
        sendDiagonalStart(fixture, fingers: TrackpadGestureIntent.appScrollFingerCount)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testWaitingDiagonalStartDoesNotInflateTheReleaseVelocity() throws {
        let fixture = try makeFixture(enableNiri: false)
        let handler = fixture.controller.mouseEventHandler
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        let held = [(0.528, 0.22), (0.529, 0.221), (0.530, 0.222), (0.531, 0.223), (0.532, 0.224), (0.532, 0.225)]
        for (x, y) in held {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: x, y: y, at: time)
        }
        XCTAssertEqual(handler.tapInputs.gesturePhase, .armed)
        time += 0.01
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.532, y: 0.25, at: time)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + 0.01)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testClearlyOffAxisStartIsStillDroppedUntilLift() throws {
        let fixture = try makeFixture(enableNiri: false)
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        for (x, y) in [(0.54, 0.205), (0.54, 0.3), (0.54, 0.44), (0.54, 0.64)] {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: x, y: y, at: time)
        }
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + 0.01)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testVerticalSwipeDownSwitchesToPreviousWithWrapAround() throws {
        let fixture = try makeFixture()
        let lastWorkspace = fixture.controller.workspaceManager.workspaces(on: fixture.monitor.id).last?.id
        XCTAssertNotEqual(lastWorkspace, fixture.ws1)
        _ = performVerticalSwipe(fixture, totalUnits: -220, startTime: 100)
        XCTAssertEqual(activeWorkspace(fixture), lastWorkspace)
    }

    func testInvertedDirectionFlipsVerticalMapping() throws {
        let fixture = try makeFixture()
        fixture.controller.settings.gestures.invertDirection = false
        let lastWorkspace = fixture.controller.workspaceManager.workspaces(on: fixture.monitor.id).last?.id
        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)
        XCTAssertEqual(activeWorkspace(fixture), lastWorkspace)
    }

    func testSlowDragBelowDistanceThresholdDoesNotSwitch() throws {
        let fixture = try makeFixture()
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        for step in 1 ... 5 {
            time += 0.02
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.2 + 0.024 * CGFloat(step), at: time)
        }
        for _ in 0 ..< 10 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.32, at: time)
        }
        time += 0.005
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testWorkspaceSwipeSensitivityScalesDiscreteSwipeTravel() throws {
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let travel = TrackpadGestureIntent.workspaceSwipeTriggerUnits * 3 / 4 / units
        let start: CGFloat = 0.2
        let steps = 12
        let stepTime: TimeInterval = 0.05
        for (sensitivity, switches) in [(1.0, false), (2.0, true)] {
            let fixture = try makeFixture()
            fixture.controller.motionPolicy.animationsEnabled = false
            fixture.controller.settings.gestures.workspaceSwipeSensitivity = sensitivity
            var time: TimeInterval = 100
            sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: start, at: time)
            for step in 1 ... steps {
                time += stepTime
                let y = start + travel * CGFloat(step) / CGFloat(steps)
                sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: y, at: time)
            }
            XCTAssertEqual(activeWorkspace(fixture), switches ? fixture.ws2 : fixture.ws1, "\(sensitivity)")
            let settled = time + SwipeTracker.defaultHistoryLimit + stepTime
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: settled)
            XCTAssertEqual(activeWorkspace(fixture), switches ? fixture.ws2 : fixture.ws1, "\(sensitivity)")
        }
    }

    func testWorkspaceSwipeSensitivityScalesTheReleaseFlick() throws {
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let samplesInHistory = 2
        let interval = SwipeTracker.defaultHistoryLimit * 3 / 4
        let velocity = WorkspaceSwipeMotion.travelUnits * 2
        let stepUnits = velocity * interval * Double(samplesInHistory - 1) / Double(samplesInHistory)
        let step = CGFloat(stepUnits) / units
        let start: CGFloat = 0.2
        for (sensitivity, switches) in [(1.0, false), (2.0, true)] {
            let fixture = try makeFixture()
            fixture.controller.motionPolicy.animationsEnabled = false
            fixture.controller.settings.gestures.workspaceSwipeSensitivity = sensitivity
            var time: TimeInterval = 100
            sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: start, at: time)
            for sample in 1 ... samplesInHistory {
                time += interval
                sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: start + step * CGFloat(sample), at: time)
            }
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws1, "\(sensitivity)")
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
            XCTAssertEqual(activeWorkspace(fixture), switches ? fixture.ws2 : fixture.ws1, "\(sensitivity)")
        }
    }

    func testFastFlickBelowDistanceThresholdSwitchesOnReleaseButNeverOnCancel() throws {
        let cases: [(label: String, phase: NSEvent.Phase, switches: Bool)] = [
            ("ended", .ended, true),
            ("cancelled", .cancelled, false)
        ]
        for (label, phase, switches) in cases {
            let fixture = try makeFixture()
            fixture.controller.motionPolicy.animationsEnabled = false
            sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.24, at: 100.02)
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws1, label)
            sendFrame(fixture, phase: phase, fingers: 0, x: 0, y: 0, at: 100.04)
            XCTAssertEqual(activeWorkspace(fixture), switches ? fixture.ws2 : fixture.ws1, label)
        }
    }

    func testModerateFlickSwitchesWithAnimationsDisabled() throws {
        let fixture = try makeFixture()
        fixture.controller.motionPolicy.animationsEnabled = false

        _ = performVerticalSwipe(fixture, totalUnits: 50, startTime: 100)

        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    func testAReleaseWithoutAPreviewFollowsThePreviewsRule() throws {
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let threshold = TrackpadGestureIntent.recognitionThreshold
        let frame: TimeInterval = 0.01
        var outcomes: Set<Bool> = []
        for travel in stride(
            from: threshold * 1.5,
            to: TrackpadGestureIntent.workspaceSwipeTriggerUnits,
            by: threshold
        ) {
            for (steps, slant) in [(5, 0.0), (5, 0.6), (12, 0.0)] {
                let fixture = try makeFixture()
                fixture.controller.motionPolicy.animationsEnabled = false
                let step = travel / CGFloat(steps)
                var preview: WorkspaceSwipeMotion?
                var time: TimeInterval = 100
                sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
                for index in 1 ... steps {
                    time += frame
                    let y = step * CGFloat(index), x = y * slant
                    sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5 + x / units, y: 0.2 + y / units, at: time)
                    if preview == nil, TrackpadGestureIntent.reachedRecognitionThreshold(x: x, y: y) {
                        preview = WorkspaceSwipeMotion(
                            cumulativeUnits: y, timestamp: time,
                            recognitionMovement: SwipeEvent(delta: step, timestamp: time - frame)
                        )
                    }
                    preview?.update(cumulativeUnits: y, timestamp: time)
                }
                time += frame
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
                let motion = try XCTUnwrap(preview)
                XCTAssertTrue(motion.release(timestamp: time, allowFlick: true, animationTime: time))
                let switches = motion.target == 1
                XCTAssertEqual(
                    activeWorkspace(fixture),
                    switches ? fixture.ws2 : fixture.ws1,
                    "\(travel) \(steps) \(slant)"
                )
                outcomes.insert(switches)
            }
        }
        XCTAssertEqual(outcomes, [true, false])
    }

    func testReverseAfterCommitDoesNotProjectTheOriginalWorkspaceSwitch() throws {
        let fixture = try makeFixture()
        fixture.controller.motionPolicy.animationsEnabled = false

        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.32, at: 100.01)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.32, at: 100.10)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.30, at: 100.11)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.28, at: 100.12)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.26, at: 100.13)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.14)

        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testCommitCrossingFrameContributesExactlyOneVelocitySample() throws {
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let steps = 3
        let step = TrackpadGestureIntent.recognitionThreshold * 5 / 8
        let interval = WorkspaceSwipeMotion.releaseHistory / 5
        func projected(countingCrossingFrame count: Int) -> Double {
            let samples = Double(steps - 1 + count)
            let velocity = samples * Double(step) / (Double(steps) * interval)
            return WorkspaceSwipeMotion.projectedProgress(
                from: Double(step) / WorkspaceSwipeMotion.travelUnits,
                velocity: velocity / WorkspaceSwipeMotion.travelUnits
            )
        }
        XCTAssertLessThan(projected(countingCrossingFrame: 1), WorkspaceSwipeMotion.commitProgress)
        XCTAssertGreaterThan(projected(countingCrossingFrame: 2), WorkspaceSwipeMotion.commitProgress)

        let fixture = try makeFixture()
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        for index in 1 ... steps {
            time += interval
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.2 + step * CGFloat(index) / units, at: time)
        }
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testTerminalFrameClearsLatchesWhenPreconditionsFail() throws {
        let fixture = try makeFixture()
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        time += 0.01
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.24, at: time)
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .committed)

        fixture.controller.isEnabled = false
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)

        let handler = fixture.controller.mouseEventHandler
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(handler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)

        fixture.controller.isEnabled = true
        time += 0.01
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .armed)
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
    }

    func testClaimedSessionConsumesScrollAfterEligibilityChanges() throws {
        let fixture = try makeFixture()
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        time += 0.01
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.24, at: time)
        XCTAssertTrue(fixture.controller.mouseEventHandler.isTrackpadSwipeSessionActive)

        fixture.controller.isEnabled = false
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.changed.rawValue))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 2, phase: 0))

        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        let handler = fixture.controller.mouseEventHandler
        XCTAssertFalse(handler.isTrackpadSwipeSessionActive)
        XCTAssertFalse(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(handler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
        XCTAssertTrue(handler.tapInputs.suppressTrackpadMomentumScroll)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 2, phase: 0))
    }

    func testClaimedSessionConsumesPhaseLessScrollEvents() throws {
        let fixture = try makeFixture()
        let handler = fixture.controller.mouseEventHandler

        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)

        XCTAssertTrue(handler.isTrackpadSwipeSessionActive)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
    }

    func testCompletedWorkspaceSwipeConsumesPhaseLessScrollTail() throws {
        let fixture = try makeFixture()
        let handler = fixture.controller.mouseEventHandler

        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)

        XCTAssertFalse(handler.isTrackpadSwipeSessionActive)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
    }

    func testRapidSuccessiveSwipesRejectStaleFocusHandoff() throws {
        var focusedWindowIds: [UInt32] = []
        let fixture = try makeFixture(
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { _, windowId, _ in focusedWindowIds.append(windowId) },
                raiseWindow: { _ in }
            )
        )
        fixture.controller.layoutRefreshController.resetState()
        let manager = fixture.controller.workspaceManager
        let ws2Token = addManagedWindow(
            to: fixture.ws2,
            controller: fixture.controller,
            pid: 7_002,
            windowId: 7_102
        )
        let ws3Token = addManagedWindow(
            to: fixture.ws3,
            controller: fixture.controller,
            pid: 7_003,
            windowId: 7_103
        )
        XCTAssertTrue(manager.rememberFocus(ws2Token, in: fixture.ws2))
        XCTAssertTrue(manager.rememberFocus(ws3Token, in: fixture.ws3))

        try withBlockedLayoutRefreshes(fixture) {
            let firstEnd = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)
            _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: firstEnd + 0.05)

            let actions = try XCTUnwrap(
                fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions
            )
            XCTAssertEqual(actions.count, 2)
            XCTAssertFalse(actions[0].isCurrent(using: manager))
            XCTAssertTrue(actions[1].isCurrent(using: manager))
            for action in actions {
                action.runIfCurrent(using: manager)
            }

            XCTAssertEqual(activeWorkspace(fixture), fixture.ws3)
            XCTAssertEqual(focusedWindowIds, [UInt32(ws3Token.windowId)])
        }
    }

    func testEmptyWorkspaceTargetClearsManagedFocusAfterLayout() throws {
        var activatedPIDs: [pid_t] = []
        let fixture = try makeFixture(
            windowFocusOperations: WindowFocusOperations(
                activateApp: { activatedPIDs.append($0) },
                focusSpecificWindow: { _, _, _ in },
                raiseWindow: { _ in }
            )
        )
        fixture.controller.layoutRefreshController.resetState()
        let manager = fixture.controller.workspaceManager
        XCTAssertFalse(manager.nativeFocusOwner.isExternal)

        try withBlockedLayoutRefreshes(fixture) {
            fixture.controller.workspaceNavigationHandler.switchWorkspaceRelative(isNext: true)
            let action = try XCTUnwrap(
                fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions.first
            )
            XCTAssertTrue(action.isCurrent(using: manager))
            XCTAssertTrue(activatedPIDs.isEmpty)
            action.runIfCurrent(using: manager)

            XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
            XCTAssertEqual(manager.nativeFocusOwner, .none)
            XCTAssertNil(manager.pendingFocusedToken)
            XCTAssertEqual(activatedPIDs, [getpid()])
        }
    }

    func testEmptyWorkspaceTargetClearsManagedFocusWhenLayoutIsInvalidated() throws {
        var activatedPIDs: [pid_t] = []
        let fixture = try makeFixture(
            windowFocusOperations: WindowFocusOperations(
                activateApp: { activatedPIDs.append($0) },
                focusSpecificWindow: { _, _, _ in },
                raiseWindow: { _ in }
            )
        )
        fixture.controller.layoutRefreshController.resetState()
        let manager = fixture.controller.workspaceManager
        let token = addManagedWindow(to: fixture.ws1, controller: fixture.controller, pid: 7_010, windowId: 7_110)
        XCTAssertTrue(manager.confirmManagedFocus(token, in: fixture.ws1, activateWorkspaceOnMonitor: false))
        XCTAssertEqual(manager.nativeFocusOwner, .managed(token))

        try withBlockedLayoutRefreshes(fixture) {
            fixture.controller.workspaceNavigationHandler.switchWorkspaceRelative(isNext: true)
            manager.invalidateLayout(for: [fixture.ws2])
            let action = try XCTUnwrap(
                fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions.first
            )
            XCTAssertFalse(action.isCurrent(using: manager))
            action.runIfCurrent(using: manager)

            XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
            XCTAssertEqual(manager.nativeFocusOwner, .none)
            XCTAssertNil(manager.pendingFocusedToken)
            XCTAssertEqual(activatedPIDs, [getpid()])
        }
    }

    func testRapidSwipeThroughEmptyWorkspaceRejectsStaleClear() throws {
        var activatedPIDs: [pid_t] = []
        var focusedWindowIds: [UInt32] = []
        let fixture = try makeFixture(
            windowFocusOperations: WindowFocusOperations(
                activateApp: { activatedPIDs.append($0) },
                focusSpecificWindow: { _, windowId, _ in focusedWindowIds.append(windowId) },
                raiseWindow: { _ in }
            )
        )
        fixture.controller.layoutRefreshController.resetState()
        let manager = fixture.controller.workspaceManager
        let ws1Token = addManagedWindow(to: fixture.ws1, controller: fixture.controller, pid: 7_011, windowId: 7_111)
        let ws3Token = addManagedWindow(to: fixture.ws3, controller: fixture.controller, pid: 7_013, windowId: 7_113)
        XCTAssertTrue(manager.confirmManagedFocus(ws1Token, in: fixture.ws1, activateWorkspaceOnMonitor: false))
        XCTAssertTrue(manager.rememberFocus(ws3Token, in: fixture.ws3))

        try withBlockedLayoutRefreshes(fixture) {
            let firstEnd = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)
            _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: firstEnd + 0.05)

            let actions = try XCTUnwrap(
                fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions
            )
            XCTAssertEqual(actions.count, 2)
            XCTAssertFalse(actions[0].isCurrent(using: manager))
            XCTAssertTrue(actions[1].isCurrent(using: manager))
            for action in actions {
                action.runIfCurrent(using: manager)
            }

            XCTAssertEqual(activeWorkspace(fixture), fixture.ws3)
            XCTAssertEqual(focusedWindowIds, [UInt32(ws3Token.windowId)])
            XCTAssertEqual(manager.pendingFocusedToken, ws3Token)
            XCTAssertEqual(manager.nativeFocusOwner, .managed(ws1Token))
            XCTAssertFalse(activatedPIDs.contains(getpid()))
        }
    }

    func testSharedColumnSwipeDoesNotPrepareAWorkspaceOrRequestItsSnapshot() async throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let controller = fixture.controller
        controller.setAnimationsEnabled(true)
        var captures: [CGRect] = []
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: controller.ownedWindowRegistry,
            hasCaptureAccess: { true },
            captureDisplay: { _, frame in
                captures.append(frame)
                return nil
            }
        )
        let swipe = WorkspaceSwipePresentation(
            refreshController: controller.layoutRefreshController, previewSurface: preview
        )
        controller.layoutRefreshController.workspaceSwipe = swipe
        defer { swipe.cancel(reason: "test-complete") }
        let fingers = controller.settings.gestures.fingerCount.rawValue
        XCTAssertEqual(fingers, controller.settings.gestures.workspaceSwipeFingerCount.rawValue)
        let start = CGPoint(x: 0.5, y: 0.5)
        let distance = Self.recognitionDistance * 2
        sendFrame(fixture, phase: .began, fingers: fingers, x: start.x, y: start.y, at: 0)
        XCTAssertNil(swipe.preparation)
        await preview.sourceSnapshotTask?.value
        XCTAssertTrue(captures.isEmpty, "Unexpected display snapshot requests: \(captures)")
        sendFrame(
            fixture, phase: .changed, fingers: fingers, x: start.x + distance, y: start.y, at: Self.sampleInterval
        )
        XCTAssertTrue(controller.mouseEventHandler.isViewportGestureActive)
        XCTAssertNil(swipe.preparation)
        XCTAssertNil(preview.sourceSnapshotTask)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: Self.sampleInterval * 2)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testVerticalPreviewStartsOnFirstMotionWhenSharedAndOnContactWhenDedicated() async throws {
        for workspaceFingers in [GestureFingerCount.three, .four] {
            let fixture = try makeFixture(workspaceFingers: workspaceFingers, scrollGestureEnabled: true)
            let controller = fixture.controller
            controller.setAnimationsEnabled(true)
            let fingers = workspaceFingers.rawValue
            let shared = fingers == controller.settings.gestures.fingerCount.rawValue
            let wallpaper = OverviewWallpaperCache { frame in
                CGContext(
                    data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )?.makeImage()
            }
            wallpaper.desktopImageURL = { _ in nil }
            var requests = 0
            let preview = WorkspaceSwipePreview(
                ownedWindowRegistry: controller.ownedWindowRegistry,
                backdrop: WorkspaceSwipeBackdrop(wallpaperCache: wallpaper),
                hasCaptureAccess: { true },
                captureDisplay: { _, _ in
                    requests += 1
                    return nil
                }
            )
            let swipe = WorkspaceSwipePresentation(
                refreshController: controller.layoutRefreshController, previewSurface: preview
            )
            controller.layoutRefreshController.workspaceSwipe = swipe
            defer { swipe.cancel(reason: "test-complete") }
            let start = CGPoint(x: 0.5, y: 0.2)
            let travel = CGFloat(WorkspaceSwipeMotion.travelUnits) /
                MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
            var time: TimeInterval = 0
            func sample(_ phase: NSEvent.Phase, distance: CGFloat) {
                sendFrame(fixture, phase: phase, fingers: fingers, x: start.x, y: start.y + distance, at: time)
                time += Self.sampleInterval
            }
            sample(.began, distance: 0)
            XCTAssertEqual(preview.sourceSnapshotTask == nil, shared)
            sample(.changed, distance: Self.recognitionDistance / 2)
            XCTAssertNotNil(swipe.preparation)
            let task = try XCTUnwrap(preview.sourceSnapshotTask)
            await task.value
            XCTAssertEqual(requests, 1)
            sample(.changed, distance: Self.recognitionDistance)
            sample(.changed, distance: travel)
            XCTAssertEqual(controller.mouseEventHandler.state.activeGestureMode, .workspaceSwitch(axis: .vertical))
            XCTAssertNil(preview.sourceSnapshotTask)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
            let released = try XCTUnwrap(swipe.flight)
            let finalFrame = TimeInterval.greatestFiniteMagnitude
            XCTAssertTrue(released.motion.isComplete(at: finalFrame))
            swipe.tick(displayId: fixture.monitor.displayId, timestamp: finalFrame)
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
            XCTAssertEqual(requests, 1)
        }
    }

    func testSharedCountHorizontalSwipeRoutesToColumnScroll() throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let swipe = fixture.controller.layoutRefreshController.workspaceSwipe
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.2, y: 0.5, at: time)
        XCTAssertNil(swipe.preparation)
        for step in 1 ... 4 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.2 + 0.02 * CGFloat(step), y: 0.5, at: time)
            XCTAssertNil(swipe.preparation)
        }
        XCTAssertTrue(fixture.controller.mouseEventHandler.isViewportGestureActive)
        XCTAssertTrue(fixture.controller.mouseEventHandler.isTrackpadSwipeSessionActive)
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
    }

    func testSharedSwipePreparesOnceWhenMovementFavorsTheWorkspaceAxis() throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let controller = fixture.controller
        let refresh = controller.layoutRefreshController
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: controller.ownedWindowRegistry,
            hasCaptureAccess: { true },
            captureDisplay: { _, _ in nil }
        )
        refresh.workspaceSwipe = WorkspaceSwipePresentation(refreshController: refresh, previewSurface: preview)
        let fingers = controller.settings.gestures.workspaceSwipeFingerCount.rawValue
        let center = CGPoint(x: 0.5, y: 0.5)
        let drift = 1 / MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let diagonal = Self.recognitionDistance / 2
        let vertical = (diagonal + Self.recognitionDistance) / 2
        var time: TimeInterval = 0
        func sample(_ phase: NSEvent.Phase, x: CGFloat = 0, y: CGFloat = 0) {
            sendFrame(fixture, phase: phase, fingers: fingers, x: center.x + x, y: center.y + y, at: time)
            time += Self.sampleInterval
        }
        defer { sendFrame(fixture, phase: .cancelled, fingers: 0, x: 0, y: 0, at: time) }
        sample(.began)
        sample(.changed, y: drift)
        XCTAssertNil(preview.sourceSnapshotTask)
        sample(.changed, x: diagonal, y: diagonal + drift)
        XCTAssertNil(refresh.workspaceSwipe.preparation)
        XCTAssertNil(preview.sourceSnapshotTask)

        sample(.changed, x: drift, y: diagonal + drift)
        let capture = try XCTUnwrap(preview.sourceSnapshotTask)
        sample(.changed, x: drift, y: vertical)
        XCTAssertEqual(controller.mouseEventHandler.tapInputs.gesturePhase, .armed)
        XCTAssertEqual(preview.sourceSnapshotTask, capture)
    }

    func testDedicatedWorkspaceSwipePreparesOnContact() throws {
        let fixture = try makeFixture(workspaceFingers: .four, scrollGestureEnabled: true)
        let fingers = fixture.controller.settings.gestures.workspaceSwipeFingerCount.rawValue
        sendFrame(fixture, phase: .began, fingers: fingers, x: 0.5, y: 0.5, at: 0)
        XCTAssertNotNil(fixture.controller.layoutRefreshController.workspaceSwipe.preparation)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: Self.sampleInterval)
    }

    func testFastSharedSwipePreparesOnTheFirstMovementWhenItCommits() throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let fingers = fixture.controller.settings.gestures.workspaceSwipeFingerCount.rawValue
        let center = CGPoint(x: 0.5, y: 0.5)
        sendFrame(fixture, phase: .began, fingers: fingers, x: center.x, y: center.y, at: 0)
        sendFrame(
            fixture, phase: .changed, fingers: fingers, x: center.x, y: center.y + Self.recognitionDistance * 2,
            at: Self.sampleInterval
        )
        XCTAssertEqual(fixture.controller.mouseEventHandler.state.activeGestureMode, .workspaceSwitch(axis: .vertical))
        XCTAssertNotNil(fixture.controller.layoutRefreshController.workspaceSwipe.preparation)
        sendFrame(fixture, phase: .cancelled, fingers: 0, x: 0, y: 0, at: Self.sampleInterval * 2)
    }

    func testPhysicalAxisKeepsTheUndecidedTravelLimitInRawUnits() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false)
        let controller = fixture.controller
        controller.setAnimationsEnabled(false)
        controller.settings.gestures.overviewGestureEnabled = true
        controller.settings.gestures.overviewGestureFingerCount = .three
        let handler = controller.mouseEventHandler
        let pad = CGSize(width: 156, height: 96)
        let gestureUnits = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let oneUnit = 1 / gestureUnits
        let normalizedY = TrackpadGestureIntent.undecidedDirectionTravelLimit * 3 / 4 * oneUnit
        let normalizedX = normalizedY + oneUnit
        let center = CGPoint(x: 0.5, y: 0.5)
        let location = fixture.monitor.frame.center
        let contactCount = controller.settings.gestures.overviewGestureFingerCount.rawValue
        let beganTime: TimeInterval = 1
        func send(_ phase: NSEvent.Phase, point: CGPoint, timestamp: TimeInterval) {
            var frame = MouseEventHandler.GestureEventSnapshot(
                location: location, phaseRawValue: phase.rawValue, timestamp: timestamp,
                touches: Array(repeating: .init(phase: .moved, normalizedPosition: point), count: contactCount)
            )
            frame.surfaceAspectRatio = pad.height / pad.width
            handler.receiveTapGestureEvent(frame)
        }
        send(.began, point: center, timestamp: beganTime)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .armed)

        send(
            .changed,
            point: CGPoint(x: center.x + normalizedX, y: center.y + normalizedY),
            timestamp: beganTime.nextUp
        )
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
    }

    func testSwipeAxisFollowsThePhysicalDirectionOnTheSurface() async throws {
        for (degrees, expectsColumnScroll) in [(40.0, true), (50.0, false)] {
            let fixture = try makeFixture(scrollGestureEnabled: true)
            let pad = CGSize(width: 156, height: 96)
            let harness = try await installRecoveringMultitouchSource(
                fixture,
                surfaceAspectRatio: pad.height / pad.width
            )
            let generation = try XCTUnwrap(harness.source.diagnosticsSnapshot().activeGeneration)
            let contact = MultitouchContactSession(
                generation: generation, slot: 0, session: 1, senderId: Self.recoveringDeviceSenderId
            )
            let radians = degrees * .pi / 180
            let steps = 4
            let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
            let fullTravel = Double(TrackpadGestureIntent.recognitionThreshold * 2 / units * pad.width)
            for step in 0 ... steps {
                let travel = fullTravel * Double(step) / Double(steps)
                let touch = MultitouchGestureSource.RawTouch(
                    x: Float(0.3 + travel * cos(radians) / pad.width),
                    y: Float(0.3 + travel * sin(radians) / pad.height)
                )
                harness.source.handleRawFrame(
                    MultitouchGestureSource.RawFrame(
                        touches: [touch, touch, touch],
                        timestamp: 100 + 0.01 * Double(step)
                    ),
                    generation: generation,
                    location: CGPoint(x: 800, y: 450),
                    contactSession: contact
                )
            }
            XCTAssertEqual(
                fixture.controller.mouseEventHandler.state.activeGestureMode,
                expectsColumnScroll ? .columnScroll : .workspaceSwitch(axis: .vertical),
                "\(degrees) degrees"
            )
            await cleanupRecoveringMultitouchSource(fixture, harness: harness)
        }
    }

    func testSharedCountHorizontalSwipeAppliesAndFinalizesNiriViewport() throws {
        var finalOffsets: [TrackpadScrollStyle: CGFloat] = [:]
        var finalIndexes: [TrackpadScrollStyle: Int] = [:]
        var momentumViewportScale: CGFloat?

        for style in TrackpadScrollStyle.allCases {
            var focusedWindowIds: [UInt32] = []
            var submittedWindowIds: [UInt32] = []
            var raiseCount = 0
            let fixture = try makeFixture(
                scrollGestureEnabled: true,
                windowFocusOperations: WindowFocusOperations(
                    activateApp: { _ in },
                    focusSpecificWindow: { _, windowId, _ in focusedWindowIds.append(windowId) },
                    submitFocusSpecificWindow: { _, windowId, _ in submittedWindowIds.append(windowId) },
                    raiseWindow: { _ in raiseCount += 1 }
                )
            )
            fixture.controller.settings.gestures.trackpadScrollStyle = style
            let windows = try addColumnGestureWindows(to: fixture)
            let manager = fixture.controller.workspaceManager
            let driver = manager.animationDriver
            let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
            if style == .momentum {
                let geometry = fixture.controller.niriInteractionGeometry(for: fixture.monitor, scale: 2)
                momentumViewportScale = geometry.workingFrame.width / fixture.monitor.visibleFrame.width
            }

            var time = beginCommittedColumnGesture(fixture)

            XCTAssertTrue(driver.trackpadGestureActive(in: fixture.ws1))
            XCTAssertNotEqual(
                driver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset),
                semanticOffset
            )

            time += Self.columnGestureSampleInterval
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
            XCTAssertFalse(driver.hasGesture(in: fixture.ws1))
            XCTAssertTrue(driver.hasMotion(in: fixture.ws1))
            XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
            XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
            let finalState = manager.niriViewportState(for: fixture.ws1)
            finalOffsets[style] = finalState.viewOffset
            finalIndexes[style] = finalState.activeColumnIndex
            XCTAssertTrue(focusedWindowIds.isEmpty)
            XCTAssertEqual(raiseCount, 0)
            let landingWindow = windows[finalState.activeColumnIndex]
            XCTAssertEqual(submittedWindowIds, [UInt32(landingWindow.windowId)])
            let ledger = fixture.controller.intentLedger
            let request = try XCTUnwrap(ledger.activeManagedRequest)
            XCTAssertEqual(request.origin, .viewportGesture)
            XCTAssertEqual(ManagedFocusOrigin.pointerHover.merged(with: request.origin), .viewportGesture)
            XCTAssertTrue(request.origin.preservesViewportOnActivation)
            XCTAssertFalse(request.origin.allowsMouseToFocusedWarp)
            XCTAssertTrue(ledger.defersRetryRaise(for: request))
        }

        let snapOffset = try XCTUnwrap(finalOffsets[.snap])
        let momentumOffset = try XCTUnwrap(finalOffsets[.momentum])
        XCTAssertEqual(finalIndexes[.snap], 2)
        XCTAssertEqual(finalIndexes[.momentum], 0)
        XCTAssertLessThan(snapOffset, 0)
        let expectedOffset = try 300 * XCTUnwrap(momentumViewportScale)
        XCTAssertEqual(
            momentumOffset,
            expectedOffset,
            accuracy: CGFloat.rounding(operations: 6, at: 0.8) / (3 * 0.03) * expectedOffset
                + CGFloat.rounding(operations: 16, at: expectedOffset)
        )
        XCTAssertNotEqual(snapOffset, momentumOffset)
    }

    func testSnapReleaseFocusesTheLandingTileWithoutRaisingItThroughAScratchpad() throws {
        for animates in [true, false] {
            var focused: [UInt32] = []
            var samples: [Set<UInt32>] = []
            let fixture = try makeFixture(
                scrollGestureEnabled: true,
                windowFocusOperations: WindowFocusOperations(
                    activateApp: { _ in },
                    focusSpecificWindow: { _, id, _ in focused.append(id) },
                    submitFocusSpecificWindow: { _, id, _ in focused.append(id) },
                    raiseWindow: { _ in XCTFail("Raised the covered tile") },
                    hasOverlappingWindowsAbove: { _, candidates, landing in
                        samples.append(candidates)
                        return landing != nil
                    },
                    enqueueRetryRaise: { _, _, _, _, _ in
                        XCTFail("Queued a raise through the scratchpad")
                        return true
                    }
                )
            )
            let controller = fixture.controller
            let manager = controller.workspaceManager
            controller.settings.gestures.trackpadScrollStyle = .snap
            controller.motionPolicy.animationsEnabled = animates
            controller.warpMouseCursorPosition = { _ in XCTFail("Gesture focus warped the mouse") }
            controller.niriLayoutHandler.syncMonitorsToNiriEngine()
            let windows = try addColumnGestureWindows(to: fixture)
            let geometry = controller.niriInteractionGeometry(for: fixture.monitor)
            let engine = try XCTUnwrap(controller.niriEngine)
            _ = engine.calculateCombinedLayoutUsingPools(
                in: fixture.ws1, monitor: fixture.monitor,
                gaps: LayoutGaps(horizontal: geometry.innerGap, vertical: geometry.innerGap),
                state: manager.niriViewportState(for: fixture.ws1),
                workingArea: WorkingAreaContext(
                    workingFrame: geometry.workingFrame, viewFrame: fixture.monitor.frame, scale: geometry.scale
                ),
                isSettled: true
            )
            let pad = manager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(7_004), windowId: 7_104),
                pid: 7_004, windowId: 7_104, to: fixture.ws1, mode: .floating
            )
            XCTAssertTrue(manager.setScratchpadMembership(pad, to: 1))
            XCTAssertTrue(manager.setRevealedScratchpad(1))
            XCTAssertTrue(manager.setManagedFocus(pad, in: fixture.ws1))

            let time = beginCommittedColumnGesture(fixture)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + Self.columnGestureSampleInterval)

            let target = try XCTUnwrap(windows.last)
            XCTAssertEqual(manager.pendingFocusedToken, target)
            XCTAssertEqual(focused, [UInt32(target.windowId)])
            XCTAssertEqual(samples, [[UInt32(pad.windowId)]])
        }
    }

    func testSnapReleaseRaisesTheSelectedWindowWithOrWithoutMotion() throws {
        let cases: [(animates: Bool, sameApp: Bool, parked: Bool)] = [
            (true, false, true),
            (true, true, true),
            (true, true, false),
            (false, false, true)
        ]
        for (animates, sameApp, parked) in cases {
            var focusedWindowIds: [UInt32] = []
            var submittedWindowIds: [UInt32] = []
            var synchronousRaises = 0
            var queuedRaises: [(token: WindowToken, job: RunLoopJob, allowsParkedWindow: Bool)] = []
            let fixture = try makeFixture(
                scrollGestureEnabled: true,
                windowFocusOperations: WindowFocusOperations(
                    activateApp: { _ in },
                    focusSpecificWindow: { _, windowId, _ in focusedWindowIds.append(windowId) },
                    submitFocusSpecificWindow: { _, windowId, _ in submittedWindowIds.append(windowId) },
                    raiseWindow: { _ in synchronousRaises += 1 },
                    enqueueRetryRaise: { pid, window, job, allowsParkedWindow, _ in
                        queuedRaises.append((WindowToken(pid: pid, windowId: window.windowId), job, allowsParkedWindow))
                        return true
                    }
                )
            )
            let controller = fixture.controller
            let manager = controller.workspaceManager
            controller.settings.gestures.trackpadScrollStyle = .snap
            controller.motionPolicy.animationsEnabled = animates
            controller.warpMouseCursorPosition = { _ in XCTFail("Gesture focus warped the mouse") }
            let windows = try addColumnGestureWindows(to: fixture, sameApp: sameApp)
            let source = try XCTUnwrap(windows.first)
            let target = try XCTUnwrap(windows.last)
            XCTAssertTrue(manager.setManagedFocus(source, in: fixture.ws1))
            if parked {
                manager.setHiddenState(
                    HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .layoutTransient(.right)),
                    for: target
                )
            }

            let time = beginCommittedColumnGesture(fixture)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + Self.columnGestureSampleInterval)

            XCTAssertEqual(manager.animationDriver.hasMotion(in: fixture.ws1), animates)
            let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(request.token, target)
            XCTAssertEqual(submittedWindowIds, animates ? [UInt32(target.windowId)] : [])
            XCTAssertEqual(focusedWindowIds, animates ? [] : [UInt32(target.windowId)])
            XCTAssertEqual(synchronousRaises, animates ? 0 : 1)
            XCTAssertEqual(queuedRaises.map(\.token), animates ? [target] : [])
            guard animates else { continue }

            let queued = try XCTUnwrap(queuedRaises.first)
            XCTAssertEqual(queued.allowsParkedWindow, parked)
            let entry = try XCTUnwrap(manager.entry(for: target))
            controller.axEventHandler.handleManagedAppActivation(
                entry: entry, isWorkspaceActive: true, appFullscreen: false, activeRequestId: request.requestId
            )
            XCTAssertEqual(manager.nativeManagedFocusToken, target)
            XCTAssertNil(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(queued.job.isCancelled, sameApp && !parked)

            let window = try XCTUnwrap(entry.axRef)
            let binding = AppAXRetryRaiseBinding()
            binding.record(window, for: queued.job)
            let suppression = LockedWindowIdSet()
            if parked { suppression.insert(window.windowId) }
            let raised = AppAXContext.performRetryRaise(
                window, binding: binding, job: queued.job,
                isSuppressed: suppression.retryRaiseCheck(for: window.windowId, allowHidden: queued.allowsParkedWindow),
                raiseWindow: { _ in true }
            )
            XCTAssertEqual(raised, !sameApp || parked)
        }
    }

    func testSnapGestureUsesMonitorCenteringOverridesWithOverscroll() throws {
        for columnCount in [1, 3] {
            let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
            let controller = fixture.controller
            defer { controller.layoutRefreshController.resetState() }
            controller.settings.gestures.trackpadScrollStyle = .snap
            controller.settings.niri.allowOverscroll = true
            controller.settings.niri.singleWindowFit = SingleWindowFit(mode: .containerPrimarySpan)
            controller.settings.niri.centerFocusedColumn = .never
            controller.settings.niri.alwaysCenterSingleColumn = false
            controller.settings.niri.update(
                MonitorNiriSettings(
                    monitorName: fixture.monitor.name,
                    centerFocusedColumn: columnCount == 3 ? .always : .never,
                    alwaysCenterSingleColumn: columnCount == 1
                ),
                for: fixture.monitor
            )
            controller.updateNiriConfig(
                centerFocusedColumn: .never, alwaysCenterSingleColumn: false,
                singleWindowFit: SingleWindowFit(mode: .containerPrimarySpan),
                edgeOverscroll: controller.settings.niri.edgeOverscroll
            )
            let engine = try XCTUnwrap(controller.niriEngine)
            for index in 0 ..< columnCount {
                let token = addManagedWindow(
                    to: fixture.ws1, controller: controller, pid: pid_t(7_001 + index), windowId: 7_101 + index
                )
                _ = engine.addWindow(token: token, to: fixture.ws1, afterSelection: nil)
            }
            controller.niriLayoutHandler.syncMonitorsToNiriEngine()
            let geometry = controller.niriInteractionGeometry(for: fixture.monitor)
            let first = try XCTUnwrap(engine.columns(in: fixture.ws1).first?.windowNodes.first)
            controller.workspaceManager.withNiriViewportState(for: fixture.ws1) { state in
                state.selectedNodeId = first.id
                engine.ensureSelectionVisible(
                    node: first,
                    context: NiriInteractionContext(
                        workspaceId: fixture.ws1, motion: .disabled, workingFrame: geometry.workingFrame,
                        gaps: geometry.innerGap, orientation: .horizontal
                    ),
                    state: &state
                )
            }
            controller.layoutRefreshController.resetState()
            try withBlockedLayoutRefreshes(fixture) {
                let time = beginCommittedColumnGesture(fixture)
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + 0.01)
                let state = controller.workspaceManager.niriViewportState(for: fixture.ws1)
                let selected = try XCTUnwrap(state.selectedNodeId.flatMap {
                    engine.findNode(by: $0, in: fixture.ws1) as? NiriWindow
                })
                let frames = engine.calculateLayout(
                    state: state, workspaceId: fixture.ws1, monitorFrame: fixture.monitor.frame,
                    gaps: (horizontal: geometry.innerGap, vertical: geometry.innerGap),
                    workingArea: WorkingAreaContext(
                        workingFrame: geometry.workingFrame, viewFrame: fixture.monitor.frame, scale: geometry.scale
                    ),
                    orientation: .horizontal
                )
                let rendered = try XCTUnwrap(frames[selected.token])
                XCTAssertTrue(state.preservesGestureOffset)
                XCTAssertEqual(
                    rendered.midX, geometry.workingFrame.midX, accuracy: 1 / geometry.scale, "\(columnCount) columns"
                )
            }
        }
    }

    func testColumnViewportHoldsDuringDragAndSwitchesToLandingOnRelease() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        fixture.controller.settings.gestures.trackpadScrollStyle = .snap
        try addColumnGestureWindows(to: fixture)
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        for (column, width) in zip(engine.columns(in: fixture.ws1), [400, 1_000, 1_000] as [CGFloat]) {
            column.cachedWidth = width
        }
        let manager = fixture.controller.workspaceManager
        let driver = manager.animationDriver
        let handler = fixture.controller.niriLayoutHandler
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        XCTAssertEqual(handler.columnSummary(for: fixture.ws1)?.viewport, [.intersecting, .intersecting, .intersecting])

        var time = beginCommittedColumnGesture(fixture)

        XCTAssertNotEqual(driver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset), semanticOffset)
        XCTAssertEqual(handler.columnSummary(for: fixture.ws1)?.viewport, [.intersecting, .intersecting, .intersecting])

        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)

        XCTAssertTrue(driver.hasMotion(in: fixture.ws1))
        XCTAssertEqual(handler.columnSummary(for: fixture.ws1)?.viewport, [.before, .intersecting, .intersecting])
    }

    func testCancelledColumnGestureDoesNotFocusLandingWindow() throws {
        var focusedWindowIds: [UInt32] = []
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { _, windowId, _ in focusedWindowIds.append(windowId) },
                raiseWindow: { _ in }
            )
        )
        try addColumnGestureWindows(to: fixture)
        var time = beginCommittedColumnGesture(fixture)

        time += 0.01
        sendFrame(fixture, phase: .cancelled, fingers: 0, x: 0, y: 0, at: time)

        XCTAssertTrue(focusedWindowIds.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testDisabledColumnGestureAbortDoesNotFocusLandingWindow() throws {
        var focusedWindowIds: [UInt32] = []
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { _, windowId, _ in focusedWindowIds.append(windowId) },
                raiseWindow: { _ in }
            )
        )
        try addColumnGestureWindows(to: fixture)
        var time = beginCommittedColumnGesture(fixture)

        fixture.controller.isEnabled = false
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)

        XCTAssertTrue(focusedWindowIds.isEmpty)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testCoalescedRecognitionUsesOnlyMotionFromTheCrossingStep() async throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        try addColumnGestureWindows(to: fixture, sameApp: true)
        let harness = try await installRecoveringMultitouchSource(fixture)
        let controller = fixture.controller
        let driver = controller.workspaceManager.animationDriver
        let center = CGPoint(x: fixture.monitor.frame.midX, y: fixture.monitor.frame.midY)
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let threshold = TrackpadGestureIntent.recognitionThreshold / units
        let start = Float(0.5)
        let step = Float(threshold) * 3 / 4
        let fingerCount = controller.settings.gestures.fingerCount.rawValue
        controller.settings.gestures.invertDirection = true
        let gain = units * CGFloat(controller.settings.gestures.scrollSensitivity)
        let scale = controller.niriWorkingFrame(for: fixture.monitor).width / AnimationDriver.gestureWorkingAreaMovement
        let initial = controller.workspaceManager.niriViewportState(for: fixture.ws1).viewOffset
        let beforeCrossing = start - step

        func offer(_ x: Float, at tick: Int) {
            harness.backend.emitFrame(
                registryId: 303, touches: Array(repeating: (x: x, y: start), count: fingerCount),
                timestamp: Double(tick) * Self.columnGestureSampleInterval
            )
        }

        func checkOffset(at x: Float) throws {
            harness.source.drainRawFrameMailbox(location: center)
            let live = try XCTUnwrap(driver.liveViewOffset(in: fixture.ws1, semanticOffset: initial))
            let expected = initial + (CGFloat(beforeCrossing) - CGFloat(x)) * gain * scale
            XCTAssertEqual(live, expected, accuracy: expected.ulp)
        }

        harness.source.beginPerformanceCapture()
        offer(start, at: 0)
        harness.source.drainRawFrameMailbox(location: center)
        offer(beforeCrossing, at: 1)
        let crossing = beforeCrossing - step
        offer(crossing, at: 2)
        try checkOffset(at: crossing)
        let peak = crossing - step
        offer(peak, at: 3)
        offer(crossing, at: 4)
        try checkOffset(at: crossing)
        XCTAssertEqual(harness.source.endPerformanceCapture()?.overwrittenChanges, 2)
    }

    func testOnlyChangedTrackpadOffsetsBuildLayoutsUntilExpiry() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        try addColumnGestureWindows(to: fixture, sameApp: true)
        let controller = fixture.controller
        let refresh = controller.layoutRefreshController
        let driver = controller.workspaceManager.animationDriver
        let clock = GestureLivenessClock(time: 0)
        driver.gestureLivenessNow = { clock.time }
        let start = CGFloat(0.5)
        let threshold = TrackpadGestureIntent.recognitionThreshold
            / MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let step = threshold * 2
        let positions = [start - step, start - step, start, start + step]
        sendFrame(fixture, phase: .began, fingers: 3, x: start, y: start, at: clock.time)
        var expected = refresh.layoutBuildMetricsCounts().totalBuilds
        var previous = start
        for x in positions {
            clock.time += Self.columnGestureSampleInterval
            sendFrame(fixture, phase: .changed, fingers: 3, x: x, y: start, at: clock.time)
            if x != previous { expected += 1 }
            XCTAssertTrue(driver.trackpadGestureActive(in: fixture.ws1))
            XCTAssertEqual(refresh.layoutBuildMetricsCounts().totalBuilds, expected)
            let effect = controller.niriLayoutHandler.tickScrollAnimation(
                targetTime: clock.time,
                displayId: fixture.monitor.displayId
            )
            XCTAssertEqual(effect, .trackpadAlreadyApplied)
            XCTAssertEqual(refresh.layoutBuildMetricsCounts().totalBuilds, expected)
            previous = x
        }

        clock.time += AnimationDriver.gestureLivenessInterval
        let effect = controller.niriLayoutHandler.tickScrollAnimation(
            targetTime: clock.time, displayId: fixture.monitor.displayId
        )
        XCTAssertEqual(effect, .reconcileSurfaces)
        XCTAssertFalse(driver.hasMotion(in: fixture.ws1))
        XCTAssertEqual(refresh.layoutBuildMetricsCounts().totalBuilds, expected + 1)
    }

    func testColumnSpringOwnsTrackpadLayoutThroughItsFinalTick() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        try addColumnGestureWindows(to: fixture, sameApp: true)
        let controller = fixture.controller
        let refresh = controller.layoutRefreshController
        let engine = try XCTUnwrap(controller.niriEngine)
        let driver = controller.workspaceManager.animationDriver
        let clock = GestureLivenessClock(time: 0)
        driver.gestureLivenessNow = { clock.time }
        let lastSample = beginCommittedColumnGesture(fixture)
        let column = try XCTUnwrap(engine.columns(in: fixture.ws1).first { !$0.isParked })
        let target = column.cachedWidth / 2
        let spring = SpringAnimation(from: column.cachedWidth, to: target, startTime: clock.time, config: .default)
        let end = spring.duration
        column.widthAnimation = spring
        column.targetWidth = target
        let before = refresh.layoutBuildMetricsCounts().totalBuilds
        let handler = controller.niriLayoutHandler
        sendFrame(
            fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.5,
            at: lastSample + Self.columnGestureSampleInterval
        )
        XCTAssertEqual(refresh.layoutBuildMetricsCounts().totalBuilds, before)
        XCTAssertFalse(column.isParked)
        XCTAssertFalse(spring.isComplete(at: end / 2))
        XCTAssertTrue(column.hasWidthAnimationRunning)
        clock.time = end / 2
        handler.tickScrollAnimation(targetTime: clock.time, displayId: fixture.monitor.displayId)
        XCTAssertTrue(column.hasWidthAnimationRunning)
        XCTAssertEqual(refresh.layoutBuildMetricsCounts().totalBuilds, before + 1)
        clock.time = end
        let effect = handler.tickScrollAnimation(targetTime: clock.time, displayId: fixture.monitor.displayId)
        XCTAssertEqual(effect, .reconcileSurfaces)
        XCTAssertFalse(column.hasWidthAnimationRunning)
        XCTAssertTrue(driver.trackpadGestureActive(in: fixture.ws1))
        XCTAssertEqual(refresh.layoutBuildMetricsCounts().totalBuilds, before + 2)
        handler.tickScrollAnimation(
            targetTime: end + Self.columnGestureSampleInterval,
            displayId: fixture.monitor.displayId
        )
        XCTAssertEqual(refresh.layoutBuildMetricsCounts().totalBuilds, before + 2)
    }

    func testLostColumnGestureCommitsOffsetAndReleasesInputSession() throws {
        var focusOperationCount = 0
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in focusOperationCount += 1 },
                focusSpecificWindow: { _, _, _ in focusOperationCount += 1 },
                raiseWindow: { _ in focusOperationCount += 1 }
            )
        )
        try addColumnGestureWindows(to: fixture)
        let manager = fixture.controller.workspaceManager
        let driver = manager.animationDriver
        let livenessClock = GestureLivenessClock(time: 1)
        driver.gestureLivenessNow = { livenessClock.time }

        _ = beginCommittedColumnGesture(fixture)

        let handler = fixture.controller.mouseEventHandler
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        let expectedOffset = try XCTUnwrap(
            driver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset)
        )
        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)
        XCTAssertTrue(handler.isTrackpadSwipeSessionActive)
        XCTAssertEqual(
            fixture.controller.niriLayoutHandler.scrollAnimationByDisplay[fixture.monitor.displayId],
            fixture.ws1
        )
        focusOperationCount = 0
        livenessClock.time = 2

        fixture.controller.niriLayoutHandler.tickScrollAnimation(
            targetTime: 2,
            displayId: fixture.monitor.displayId
        )

        XCTAssertEqual(
            manager.niriViewportState(for: fixture.ws1).viewOffset,
            expectedOffset
        )
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(handler.isTrackpadSwipeSessionActive)
        XCTAssertFalse(
            scrollVerdict(
                fixture,
                momentumPhase: 0,
                phase: CGScrollPhase.changed.rawValue
            )
        )
        XCTAssertEqual(focusOperationCount, 0)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertFalse(driver.hasMotion(in: fixture.ws1))
        XCTAssertNil(
            fixture.controller.niriLayoutHandler.scrollAnimationByDisplay[fixture.monitor.displayId]
        )
        XCTAssertNil(
            fixture.controller.layoutRefreshController.layoutState.displayLinksByDisplay[fixture.monitor.displayId]
        )
    }

    func testDisplayLinkCreationFailureSettlesGestureWithoutFocus() throws {
        var focusOperationCount = 0
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in focusOperationCount += 1 },
                focusSpecificWindow: { _, _, _ in focusOperationCount += 1 },
                raiseWindow: { _ in focusOperationCount += 1 }
            )
        )
        try addColumnGestureWindows(to: fixture)
        let manager = fixture.controller.workspaceManager
        let handler = fixture.controller.mouseEventHandler
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        fixture.controller.layoutRefreshController.displayLinkActivationForTests = nil
        fixture.controller.layoutRefreshController.displayLinkCreationAllowedForTests = { _ in false }
        focusOperationCount = 0

        sendFrame(fixture, phase: .began, fingers: 3, x: 0.8, y: 0.5, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.74, y: 0.5, at: 100.01)

        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(handler.isTrackpadSwipeSessionActive)
        XCTAssertFalse(manager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.ws1))
        XCTAssertNotEqual(manager.niriViewportState(for: fixture.ws1).viewOffset, semanticOffset)
        XCTAssertEqual(focusOperationCount, 0)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)

        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.7, y: 0.5, at: 100.02)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.03)
    }

    func testInactiveWorkspaceAbortSettlesGestureWithoutFocus() throws {
        var focusOperationCount = 0
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in focusOperationCount += 1 },
                focusSpecificWindow: { _, _, _ in focusOperationCount += 1 },
                raiseWindow: { _ in focusOperationCount += 1 }
            )
        )
        try addColumnGestureWindows(to: fixture)
        _ = beginCommittedColumnGesture(fixture)
        let manager = fixture.controller.workspaceManager
        let handler = fixture.controller.mouseEventHandler
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        let expectedOffset = try XCTUnwrap(
            manager.animationDriver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset)
        )
        focusOperationCount = 0

        fixture.controller.workspaceNavigationHandler.switchWorkspaceRelative(isNext: true)

        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
        XCTAssertEqual(
            manager.niriViewportState(for: fixture.ws1).viewOffset,
            expectedOffset
        )
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(manager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.ws1))
        XCTAssertEqual(focusOperationCount, 0)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testMonitorLossSettlesGestureWithoutFocus() throws {
        var focusOperationCount = 0
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in focusOperationCount += 1 },
                focusSpecificWindow: { _, _, _ in focusOperationCount += 1 },
                raiseWindow: { _ in focusOperationCount += 1 }
            )
        )
        try addColumnGestureWindows(to: fixture)
        let manager = fixture.controller.workspaceManager
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        _ = beginCommittedColumnGesture(fixture)
        let expectedOffset = try XCTUnwrap(
            manager.animationDriver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset)
        )
        focusOperationCount = 0

        fixture.controller.layoutRefreshController.cleanupForMonitorDisconnect(
            displayId: fixture.monitor.displayId,
            migrateAnimations: false
        )

        XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).viewOffset, expectedOffset)
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(manager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.ws1))
        XCTAssertEqual(focusOperationCount, 0)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testResetSettlesGestureWithoutStartingPostResetRefresh() throws {
        var focusOperationCount = 0
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in focusOperationCount += 1 },
                focusSpecificWindow: { _, _, _ in focusOperationCount += 1 },
                raiseWindow: { _ in focusOperationCount += 1 }
            )
        )
        try addColumnGestureWindows(to: fixture)
        let manager = fixture.controller.workspaceManager
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        _ = beginCommittedColumnGesture(fixture)
        let expectedOffset = try XCTUnwrap(
            manager.animationDriver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset)
        )
        focusOperationCount = 0
        fixture.controller.hasStartedServices = false

        fixture.controller.layoutRefreshController.resetState()

        XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).viewOffset, expectedOffset)
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(manager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.ws1))
        XCTAssertNil(fixture.controller.layoutRefreshController.layoutState.pendingRefresh)
        XCTAssertNil(fixture.controller.layoutRefreshController.layoutState.activeRefreshTask)
        XCTAssertEqual(focusOperationCount, 0)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testWorkspaceMonitorMoveSettlesGestureBeforeStateMutation() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        let target = try configureSecondMonitor(fixture)
        try addColumnGestureWindows(to: fixture)
        let manager = fixture.controller.workspaceManager
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        _ = beginCommittedColumnGesture(fixture)
        let expectedOffset = try XCTUnwrap(
            manager.animationDriver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset)
        )

        let outcome = fixture.controller.workspaceNavigationHandler.moveWorkspaceToMonitor(
            fixture.ws1,
            direction: .right,
            force: true
        )

        XCTAssertNotNil(outcome)
        XCTAssertEqual(manager.monitorForWorkspace(fixture.ws1)?.id, target.monitor.id)
        XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).viewOffset, expectedOffset)
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(manager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.ws1))
    }

    func testRuntimeMonitorOverrideClearSettlesGestureBeforeMotionRemoval() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        let target = try configureSecondMonitor(fixture)
        try addColumnGestureWindows(to: fixture)
        XCTAssertNotNil(fixture.controller.workspaceNavigationHandler.moveWorkspaceToMonitor(
            fixture.ws1,
            direction: .right,
            force: true
        ))
        let manager = fixture.controller.workspaceManager
        let semanticOffset = manager.niriViewportState(for: fixture.ws1).viewOffset
        _ = beginCommittedColumnGesture(
            fixture,
            location: CGPoint(x: target.monitor.frame.midX, y: target.monitor.frame.midY)
        )
        let expectedOffset = try XCTUnwrap(
            manager.animationDriver.liveViewOffset(in: fixture.ws1, semanticOffset: semanticOffset)
        )

        fixture.controller.updateWorkspaceConfig()

        XCTAssertEqual(manager.monitorForWorkspace(fixture.ws1)?.id, fixture.monitor.id)
        XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).viewOffset, expectedOffset)
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(manager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.ws1))
    }

    func testViewportForgetSettlesGestureBeforeRemovingViewportState() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        try addColumnGestureWindows(to: fixture)
        let manager = fixture.controller.workspaceManager
        manager.updateNiriViewportState(ViewportState(), for: fixture.ws1)
        _ = beginCommittedColumnGesture(fixture)

        XCTAssertNotNil(manager.reconcileSnapshot().viewports[fixture.ws1])

        manager.recordReconcileEvent(
            .viewportForgotten(workspaceIds: [fixture.ws1], source: .workspaceManager)
        )

        XCTAssertNil(manager.reconcileSnapshot().viewports[fixture.ws1])
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(manager.animationDriver.hasMotion(in: fixture.ws1))
        XCTAssertFalse(fixture.controller.niriLayoutHandler.hasScrollAnimation(for: fixture.ws1))
    }

    func testExpiredGestureDoesNotReleaseNewerOrDifferentSession() throws {
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true
        )
        try addColumnGestureWindows(to: fixture)
        _ = beginCommittedColumnGesture(fixture)
        let handler = fixture.controller.mouseEventHandler
        let driver = fixture.controller.workspaceManager.animationDriver
        let expiredSessionID = try XCTUnwrap(driver.gestureSessionID(in: fixture.ws1))
        let newerSessionID = try XCTUnwrap(
            driver.beginGesture(in: fixture.ws1, isTrackpad: true, timestamp: 101)
        )
        handler.applyTrackpadViewportScrollDelta(
            1,
            engine: try XCTUnwrap(fixture.controller.niriEngine),
            wsId: fixture.ws1,
            monitor: fixture.monitor,
            orientation: .horizontal,
            timestamp: 101
        )
        XCTAssertNotEqual(expiredSessionID, newerSessionID)

        handler.handleExpiredViewportGesture(
            in: fixture.ws2,
            sessionID: newerSessionID
        )
        XCTAssertFalse(handler.terminateViewportGesture(
            in: fixture.ws1,
            sessionID: expiredSessionID,
            disposition: .settleLiveOffset
        ))

        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)
        XCTAssertTrue(handler.isTrackpadSwipeSessionActive)
        XCTAssertEqual(handler.state.viewportGestureSessionID, newerSessionID)
        XCTAssertTrue(driver.hasGesture(in: fixture.ws1))
        fixture.controller.niriLayoutHandler.cancelActiveAnimations(for: fixture.ws1)
        handler.handleAppVisibilityChanged()
    }

    func testNonColumnContextsDoNotClaimViewportWhileArmed() throws {
        let cases: [(
            label: String,
            workspaceFingers: GestureFingerCount,
            scrollEnabled: Bool,
            enableNiri: Bool,
            fingers: Int
        )] = [
            ("workspace-only Niri", .three, false, true, 3),
            ("Dwindle", .three, true, false, 3),
            ("distinct workspace fingers", .four, true, true, 4)
        ]
        for row in cases {
            let fixture = try makeFixture(
                workspaceFingers: row.workspaceFingers,
                scrollGestureEnabled: row.scrollEnabled,
                columnFingers: .three,
                enableNiri: row.enableNiri
            )
            if !row.enableNiri {
                fixture.controller.settings.workspaces.configurations = fixture.controller.settings.workspaces
                    .configurations
                    .map { $0.with(layoutType: .dwindle) }
                fixture.controller.enableDwindleLayout()
            }
            sendFrame(fixture, phase: .began, fingers: row.fingers, x: 0.5, y: 0.2, at: 100)
            XCTAssertTrue(fixture.controller.mouseEventHandler.isTrackpadSwipeSessionActive, row.label)
            XCTAssertFalse(fixture.controller.mouseEventHandler.isViewportGestureActive, row.label)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.01)
        }
    }

    func testWorkspaceSwipeSeparatesSessionFromViewportPredicate() throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: time)
        XCTAssertTrue(fixture.controller.mouseEventHandler.isTrackpadSwipeSessionActive)
        XCTAssertTrue(fixture.controller.mouseEventHandler.isViewportGestureActive)
        for step in 1 ... 6 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.2 + 0.06 * CGFloat(step), at: time)
        }
        XCTAssertTrue(fixture.controller.mouseEventHandler.isTrackpadSwipeSessionActive)
        XCTAssertFalse(fixture.controller.mouseEventHandler.isViewportGestureActive)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    func testOffAxisRejectionLatchesUntilFullLift() throws {
        let fixture = try makeFixture()
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.2, y: 0.5, at: time)
        time += 0.01
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.26, y: 0.5, at: time)
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(fixture.controller.mouseEventHandler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.changed.rawValue))
        for step in 1 ... 8 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.26, y: 0.5 + 0.08 * CGFloat(step), at: time)
        }
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertFalse(fixture.controller.mouseEventHandler.state.suppressGestureStartUntilAllTouchesLift)
        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: time + 0.05)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    func testOwnedTailSkipsIntakeWhileExternalAndUnidentifiedScrollRemainIndependent() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        controller.eventIntake.open(sink: controller.eventInterpreter)
        controller.eventIntake.beginPerformanceCapture()
        defer { controller.eventIntake.close() }
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.01)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertEqual(controller.eventIntake.performanceSnapshot()?.acceptedEvents, 0)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: nil))
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x999))
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0, isContinuous: false))
        XCTAssertEqual(controller.eventIntake.performanceSnapshot()?.acceptedEvents, 3)
    }

    func testFreshTwoFingerContactRetiresCompletedTail() throws {
        let fixture = try makeFixture()
        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        sendFrame(fixture, phase: .began, fingers: 2, x: 0.5, y: 0.5, at: 101)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
    }

    func testOverviewPhaseLessTailRetiresBeforeEligibilityFiltering() throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false)
        fixture.controller.setAnimationsEnabled(false)
        fixture.controller.settings.gestures.overviewGestureEnabled = true
        defer { if fixture.controller.isOverviewOpen() { fixture.controller.windowActionHandler.toggleOverview() } }
        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.6, at: 100.1)
        XCTAssertTrue(fixture.controller.isOverviewOpen())
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.2)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        sendFrame(fixture, phase: .began, fingers: 2, x: 0.5, y: 0.5, at: 100.21)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
    }

    func testColumnFullReleaseAndPartialLiftRetainPhaseLessTail() throws {
        for partialLift in [false, true] {
            let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
            try addColumnGestureWindows(to: fixture)
            let time = beginCommittedColumnGesture(fixture)
            sendFrame(
                fixture,
                phase: partialLift ? .changed : .ended,
                fingers: partialLift ? 2 : 0,
                x: 0.68,
                y: 0.5,
                at: time + 0.01
            )
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            if partialLift {
                sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time + 0.02)
                XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            }
        }
    }

    func testRejectedGestureDoesNotRetainPhaseLessTail() throws {
        for changeFingerCount in [false, true] {
            let fixture = try makeFixture()
            sendFrame(fixture, phase: .began, fingers: 3, x: 0.2, y: 0.5, at: 100)
            sendFrame(
                fixture,
                phase: .changed,
                fingers: changeFingerCount ? 2 : 3,
                x: 0.3,
                y: 0.5,
                at: 100.01
            )
            XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
            sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.02)
            XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        }
    }

    func testRetainedSourcesRemainIndependentAcrossCancellationAndVisibilityReset() throws {
        let fixture = try makeFixture()
        let handler = fixture.controller.mouseEventHandler
        for slot in 0 ..< 2 {
            let sender = UInt64(0x637 + slot)
            sendFrame(
                fixture,
                phase: .began,
                fingers: 3,
                x: 0.5,
                y: 0.2,
                at: Double(100 + slot),
                senderId: sender,
                slot: slot
            )
            sendFrame(
                fixture,
                phase: .cancelled,
                fingers: 0,
                x: 0,
                y: 0,
                at: Double(100 + slot) + 0.01,
                senderId: sender,
                slot: slot
            )
        }
        handler.handleAppVisibilityChanged()
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x637))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x638))
        sendFrame(fixture, phase: .began, fingers: 2, x: 0.5, y: 0.5, at: 102)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x637))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x638))
        handler.resetForMultitouchSourceReplacement()
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x638))
    }

    func testNewContactFactsPreventOldTerminalFromReacquiringTail() throws {
        let fixture = try makeFixture()
        let handler = fixture.controller.mouseEventHandler
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
        let oldContact = try XCTUnwrap(handler.state.lockedGestureContext?.contactSession)
        var latest = handler.state.contactSessions
        latest.sessions[0] += 1
        handler.updateContactSessions(latest)
        handler.receiveTapGestureEvent(.init(
            location: CGPoint(x: 800, y: 450),
            phaseRawValue: NSEvent.Phase.ended.rawValue,
            timestamp: 100.01,
            touches: [],
            contactSession: oldContact
        ))
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertTrue(handler.state.consumedTrackpadSessions.isEmpty)
    }

    func testScrollTapDrainsQueuedFirstGestureAndFreshTwoFingerStart() async throws {
        let fixture = try makeFixture()
        let harness = try await installRecoveringMultitouchSource(fixture)
        defer {
            fixture.controller.mouseEventHandler.cleanup()
            await harness.sleeper.resumeAll()
        }
        harness.backend.emitFrame(
            registryId: 303,
            touches: Array(repeating: (x: 0.5, y: 0.2), count: 3),
            timestamp: 100
        )
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        harness.backend.emitFrame(registryId: 303, touches: [], timestamp: 100.01)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        harness.backend.emitFrame(
            registryId: 303,
            touches: Array(repeating: (x: 0.5, y: 0.5), count: 2),
            timestamp: 100.02
        )
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        await drainMultitouchTasks()
    }

    func testNonOwnerFreshContactRetiresItsOldTailThroughSynchronousDrain() async throws {
        let fixture = try makeFixture()
        let harness = try await installRecoveringMultitouchSource(fixture, includeSecondDevice: true)
        defer {
            fixture.controller.mouseEventHandler.cleanup()
            await harness.sleeper.resumeAll()
        }
        harness.backend.emitFrame(
            registryId: 303,
            touches: Array(repeating: (x: 0.5, y: 0.2), count: 3),
            timestamp: 100
        )
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        harness.backend.emitFrame(registryId: 303, touches: [], timestamp: 100.01)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        harness.backend.emitFrame(
            registryId: 304,
            touches: Array(repeating: (x: 0.5, y: 0.2), count: 3),
            timestamp: 100.02
        )
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x638))
        harness.backend.emitFrame(
            registryId: 303,
            touches: Array(repeating: (x: 0.5, y: 0.5), count: 2),
            timestamp: 100.03
        )
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0, senderId: 0x638))
        XCTAssertEqual(fixture.controller.mouseEventHandler.state.lockedGestureContext?.contactSession?.senderId, 0x638)
        await drainMultitouchTasks()
    }

    func testSyntheticRestartPreservesConsumptionAcrossTimestampGaps() async throws {
        for gap in [0.01, 0.2, 20.0] {
            let fixture = try makeFixture()
            let harness = try await installRecoveringMultitouchSource(fixture)
            let contacts = Array(repeating: (x: Float(0.5), y: Float(0.2)), count: 3)
            harness.backend.emitFrame(registryId: 303, touches: contacts, timestamp: 100)
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            harness.backend.emitFrame(registryId: 303, touches: contacts, timestamp: 100 + gap)
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            harness.backend.emitFrame(registryId: 303, touches: [], timestamp: 100 + gap + 0.01)
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
            await cleanupRecoveringMultitouchSource(fixture, harness: harness)
        }
    }

    private func driveCommittedPartialLift(_ fixture: Fixture) -> TimeInterval {
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 4, x: 0.5, y: 0.2, at: time)
        time += 0.01
        sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: time)
        for _ in 0 ..< 12 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 4, x: 0.5, y: 0.24, at: time)
        }
        time += 0.01
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.24, at: time)
        return time
    }

    private func scrollVerdict(
        _ fixture: Fixture,
        momentumPhase: UInt32,
        phase: UInt32,
        senderId: UInt64? = 0x637,
        isContinuous: Bool = true
    ) -> Bool {
        fixture.controller.mouseEventHandler.receiveTapScrollWheel(MouseScrollIntake(
            location: CGPoint(x: 800, y: 450),
            deltaX: 0,
            deltaY: 8,
            momentumPhase: momentumPhase,
            phase: phase,
            modifiersRawValue: 0,
            isContinuous: isContinuous,
            senderId: senderId
        ))
    }

    func testScrollTraceExplainsSuppressionAndReleasedContactOwnership() throws {
        let fixture = try makeFixture()
        let recorder = TrackpadScrollTrace.shared
        recorder.beginCapture()
        defer {
            recorder.endCapture()
            recorder.releaseStorage()
        }

        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
        try assertTracedScroll(fixture, phase: CGScrollPhase.changed.rawValue, decision: .activeGesture)
        try assertTracedScroll(fixture, decision: .ownedSession)
        sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5, y: 0.24, at: 100.01)
        sendFrame(fixture, phase: .changed, fingers: 2, x: 0.5, y: 0.24, at: 100.02)
        try assertTracedScroll(fixture, phase: CGScrollPhase.changed.rawValue, decision: .liftLatch)

        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.03)
        let released = try assertTracedScroll(fixture, decision: .ownedSession)
        XCTAssertTrue(released.contains("retained=1:0:1:1591 retainedCurrent=1"))
        try assertTracedScroll(fixture, phase: CGScrollPhase.ended.rawValue, decision: .terminalTail)
        try assertTracedScroll(fixture, phase: CGScrollPhase.cancelled.rawValue, decision: .terminalTail)
        try assertTracedScroll(fixture, momentumPhase: 2, decision: .momentumTail)

        let freshPhase = try assertTracedScroll(
            fixture, phase: CGScrollPhase.began.rawValue, decision: .freshPhase
        )
        let states = freshPhase.components(separatedBy: " after={")
        XCTAssertEqual(states.count, 2)
        XCTAssertTrue(states.first?.contains("suppressMomentum=true") == true)
        XCTAssertTrue(states.last?.contains("suppressMomentum=false") == true)
        try assertTracedScroll(fixture, phase: CGScrollPhase.changed.rawValue, decision: .trackpadUnclaimed)
        try assertTracedScroll(fixture, senderId: nil, decision: .wheelDisabled)
        try assertTracedScroll(fixture, senderId: 0x638, decision: .wheelDisabled)

        sendFrame(fixture, phase: .began, fingers: 2, x: 0.5, y: 0.5, at: 101)
        let freshContact = try assertTracedScroll(fixture, decision: .wheelDisabled)
        XCTAssertTrue(freshContact.contains("retained=none retainedCurrent=none"))
        let trace = recorder.dump()
        let retained = try XCTUnwrap(trace.range(of: "ownership action=retain contact=1:0:1:1591"))
        let releasedGesture = try XCTUnwrap(trace.range(of: "gesture timestamp=100.03"))
        let retired = try XCTUnwrap(trace.range(
            of: "ownership action=retire contact=1:0:1:1591 generation=1 currentSession=2"
        ))
        let freshGesture = try XCTUnwrap(trace.range(of: "gesture timestamp=101.0"))
        XCTAssertLessThan(retained.lowerBound, releasedGesture.lowerBound)
        XCTAssertLessThan(releasedGesture.lowerBound, retired.lowerBound)
        XCTAssertLessThan(retired.lowerBound, freshGesture.lowerBound)
    }

    func testScrollTraceReportsWheelBindingAndInputSuppressionReturns() throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let recorder = TrackpadScrollTrace.shared
        recorder.beginCapture()
        defer {
            recorder.endCapture()
            recorder.releaseStorage()
        }
        let requiredModifiers = fixture.controller.settings.gestures.scrollModifierKey.cgEventFlag.rawValue
        try assertTracedScroll(
            fixture, modifiersRawValue: requiredModifiers, isContinuous: false, decision: .wheelBinding
        )
        try assertTracedScroll(
            fixture, modifiersRawValue: requiredModifiers ^ CGEventFlags.maskShift.rawValue,
            isContinuous: false, decision: .modifierMismatch
        )
        fixture.controller.isLockScreenActive = true
        try assertTracedScroll(fixture, phase: CGScrollPhase.changed.rawValue, decision: .inputSuppressed)
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.5, y: 0.2, at: 100)
        let gesture = try XCTUnwrap(recorder.dump().split(separator: "\n").last)
        XCTAssertTrue(gesture.contains("gesture timestamp=100.0"))
        XCTAssertTrue(gesture.contains("processed=false"))
    }

    func testFreshScrollThatArmsAGestureReleasesTheEarlierGesturesMomentumLatch() throws {
        let fixture = try makeFixture(workspaceFingers: .two, workspaceAxis: .horizontal)
        let handler = fixture.controller.mouseEventHandler
        let recorder = TrackpadScrollTrace.shared
        recorder.beginCapture()
        defer {
            recorder.endCapture()
            recorder.releaseStorage()
        }

        sendFrame(fixture, phase: .began, fingers: 2, x: 0.2, y: 0.5, at: 100)
        sendFrame(fixture, phase: .changed, fingers: 2, x: 0.3, y: 0.5, at: 100.01)
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: 100.02)
        XCTAssertTrue(handler.tapInputs.suppressTrackpadMomentumScroll)

        sendFrame(fixture, phase: .began, fingers: 2, x: 0.5, y: 0.5, at: 101)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .armed)
        try assertTracedScroll(fixture, phase: CGScrollPhase.began.rawValue, decision: .activeGesture)
        sendFrame(fixture, phase: .changed, fingers: 2, x: 0.5, y: 0.6, at: 101.01)
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)

        try assertTracedScroll(fixture, phase: CGScrollPhase.changed.rawValue, decision: .trackpadUnclaimed)
        try assertTracedScroll(fixture, momentumPhase: 2, decision: .trackpadUnclaimed)
    }

    @discardableResult
    private func assertTracedScroll(
        _ fixture: Fixture,
        momentumPhase: UInt32 = 0,
        phase: UInt32 = 0,
        senderId: UInt64? = 0x637,
        modifiersRawValue: UInt64 = 0,
        isContinuous: Bool = true,
        decision: MouseEventHandler.ScrollDecision,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> String {
        let suppressed = fixture.controller.mouseEventHandler.receiveTapScrollWheel(MouseScrollIntake(
            location: CGPoint(x: 800, y: 450), deltaX: 0, deltaY: 8,
            momentumPhase: momentumPhase, phase: phase, modifiersRawValue: modifiersRawValue,
            isContinuous: isContinuous, senderId: senderId
        ))
        XCTAssertEqual(suppressed, decision.suppresses, file: file, line: line)
        let record = try XCTUnwrap(
            TrackpadScrollTrace.shared.dump().split(separator: "\n").last,
            file: file, line: line
        )
        XCTAssertTrue(record.contains(" scroll "), file: file, line: line)
        XCTAssertTrue(
            record.contains("suppressed=\(suppressed) reason=\(decision.rawValue)"),
            file: file, line: line
        )
        return String(record)
    }

    func testCommittedPartialLiftLatchesAndBlocksChainedGesture() throws {
        let fixture = try makeFixture(
            workspaceFingers: .four,
            scrollGestureEnabled: true,
            columnFingers: .three
        )
        var time = driveCommittedPartialLift(fixture)

        let handler = fixture.controller.mouseEventHandler
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertTrue(handler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
        XCTAssertTrue(handler.tapInputs.suppressTrackpadMomentumScroll)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)

        for step in 1 ... 6 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.5 + 0.03 * CGFloat(step), y: 0.24, at: time)
        }
        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)

        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertFalse(handler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(handler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
    }

    func testCommittedPartialLiftConsumesScrollAndMomentumTail() throws {
        let fixture = try makeFixture(
            workspaceFingers: .four,
            scrollGestureEnabled: true,
            columnFingers: .three
        )
        var time = driveCommittedPartialLift(fixture)
        let handler = fixture.controller.mouseEventHandler

        fixture.controller.isEnabled = false

        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.changed.rawValue))
        XCTAssertTrue(handler.tapInputs.suppressTrackpadMomentumScroll)

        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertFalse(handler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)

        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.ended.rawValue))
        XCTAssertTrue(handler.tapInputs.suppressTrackpadMomentumScroll)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 1, phase: 0))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.mayBegin.rawValue))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 2, phase: 0))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.changed.rawValue))
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 3, phase: 0))
        XCTAssertTrue(handler.tapInputs.suppressTrackpadMomentumScroll)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.began.rawValue))
        XCTAssertFalse(handler.tapInputs.suppressTrackpadMomentumScroll)
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: CGScrollPhase.changed.rawValue))
    }

    func testCursorMonitorSwipeSwitchesThatMonitorOnly() throws {
        let fixture = try makeFixture()
        let secondary = try configureSecondMonitor(fixture)
        let monitorB = secondary.monitor
        let wsB1 = try XCTUnwrap(secondary.workspaceIds.first)
        let wsB2 = try XCTUnwrap(secondary.workspaceIds.last)
        let manager = fixture.controller.workspaceManager
        XCTAssertTrue(manager.setActiveWorkspace(wsB1, on: monitorB.id))
        XCTAssertTrue(manager.setActiveWorkspace(fixture.ws1, on: fixture.monitor.id))

        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100, location: CGPoint(x: 2400, y: 450))

        XCTAssertEqual(manager.activeWorkspaceOrFirst(on: monitorB.id)?.id, wsB2)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        XCTAssertEqual(manager.interactionMonitorId, monitorB.id)
    }

    func testDwindleWorkspaceSwipeSwitchesWorkspaces() throws {
        let fixture = try makeFixture(enableNiri: false)
        fixture.controller.settings.workspaces.configurations = fixture.controller.settings.workspaces.configurations
            .map {
                $0.with(layoutType: .dwindle)
            }
        fixture.controller.enableDwindleLayout()

        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)

        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
        XCTAssertEqual(fixture.controller.workspaceManager.activeLayoutKind(for: fixture.ws2), .dwindle)
    }

    func testSingleWorkspaceCursorMonitorSwipeDoesNotMutateInteraction() throws {
        let fixture = try makeFixture()
        let secondary = try configureSecondMonitor(fixture, workspaceNames: ["6"])
        let workspaceId = try XCTUnwrap(secondary.workspaceIds.first)
        let manager = fixture.controller.workspaceManager
        XCTAssertTrue(manager.setActiveWorkspace(workspaceId, on: secondary.monitor.id))
        XCTAssertTrue(manager.setActiveWorkspace(fixture.ws1, on: fixture.monitor.id))
        let interactionBefore = manager.interactionMonitorId

        _ = performVerticalSwipe(
            fixture,
            totalUnits: 220,
            startTime: 100,
            location: CGPoint(x: 2400, y: 450)
        )

        XCTAssertEqual(manager.activeWorkspaceOrFirst(on: secondary.monitor.id)?.id, workspaceId)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        XCTAssertEqual(manager.interactionMonitorId, interactionBefore)
    }

    func testCommandHandlerRelativeSwitchUsesInteractionMonitor() throws {
        let fixture = try makeFixture()
        let secondary = try configureSecondMonitor(fixture)
        let wsB1 = try XCTUnwrap(secondary.workspaceIds.first)
        let wsB2 = try XCTUnwrap(secondary.workspaceIds.last)
        let manager = fixture.controller.workspaceManager
        XCTAssertTrue(manager.setActiveWorkspace(fixture.ws1, on: fixture.monitor.id))
        XCTAssertTrue(manager.setActiveWorkspace(wsB1, on: secondary.monitor.id))

        XCTAssertEqual(
            fixture.controller.commandHandler.performCommand(.workspace(.next)),
            .executed
        )

        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        XCTAssertEqual(manager.activeWorkspaceOrFirst(on: secondary.monitor.id)?.id, wsB2)
        XCTAssertEqual(manager.interactionMonitorId, secondary.monitor.id)
    }

    func testCollidingConfigForcesVerticalAndPreservesStoredAxis() throws {
        let fixture = try makeFixture(workspaceAxis: .horizontal, scrollGestureEnabled: true)
        XCTAssertTrue(fixture.controller.settings.gestures.workspaceSwipeAxisLockedToVertical)
        XCTAssertEqual(fixture.controller.settings.gestures.effectiveWorkspaceSwipeAxis, .vertical)
        _ = performVerticalSwipe(fixture, totalUnits: 220, startTime: 100)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
        XCTAssertEqual(fixture.controller.settings.gestures.workspaceSwipeAxis, .horizontal)
    }

    func testColumnOnlyConfigDoesNotArmWithoutColumnContext() throws {
        let fixture = try makeFixture(
            workspaceSwipeEnabled: false,
            scrollGestureEnabled: true,
            enableNiri: false
        )
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 3, x: 0.2, y: 0.5, at: time)
        for step in 1 ... 4 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 3, x: 0.2 + 0.05 * CGFloat(step), y: 0.5, at: time)
        }
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(fixture.controller.mouseEventHandler.isTrackpadSwipeSessionActive)
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
    }

    func testHorizontalAxisSwipeWithDistinctCountsSwitches() throws {
        let fixture = try makeFixture(
            workspaceFingers: .four,
            workspaceAxis: .horizontal,
            scrollGestureEnabled: true,
            columnFingers: .three
        )
        var time: TimeInterval = 100
        sendFrame(fixture, phase: .began, fingers: 4, x: 0.8, y: 0.5, at: time)
        for step in 1 ... 8 {
            time += 0.01
            sendFrame(fixture, phase: .changed, fingers: 4, x: 0.8 - 0.055 * CGFloat(step), y: 0.5, at: time)
        }
        time += 0.01
        sendFrame(fixture, phase: .ended, fingers: 0, x: 0, y: 0, at: time)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
    }

    func testWorkspaceGestureRecoversThroughRawSourceReplacementWithoutRestart() async throws {
        let fixture = try makeFixture()
        let harness = try await installRecoveringMultitouchSource(fixture)
        let firstGeneration = try XCTUnwrap(harness.source.diagnosticsSnapshot().activeGeneration)
        let location = CGPoint(x: 800, y: 450)

        sendRawFrame(
            harness.source,
            generation: firstGeneration,
            fingers: 3,
            x: 0.5,
            y: 0.2,
            at: 100,
            location: location
        )
        sendRawFrame(
            harness.source,
            generation: firstGeneration,
            fingers: 3,
            x: 0.5,
            y: 0.24,
            at: 100.01,
            location: location
        )
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .committed)
        fixture.controller.mouseEventHandler.state.suppressGestureStartUntilAllTouchesLift = true
        fixture.controller.mouseEventHandler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift = true
        fixture.controller.mouseEventHandler.tapInputs.suppressTrackpadMomentumScroll = true

        harness.source.requestRevalidation(.wake)
        try await harness.sleeper.waitForScheduledSleep(of: harness.source)
        try await harness.sleeper.resumeNext()
        let recoveredGeneration = try XCTUnwrap(harness.source.diagnosticsSnapshot().activeGeneration)

        XCTAssertNotEqual(recoveredGeneration, firstGeneration)
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(fixture.controller.mouseEventHandler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(fixture.controller.mouseEventHandler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
        XCTAssertFalse(fixture.controller.mouseEventHandler.tapInputs.suppressTrackpadMomentumScroll)

        var timestamp = 101.0
        sendRawFrame(
            harness.source,
            generation: recoveredGeneration,
            fingers: 3,
            x: 0.5,
            y: 0.2,
            at: timestamp,
            location: location
        )
        for step in 1 ... 8 {
            timestamp += 0.01
            sendRawFrame(
                harness.source,
                generation: recoveredGeneration,
                fingers: 3,
                x: 0.5,
                y: 0.2 + 0.055 * CGFloat(step),
                at: timestamp,
                location: location
            )
        }
        timestamp += 0.01
        sendRawFrame(
            harness.source,
            generation: recoveredGeneration,
            fingers: 0,
            x: 0,
            y: 0,
            at: timestamp,
            location: location
        )

        XCTAssertEqual(activeWorkspace(fixture), fixture.ws2)
        XCTAssertTrue(fixture.controller.mouseEventHandler.multitouchDiagnosticsSnapshot?.state == .running)
        await cleanupRecoveringMultitouchSource(fixture, harness: harness)
    }

    func testColumnGestureRecoversThroughRawSourceReplacementWithoutRestart() async throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        for index in 0 ..< 3 {
            let token = addManagedWindow(
                to: fixture.ws1,
                controller: fixture.controller,
                pid: pid_t(8_001 + index),
                windowId: 8_101 + index
            )
            _ = engine.addWindow(token: token, to: fixture.ws1, afterSelection: nil)
        }
        for column in engine.columns(in: fixture.ws1) {
            column.cachedWidth = 700
        }

        let harness = try await installRecoveringMultitouchSource(fixture)
        let firstGeneration = try XCTUnwrap(harness.source.diagnosticsSnapshot().activeGeneration)
        let location = CGPoint(x: 800, y: 450)
        sendRawFrame(
            harness.source,
            generation: firstGeneration,
            fingers: 3,
            x: 0.8,
            y: 0.5,
            at: 200,
            location: location
        )
        sendRawFrame(
            harness.source,
            generation: firstGeneration,
            fingers: 3,
            x: 0.74,
            y: 0.5,
            at: 200.01,
            location: location
        )
        XCTAssertTrue(fixture.controller.workspaceManager.animationDriver.hasGesture(in: fixture.ws1))
        fixture.controller.mouseEventHandler.state.suppressGestureStartUntilAllTouchesLift = true
        fixture.controller.mouseEventHandler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift = true
        fixture.controller.mouseEventHandler.tapInputs.suppressTrackpadMomentumScroll = true

        harness.source.requestRevalidation(.wake)
        try await harness.sleeper.waitForScheduledSleep(of: harness.source)
        try await harness.sleeper.resumeNext()
        let recoveredGeneration = try XCTUnwrap(harness.source.diagnosticsSnapshot().activeGeneration)

        XCTAssertNotEqual(recoveredGeneration, firstGeneration)
        XCTAssertFalse(fixture.controller.workspaceManager.animationDriver.hasGesture(in: fixture.ws1))
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertFalse(fixture.controller.mouseEventHandler.state.suppressGestureStartUntilAllTouchesLift)
        XCTAssertFalse(fixture.controller.mouseEventHandler.tapInputs.consumeTrackpadScrollUntilAllTouchesLift)
        XCTAssertFalse(fixture.controller.mouseEventHandler.tapInputs.suppressTrackpadMomentumScroll)

        var timestamp = 201.0
        sendRawFrame(
            harness.source,
            generation: recoveredGeneration,
            fingers: 3,
            x: 0.8,
            y: 0.5,
            at: timestamp,
            location: location
        )
        for step in 1 ... 4 {
            timestamp += 0.01
            sendRawFrame(
                harness.source,
                generation: recoveredGeneration,
                fingers: 3,
                x: 0.8 - 0.03 * CGFloat(step),
                y: 0.5,
                at: timestamp,
                location: location
            )
        }
        XCTAssertTrue(fixture.controller.workspaceManager.animationDriver.hasGesture(in: fixture.ws1))
        timestamp += 0.01
        sendRawFrame(
            harness.source,
            generation: recoveredGeneration,
            fingers: 0,
            x: 0,
            y: 0,
            at: timestamp,
            location: location
        )

        XCTAssertFalse(fixture.controller.workspaceManager.animationDriver.hasGesture(in: fixture.ws1))
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)
        await cleanupRecoveringMultitouchSource(fixture, harness: harness)
    }

    func testCancelledPhaseSettlesCommittedGestureWithoutFlick() async throws {
        let fixture = try makeFixture(scrollGestureEnabled: true)
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        for index in 0 ..< 3 {
            let token = addManagedWindow(
                to: fixture.ws1,
                controller: fixture.controller,
                pid: pid_t(8_201 + index),
                windowId: 8_301 + index
            )
            _ = engine.addWindow(token: token, to: fixture.ws1, afterSelection: nil)
        }
        for column in engine.columns(in: fixture.ws1) {
            column.cachedWidth = 700
        }

        let harness = try await installRecoveringMultitouchSource(fixture)
        let generation = try XCTUnwrap(harness.source.diagnosticsSnapshot().activeGeneration)
        let location = CGPoint(x: 800, y: 450)
        sendRawFrame(harness.source, generation: generation, fingers: 3, x: 0.8, y: 0.5, at: 300, location: location)
        sendRawFrame(
            harness.source,
            generation: generation,
            fingers: 3,
            x: 0.74,
            y: 0.5,
            at: 300.01,
            location: location
        )
        XCTAssertTrue(fixture.controller.workspaceManager.animationDriver.hasGesture(in: fixture.ws1))

        fixture.controller.mouseEventHandler.receiveTapGestureEvent(
            MouseEventHandler.GestureEventSnapshot(
                location: location,
                phaseRawValue: NSEvent.Phase.cancelled.rawValue,
                timestamp: 300.02,
                touches: []
            )
        )

        XCTAssertFalse(fixture.controller.workspaceManager.animationDriver.hasGesture(in: fixture.ws1))
        XCTAssertEqual(fixture.controller.mouseEventHandler.tapInputs.gesturePhase, .idle)
        XCTAssertEqual(activeWorkspace(fixture), fixture.ws1)

        sendRawFrame(harness.source, generation: generation, fingers: 0, x: 0, y: 0, at: 300.5, location: location)
        sendRawFrame(harness.source, generation: generation, fingers: 3, x: 0.8, y: 0.5, at: 301, location: location)
        sendRawFrame(
            harness.source,
            generation: generation,
            fingers: 3,
            x: 0.74,
            y: 0.5,
            at: 301.01,
            location: location
        )
        XCTAssertTrue(fixture.controller.workspaceManager.animationDriver.hasGesture(in: fixture.ws1))
        await cleanupRecoveringMultitouchSource(fixture, harness: harness)
    }

    private func installRecoveringMultitouchSource(
        _ fixture: Fixture,
        includeSecondDevice: Bool = false,
        surfaceAspectRatio: CGFloat = 1
    ) async throws -> (
        source: MultitouchGestureSource,
        backend: FakeMultitouchBackend,
        sleeper: ManualMultitouchSleeper
    ) {
        let device = FakeMultitouchBackend.device(
            pointer: 0xC1,
            registryId: 303,
            senderId: Self.recoveringDeviceSenderId,
            surfaceAspectRatio: surfaceAspectRatio
        )
        let backend = FakeMultitouchBackend()
        let registeredDevices = includeSecondDevice
            ? [device, FakeMultitouchBackend.device(pointer: 0xC2, registryId: 304, senderId: 0x638)]
            : [device]
        backend.enumerations = [
            FakeMultitouchBackend.enumeration(registeredDevices),
            FakeMultitouchBackend.enumeration(registeredDevices)
        ]
        let sleeper = ManualMultitouchSleeper()
        let source = MultitouchGestureSource(
            operations: backend.operations(sleeper: sleeper),
            topologyMonitoringEnabled: false
        )
        addTeardownBlock { @MainActor in
            fixture.controller.mouseEventHandler.cleanup()
            await sleeper.resumeAll()
        }
        fixture.controller.mouseEventHandler.installMultitouchSource(source)
        try await sleeper.waitForScheduledSleep(of: source)
        XCTAssertEqual(sleeper.pendingCount, 1)
        try await sleeper.resumeNext()
        XCTAssertEqual(source.diagnosticsSnapshot().state, .running)
        return (source, backend, sleeper)
    }

    private func cleanupRecoveringMultitouchSource(
        _ fixture: Fixture,
        harness: (
            source: MultitouchGestureSource,
            backend: FakeMultitouchBackend,
            sleeper: ManualMultitouchSleeper
        )
    ) async {
        fixture.controller.mouseEventHandler.cleanup()
        await harness.sleeper.resumeAll()
    }

    func testCommittedVisibilityAbortRetainsPhaseLessTailUntilFreshContact() async throws {
        let fixture = try makeFixture()
        let harness = try await installRecoveringMultitouchSource(fixture)
        let controller = fixture.controller
        let handler = controller.mouseEventHandler
        defer {
            controller.eventIntake.close()
            handler.cleanup()
            await harness.sleeper.resumeAll()
        }
        harness.backend.emitFrame(
            registryId: 303,
            touches: Array(repeating: (x: Float(0.5), y: Float(0.2)), count: 3),
            timestamp: 100
        )
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        harness.backend.emitFrame(
            registryId: 303,
            touches: Array(repeating: (x: Float(0.5), y: Float(0.24)), count: 3),
            timestamp: 100.01
        )
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)
        XCTAssertTrue(handler.state.consumedTrackpadSessions.isEmpty)
        controller.eventIntake.open(sink: controller.eventInterpreter)
        controller.eventIntake.beginPerformanceCapture()

        handler.handleAppVisibilityChanged()

        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertEqual(controller.eventIntake.performanceSnapshot()?.acceptedEvents, 0)
        harness.backend.emitFrame(registryId: 303, touches: [], timestamp: 100.02)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertEqual(controller.eventIntake.performanceSnapshot()?.acceptedEvents, 0)
        harness.backend.emitFrame(
            registryId: 303,
            touches: Array(repeating: (x: Float(0.5), y: Float(0.5)), count: 2),
            timestamp: 100.03
        )
        XCTAssertFalse(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertEqual(controller.eventIntake.performanceSnapshot()?.acceptedEvents, 1)
    }

    func testViewportTerminationRetainsPhaseLessTailWithoutTerminalFrame() async throws {
        let fixture = try makeFixture(workspaceSwipeEnabled: false, scrollGestureEnabled: true)
        try addColumnGestureWindows(to: fixture)
        let harness = try await installRecoveringMultitouchSource(fixture)
        let controller = fixture.controller
        let handler = controller.mouseEventHandler
        defer {
            controller.eventIntake.close()
            handler.cleanup()
            await harness.sleeper.resumeAll()
        }
        for step in 0 ... 4 {
            harness.backend.emitFrame(
                registryId: 303,
                touches: Array(repeating: (x: Float(0.8) - Float(step) * 0.03, y: Float(0.5)), count: 3),
                timestamp: 100 + Double(step) * 0.01
            )
            XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        }
        XCTAssertEqual(handler.tapInputs.gesturePhase, .committed)
        XCTAssertEqual(handler.state.activeGestureMode, .columnScroll)
        XCTAssertTrue(handler.state.consumedTrackpadSessions.isEmpty)
        let sessionID = try XCTUnwrap(controller.workspaceManager.animationDriver.gestureSessionID(in: fixture.ws1))
        XCTAssertEqual(handler.state.viewportGestureSessionID, sessionID)
        controller.eventIntake.open(sink: controller.eventInterpreter)
        controller.eventIntake.beginPerformanceCapture()

        XCTAssertTrue(handler.terminateViewportGesture(
            in: fixture.ws1,
            sessionID: sessionID,
            disposition: .settleLiveOffsetWithoutRelayout
        ))

        XCTAssertEqual(handler.tapInputs.gesturePhase, .idle)
        XCTAssertNil(handler.state.lockedGestureContext)
        XCTAssertTrue(scrollVerdict(fixture, momentumPhase: 0, phase: 0))
        XCTAssertEqual(controller.eventIntake.performanceSnapshot()?.acceptedEvents, 0)
    }

    private func sendRawFrame(
        _ source: MultitouchGestureSource,
        generation: UInt,
        fingers: Int,
        x: CGFloat,
        y: CGFloat,
        at timestamp: TimeInterval,
        location: CGPoint
    ) {
        source.handleRawFrame(
            MultitouchGestureSource.RawFrame(
                touches: (0 ..< fingers).map { _ in
                    MultitouchGestureSource.RawTouch(x: Float(x), y: Float(y))
                },
                timestamp: timestamp
            ),
            generation: generation,
            location: location
        )
    }
}
