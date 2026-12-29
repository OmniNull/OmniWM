// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceSwipePresentationTests: XCTestCase {
    func testSwipeAndKeyboardSlideExcludeOuterGapsOnlyWhenFullscreenDoes() throws {
        let (controller, swipe, monitor, source) = try fixture()
        defer { swipe.cancelAll(reason: "test-complete") }
        let outer = Struts(
            left: Self.sourceFrame.minX, right: Self.sourceFrame.minX,
            top: Self.sourceFrame.minY, bottom: Self.sourceFrame.minY
        )
        let gaps = controller.settings.gaps
        gaps.outerGapLeft = Double(outer.left)
        gaps.outerGapRight = Double(outer.right)
        gaps.outerGapTop = Double(outer.top)
        gaps.outerGapBottom = Double(outer.bottom)
        gaps.fullscreenUsesOuterGaps = false
        XCTAssertEqual(swipe.makePreparation(monitorId: monitor.id)?.frame, monitor.visibleFrame)

        gaps.fullscreenUsesOuterGaps = true
        let expected = computeWorkingArea(
            parentArea: monitor.visibleFrame, scale: controller.backingScaleFactor(for: monitor), struts: outer
        )
        let contactTime: TimeInterval = 1
        _ = swipe.prepare(monitorId: monitor.id, timestamp: contactTime)
        XCTAssertTrue(swipe.begin(
            axis: .horizontal, cumulative: Double(TrackpadGestureIntent.recognitionThreshold), timestamp: contactTime
        ))
        XCTAssertEqual(swipe.flight?.preparation.frame, expected)
        swipe.cancel(reason: "test-switch-to-keyboard")

        let next = try XCTUnwrap(controller.workspaceManager.nextWorkspaceInOrder(
            on: monitor.id, from: source, wrapAround: true
        ))
        XCTAssertTrue(swipe.animateSwitch(to: next.id, on: monitor.id, isNext: true))
        XCTAssertEqual(swipe.flights[monitor.id]?.preparation.frame, expected)
    }

    func testSlideFrameExcludesSideAndBottomBarReservations() throws {
        let (controller, swipe, monitor, _) = try fixture()
        let bar = controller.settings.workspaceBar
        bar.enabled = true
        bar.reserveLayoutSpace = true
        bar.revealModifier = .off
        let thickness = CGFloat(bar.height)
        let scale = controller.backingScaleFactor(for: monitor)
        let cases: [(WorkspaceBarPosition, Struts)] = [
            (.left, .init(left: thickness)),
            (.right, .init(right: thickness)),
            (.bottom, .init(bottom: thickness))
        ]
        for (position, reservation) in cases {
            bar.position = position
            let expected = computeWorkingArea(parentArea: monitor.visibleFrame, scale: scale, struts: reservation)
            XCTAssertEqual(swipe.makePreparation(monitorId: monitor.id)?.frame, expected, position.rawValue)
        }
    }

    func testSlideFrameCountsTheMenuBarInsetOnce() throws {
        let menuBarInset = Self.sourceFrame.minY
        let (controller, swipe, monitor, _) = try fixture(menuBarInset: menuBarInset)
        let outerTop = menuBarInset + Self.sourceFrame.minY
        controller.settings.gaps.outerGapTop = Double(outerTop)
        controller.settings.gaps.fullscreenUsesOuterGaps = true
        let remainingTop = normalizedTopStrut(top: outerTop, menuBarInset: menuBarInset, reservedTopInset: 0)
        let expected = computeWorkingArea(
            parentArea: monitor.visibleFrame, scale: controller.backingScaleFactor(for: monitor),
            struts: .init(top: remainingTop)
        )

        XCTAssertEqual(swipe.makePreparation(monitorId: monitor.id)?.frame, expected)
    }

    func testSlideFrameUsesVisibleFrameWhenTheCropIsEmpty() throws {
        let (controller, swipe, monitor, _) = try fixture()
        controller.settings.gaps.outerGapLeft = Double(monitor.visibleFrame.width)
        controller.settings.gaps.fullscreenUsesOuterGaps = true
        let crop = monitor.visibleFrame.intersection(controller.fullscreenLayoutFrame(for: monitor))
        XCTAssertTrue(crop.isEmpty)

        XCTAssertEqual(swipe.makePreparation(monitorId: monitor.id)?.frame, monitor.visibleFrame)
    }

    func testASwipeMovesOnARefreshBetweenTwoFingerReports() throws {
        let interval = 0.015, travel = 40.0
        var now: TimeInterval = 1
        let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: { now })
        defer { swipe.cancelAll(reason: "test-complete") }
        _ = swipe.prepare(monitorId: monitor.id, timestamp: now)
        XCTAssertTrue(swipe.begin(axis: .vertical, cumulative: travel, timestamp: now, clockOffset: 0))
        XCTAssertTrue(controller.layoutRefreshController.workspaceSwipe.hasDisplayWork(monitor.displayId))
        for report in 2 ... 4 {
            now += interval
            XCTAssertTrue(swipe.update(cumulative: travel * Double(report), timestamp: now, clockOffset: 0))
        }
        let flight = try XCTUnwrap(swipe.flight)
        let step = travel / WorkspaceSwipeMotion.travelUnits
        let caughtUp = now + interval * SwipeTracker.trailingShare
        for refresh in [caughtUp - interval / 3, caughtUp, caughtUp + interval / 3] {
            swipe.tick(displayId: monitor.displayId, timestamp: refresh)
            XCTAssertEqual(flight.progress, step * (3 + (refresh - caughtUp) / interval), accuracy: 1e-9)
        }
        XCTAssertFalse(swipe.tick(displayId: monitor.displayId, timestamp: caughtUp + interval / 3))
        let shown = flight.progress
        XCTAssertTrue(swipe.release(timestamp: now, allowFlick: true))
        XCTAssertTrue(swipe.tick(displayId: monitor.displayId, timestamp: caughtUp + interval / 3))
        XCTAssertEqual(flight.progress, shown, accuracy: 1e-9)
        XCTAssertEqual(flight.motion.target, 1)
    }

    func testASwipeHoldsBackASmallStepBackUntilTheNextRefresh() throws {
        let interval = 0.015, travel = 40.0
        for (keptSpeed, waits) in [(0.75, true), (0.25, false)] {
            var now: TimeInterval = 1
            let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: { now })
            defer { swipe.cancelAll(reason: "test-complete") }
            _ = swipe.prepare(monitorId: monitor.id, timestamp: now)
            XCTAssertTrue(swipe.begin(axis: .vertical, cumulative: travel, timestamp: now, clockOffset: 0))
            XCTAssertTrue(controller.layoutRefreshController.workspaceSwipe.hasDisplayWork(monitor.displayId))
            for report in 2 ... 3 {
                now += interval
                XCTAssertTrue(swipe.update(cumulative: travel * Double(report), timestamp: now, clockOffset: 0))
            }
            let flight = try XCTUnwrap(swipe.flight)
            let farthest = now + interval * (SwipeTracker.trailingShare + SwipeTracker.reachShare)
            swipe.tick(displayId: monitor.displayId, timestamp: farthest)
            let ahead = flight.progress
            now += interval
            XCTAssertTrue(swipe.update(cumulative: travel * (3 + keptSpeed), timestamp: now, clockOffset: 0))
            if waits { XCTAssertEqual(flight.progress, ahead) } else { XCTAssertLessThan(flight.progress, ahead) }
            let shown = flight.progress
            swipe.tick(displayId: monitor.displayId, timestamp: farthest + interval / 2)
            XCTAssertGreaterThan(flight.progress, shown)
        }
    }

    func testACaughtSwipeFollowsTheFingerBeforeItsFirstReport() throws {
        let interval = 0.015, travel = 40.0
        var now: TimeInterval = 1
        let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: { now })
        defer { swipe.cancelAll(reason: "test-complete") }
        _ = swipe.prepare(monitorId: monitor.id, timestamp: now)
        XCTAssertTrue(swipe.begin(axis: .vertical, cumulative: travel, timestamp: now, clockOffset: 0))
        for report in 2 ... 4 {
            now += interval
            XCTAssertTrue(swipe.update(cumulative: travel * Double(report), timestamp: now, clockOffset: 0))
        }
        XCTAssertTrue(swipe.release(timestamp: now, allowFlick: false))
        XCTAssertEqual(swipe.flight?.motion.target, 0)
        now += interval
        swipe.tick(displayId: monitor.displayId, timestamp: now)
        XCTAssertTrue(swipe.prepare(monitorId: monitor.id, timestamp: now, clockOffset: 0))
        let flight = try XCTUnwrap(swipe.flight)
        let caught = flight.progress
        XCTAssertGreaterThan(caught, 0)
        XCTAssertTrue(controller.layoutRefreshController.workspaceSwipe.hasDisplayWork(monitor.displayId))
        swipe.tick(displayId: monitor.displayId, timestamp: now + interval / 2)
        XCTAssertTrue(swipe.hasDisplayWork(monitor.displayId))
        XCTAssertEqual(flight.progress, caught)
        for report in 1 ... 2 {
            now += interval
            XCTAssertTrue(swipe.update(cumulative: travel * Double(report), timestamp: now, clockOffset: 0))
        }
        swipe.tick(displayId: monitor.displayId, timestamp: now + interval * SwipeTracker.trailingShare)
        XCTAssertEqual(flight.progress, caught + travel * 2 / WorkspaceSwipeMotion.travelUnits, accuracy: 1e-9)
    }

    func testWithoutAFingerClockASwipeShowsTheNewestReport() throws {
        let (controller, swipe, monitor, _) = try fixture()
        defer { swipe.cancelAll(reason: "test-complete") }
        let travel = 40.0
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        XCTAssertTrue(swipe.begin(axis: .vertical, cumulative: travel, timestamp: 1))
        XCTAssertTrue(swipe.update(cumulative: travel * 2, timestamp: 1.015))
        XCTAssertEqual(try XCTUnwrap(swipe.flight).progress, travel / WorkspaceSwipeMotion.travelUnits, accuracy: 1e-9)
        XCTAssertFalse(controller.layoutRefreshController.workspaceSwipe.hasDisplayWork(monitor.displayId))
    }

    func testPreparedDynamicDestinationSurvivesRefreshUntilContactEnds() throws {
        let (controller, swipe, monitor, _) = try fixture()
        let manager = controller.workspaceManager
        let dynamic = try XCTUnwrap(manager.createDynamicWorkspace(named: "99", on: monitor.id))
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        XCTAssertEqual(swipe.preparation?.previous?.id, dynamic.id)
        let refreshController = controller.layoutRefreshController
        refreshController.finishRefresh(
            .init(kind: .immediateRelayout, reason: .workspaceTransition),
            didComplete: true, generation: refreshController.layoutState.refreshGeneration
        )
        XCTAssertNotNil(manager.descriptor(for: dynamic.id))

        swipe.stopPreparing(warm: true)

        XCTAssertNil(manager.descriptor(for: dynamic.id))
    }

    func testDynamicSourceSurvivesCommittedSwipeUntilPlacementCompletes() throws {
        let (controller, swipe, monitor, configuredId) = try fixture()
        let manager = controller.workspaceManager
        let dynamic = try XCTUnwrap(manager.createDynamicWorkspace(named: "99", on: monitor.id))
        XCTAssertTrue(manager.setActiveWorkspace(dynamic.id, on: monitor.id))
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        XCTAssertEqual(swipe.flight?.destination.id, configuredId)
        XCTAssertTrue(swipe.update(cumulative: 260, timestamp: 1.11))
        XCTAssertTrue(swipe.release(timestamp: 1.4, allowFlick: true))
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, configuredId)
        XCTAssertEqual(swipe.flight?.phase, .waitingForPlacement)

        let refreshController = controller.layoutRefreshController
        let refresh = try XCTUnwrap(refreshController.layoutState.activeRefresh)
        refreshController.layoutState.activeRefreshTask?.cancel()
        refreshController.layoutState.didExecuteEffectPlan = true
        refreshController.finishRefresh(
            refresh, didComplete: true, generation: refreshController.layoutState.refreshGeneration
        )
        XCTAssertNotNil(manager.descriptor(for: dynamic.id))
        XCTAssertTrue(swipe.hasPresentation)

        swipe.didSubmitPlacement()

        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertNil(manager.descriptor(for: dynamic.id))
        XCTAssertNotNil(manager.descriptor(for: configuredId))
    }

    func testSingleRecognitionFrameFlickCommitsForEitherInputSign() throws {
        for cumulative in [-180.0, 180.0] {
            let (controller, swipe, monitor, source) = try fixture()
            _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
            swipe.begin(
                axis: .horizontal, cumulative: cumulative, timestamp: 1.03,
                recognitionMovement: SwipeEvent(delta: cumulative, timestamp: 1)
            )
            let flight = try XCTUnwrap(swipe.flight)
            XCTAssertEqual(flight.progress, 0)
            XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, source)
            XCTAssertTrue(swipe.release(timestamp: 1.04, allowFlick: true))
            XCTAssertEqual(flight.motion.target, 1)
            swipe.tick(displayId: monitor.displayId, timestamp: 3)
            XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, flight.destination.id)
            swipe.didSubmitPlacement()
            XCTAssertFalse(swipe.hasPresentation)
        }
    }

    func testWorkspaceSwipeSensitivityScalesTheFingerTravelOfAnAnimatedSwipe() throws {
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let step: CGFloat = 1.0 / 64
        let start: CGFloat = 0.25
        let movingFrames = 14
        let stillFrames = 10
        let recognitionFrames = (TrackpadGestureIntent.recognitionThreshold / (step * units)).rounded(.up)
        let travelAfterRecognition = Double(step * units * (CGFloat(movingFrames) - recognitionFrames))
        let heights = [start] + (1 ... movingFrames).map { start + step * CGFloat($0) }
            + Array(repeating: start + step * CGFloat(movingFrames), count: stillFrames)
        func release(sensitivity: Double) throws -> (progress: Double, target: Double?) {
            let (controller, swipe, _, _) = try fixture()
            controller.settings.gestures.scrollEnabled = false
            controller.settings.gestures.workspaceSwipeEnabled = true
            controller.settings.gestures.workspaceSwipeSensitivity = sensitivity
            for (index, height) in heights.enumerated() {
                let touch = MouseEventHandler.GestureTouchSample(
                    phase: .moved, normalizedPosition: CGPoint(x: 0.5, y: height)
                )
                controller.mouseEventHandler.receiveTapGestureEvent(.init(
                    location: CGPoint(x: 800, y: 450),
                    phaseRawValue: (index == 0 ? NSEvent.Phase.began : .changed).rawValue,
                    timestamp: 1 + 0.05 * Double(index),
                    touches: [touch, touch, touch]
                ))
            }
            let flight = try XCTUnwrap(swipe.flight)
            let progress = flight.progress
            controller.mouseEventHandler.receiveTapGestureEvent(.init(
                location: CGPoint(x: 800, y: 450),
                phaseRawValue: NSEvent.Phase.ended.rawValue,
                timestamp: 1 + 0.05 * Double(heights.count),
                touches: []
            ))
            let target = flight.motion.target
            swipe.cancel(reason: "test-complete")
            return (progress, target)
        }

        let doubled = 2.0
        let standard = try release(sensitivity: 1)
        let raised = try release(sensitivity: doubled)
        XCTAssertEqual(standard.progress, travelAfterRecognition / WorkspaceSwipeMotion.travelUnits)
        XCTAssertEqual(raised.progress, doubled * travelAfterRecognition / WorkspaceSwipeMotion.travelUnits)
        XCTAssertEqual(standard.target, 0)
        XCTAssertEqual(raised.target, 1)
    }

    func testCommittedSwipeKeepsItsProgressWhenSensitivityChangesWithoutTravel() throws {
        let (controller, swipe, monitor, _) = try fixture()
        defer { swipe.cancel(reason: "test-complete") }
        let gestures = controller.settings.gestures
        gestures.scrollEnabled = false
        gestures.workspaceSwipeEnabled = true
        gestures.workspaceSwipeSensitivity = SettingsExport.Gestures.defaultWorkspaceSwipeSensitivity

        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let start = CGPoint(x: 0.5, y: 0.25)
        let recognitionY = start.y + TrackpadGestureIntent.recognitionThreshold * 2 / units
        let trackingY = recognitionY + CGFloat(WorkspaceSwipeMotion.travelUnits) / 4 / units
        let fingerCount = gestures.workspaceSwipeFingerCount.rawValue
        var timestamp: TimeInterval = 1

        func frame(_ phase: NSEvent.Phase, at y: CGFloat) {
            let touch = MouseEventHandler.GestureTouchSample(
                phase: .moved, normalizedPosition: CGPoint(x: start.x, y: y)
            )
            controller.mouseEventHandler.receiveTapGestureEvent(.init(
                location: monitor.frame.center,
                phaseRawValue: phase.rawValue,
                timestamp: timestamp,
                touches: Array(repeating: touch, count: fingerCount)
            ))
            timestamp += 1
        }

        frame(.began, at: start.y)
        frame(.changed, at: recognitionY)
        frame(.changed, at: trackingY)
        let flight = try XCTUnwrap(swipe.flight)
        let progress = flight.progress
        XCTAssertGreaterThan(progress, 0)

        gestures.workspaceSwipeSensitivity = GestureSettings.workspaceSwipeSensitivityRange.upperBound
        frame(.changed, at: trackingY)

        XCTAssertTrue(swipe.flight === flight)
        XCTAssertEqual(flight.progress, progress)
    }

    func testAnimationFollowsInputAxisWithConfiguredDestinationDirection() throws {
        for axis in WorkspaceSwipeAxis.allCases {
            for inverted in [false, true] {
                for cumulative in [-20.0, 20.0] {
                    let (controller, swipe, monitor, source) = try fixture()
                    let third = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "3", createIfMissing: true))
                    controller.workspaceManager.assignWorkspaceToMonitor(third, monitorId: monitor.id)
                    controller.settings.gestures.invertDirection = inverted
                    _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
                    swipe.begin(axis: axis, cumulative: cumulative, timestamp: 1.01)
                    let flight = try XCTUnwrap(swipe.flight)
                    let next = axis == .vertical ? (inverted == (cumulative > 0)) : (inverted == (cumulative < 0))
                    let expected = next
                        ? controller.workspaceManager.nextWorkspaceInOrder(
                            on: monitor.id,
                            from: source,
                            wrapAround: true
                        )
                        : controller.workspaceManager.previousWorkspaceInOrder(
                            on: monitor.id,
                            from: source,
                            wrapAround: true
                        )
                    XCTAssertEqual(flight.destination.id, expected?.id)
                    XCTAssertTrue(swipe.update(cumulative: cumulative * 8.5, timestamp: 1.1))
                    XCTAssertEqual(flight.progress, 0.5)
                    let sourceOffset = flight.offset(destination: false)
                    let destinationOffset = flight.offset(destination: true)
                    switch axis {
                    case .horizontal:
                        let distance = monitor.visibleFrame.width * 1.1 / 2
                        XCTAssertEqual(sourceOffset.dy, 0)
                        XCTAssertEqual(destinationOffset.dy, 0)
                        XCTAssertEqual(sourceOffset.dx, next ? -distance : distance)
                        XCTAssertEqual(destinationOffset.dx, next ? distance : -distance)
                    case .vertical:
                        let distance = monitor.visibleFrame.height * 1.1 / 2
                        XCTAssertEqual(sourceOffset.dx, 0)
                        XCTAssertEqual(destinationOffset.dx, 0)
                        XCTAssertEqual(sourceOffset.dy, next ? distance : -distance)
                        XCTAssertEqual(destinationOffset.dy, next ? -distance : distance)
                    }
                    swipe.cancel(reason: "test-complete")
                }
            }
        }
    }

    func testPreviewTrackingKeepsWorkspaceUntilReleaseSettles() throws {
        let (controller, swipe, monitor, source) = try fixture()
        let next = try XCTUnwrap(controller.workspaceManager.nextWorkspaceInOrder(
            on: monitor.id,
            from: source,
            wrapAround: true
        ))
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1))
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        XCTAssertTrue(swipe.update(cumulative: 260, timestamp: 1.11))
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, source)
        XCTAssertTrue(swipe.release(timestamp: 1.4, allowFlick: true))
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, source)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, next.id)
        XCTAssertEqual(swipe.flight?.phase, .waitingForPlacement)
        swipe.didSubmitPlacement()
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testDisplayTickUsesMediaClockWithoutCompletingReleaseImmediately() throws {
        let mediaTime = 288343.0
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { mediaTime })
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1673)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1673.01)
        swipe.update(cumulative: 260, timestamp: 1673.11)
        XCTAssertTrue(swipe.release(timestamp: 1673.4, allowFlick: true))
        let destination = try XCTUnwrap(swipe.flight).destination.id

        swipe.tick(displayId: monitor.displayId, timestamp: mediaTime + 0.01)

        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, source)
        XCTAssertEqual(swipe.flight?.phase, .settling)
        XCTAssertGreaterThan(try XCTUnwrap(swipe.flight).progress, 0.8)
        XCTAssertLessThan(try XCTUnwrap(swipe.flight).progress, 1)
        swipe.tick(displayId: monitor.displayId, timestamp: mediaTime + 1)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, destination)
        XCTAssertEqual(swipe.flight?.phase, .waitingForPlacement)
        swipe.didSubmitPlacement()
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testFailedSettlementRetainsPresentationUntilPendingRevealEnds() throws {
        let (controller, swipe, monitor, _) = try fixture()
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        let flight = try XCTUnwrap(swipe.flight)
        let token = WindowToken(pid: 764_921, windowId: 764_922)
        let axRef = AXWindowRef(element: AXUIElementCreateApplication(token.pid), windowId: token.windowId)
        let entry = WindowState(
            token: token, axRef: axRef, workspaceId: flight.destination.id, mode: .floating,
            managedReplacementMetadata: nil, ruleEffects: .none, admissionHints: .none
        )
        let targetFrame = CGRect(x: 40, y: 50, width: 600, height: 400)
        let transaction = try XCTUnwrap(controller.layoutRefreshController.beginPendingRevealTransaction(
            for: entry,
            hiddenState: HiddenState(proportionalPosition: .zero, referenceMonitorId: monitor.id, reason: .scratchpad),
            targetFrame: targetFrame,
            monitor: monitor
        ))
        let settlement = AXFrameSettlement(tokens: [token])
        flight.phase = .waitingForPlacement
        flight.settlement = settlement
        controller.axManager.workspaceFrameSettlements = [settlement]
        settlement.reject(.init(pid: token.pid, window: axRef, frame: targetFrame))
        settlement.seal()
        XCTAssertTrue(settlement.failed)
        XCTAssertTrue(settlement.isSettled)

        swipe.checkSettlement()

        XCTAssertTrue(swipe.hasPresentation)
        XCTAssertTrue(swipe.flight === flight)
        XCTAssertNotNil(controller.layoutRefreshController.takePendingRevealTransaction(
            for: token.windowId, matching: transaction
        ))
        swipe.checkSettlement()
        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertTrue(controller.axManager.workspaceFrameSettlements.isEmpty)
    }

    func testUnrelatedEffectPlanDoesNotSealPlacementSettlement() throws {
        let (controller, swipe, monitor, _) = try fixture()
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        swipe.update(cumulative: 260, timestamp: 1.11)
        swipe.release(timestamp: 1.4, allowFlick: true)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        let settlement = try XCTUnwrap(swipe.flight?.settlement)
        XCTAssertTrue(controller.layoutRefreshController.workspaceSwipe === swipe)
        XCTAssertFalse(settlement.sealed)

        controller.layoutRefreshController.applyEffectPlan(EffectPlan(), controller: controller)

        XCTAssertFalse(settlement.sealed)
        XCTAssertTrue(swipe.hasPresentation)
        swipe.didSubmitPlacement()
        XCTAssertTrue(settlement.sealed)
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testCancellationDoesNotSwitchWorkspace() throws {
        let (controller, swipe, monitor, source) = try fixture()
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        swipe.update(cumulative: 70, timestamp: 1.11)
        swipe.release(timestamp: 1.4, allowFlick: true)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, source)
        XCTAssertFalse(swipe.hasPresentation)
    }

    private typealias SnapshotGate = WorkspaceSwipeSourceSnapshotTests.SnapshotGate

    private func swipeWaitingForDestination(_ gate: SnapshotGate) async throws -> PreviewFixture {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: makeBackdrop(), hasCaptureAccess: { true },
            captureDisplay: { _, frame in await gate.capture(frame) }
        )
        let (controller, swipe, monitor, _) = try fixture(previewSurface: preview)
        addTeardownBlock { @MainActor in
            swipe.cancelAll(reason: "test")
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let destination = try XCTUnwrap(swipe.makePreparation(monitorId: monitor.id)?.next)
        _ = WindowAdmissionTestSupport.track(Self.previewToken, in: destination.id, controller: controller)
        let handle = try XCTUnwrap(controller.workspaceManager.handle(for: Self.previewToken))
        let item = WorkspaceSwipePreview.Item(handle: handle, frame: Self.sourceFrame)
        preview.warm(source: [], destination: [item], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: XCTUnwrap(driver.streams.first), into: capture)
        try await driver.waitForStops(1)

        let now = swipe.mediaTimeProvider()
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: now))
        let preparation = try XCTUnwrap(swipe.preparation)
        swipe.preparation = .init(
            monitor: monitor, frame: preparation.frame, source: preparation.source, previous: preparation.previous,
            next: .init(id: destination.id, items: [item])
        )
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeWallpaperImage(), finishing: initial)
        let recognized = Double(TrackpadGestureIntent.recognitionThreshold)
        XCTAssertTrue(swipe.begin(axis: .vertical, cumulative: recognized, timestamp: now))
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        XCTAssertFalse(preview.isVisible)
        return PreviewFixture(
            controller: controller, driver: driver, capture: capture, preview: preview, swipe: swipe,
            monitor: monitor, sourceItem: item
        )
    }

    func testCommitStopsRefreshAndRejectsLatePicturesAndReveal() async throws {
        let gate = SnapshotGate()
        let fixture = try await swipeWaitingForDestination(gate)
        let preview = fixture.preview
        let swipe = fixture.swipe
        let sleeper = ManualSleeper()
        swipe.handoffSleep = { _, limit in try await sleeper.sleep(for: limit) }
        swipe.handoffWindowInfo = { ids in
            Dictionary(uniqueKeysWithValues: ids.map { ($0, Self.windowInfo(id: $0, appKitFrame: Self.parkedFrame)) })
        }
        let flight = try XCTUnwrap(swipe.flight)
        let now = swipe.mediaTimeProvider()
        let full = Double(TrackpadGestureIntent.recognitionThreshold) + WorkspaceSwipeMotion.travelUnits
        XCTAssertTrue(swipe.update(cumulative: full, timestamp: now))
        XCTAssertTrue(swipe.release(timestamp: now, allowFlick: true))
        XCTAssertEqual(flight.motion.target, 1)
        XCTAssertFalse(preview.isVisible)
        preview.refreshSource(monitor: fixture.monitor)
        let throughRelease = try XCTUnwrap(preview.sourceSnapshotTask)
        let shown = try makeWallpaperImage()
        try await gate.deliver(shown, finishing: throughRelease)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === shown)
        XCTAssertFalse(preview.isVisible)
        preview.refreshSource(monitor: fixture.monitor)
        let late = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.waitForCapture()

        swipe.commit(flight)
        XCTAssertEqual(flight.phase, .waitingForPlacement)
        XCTAssertTrue(late.isCancelled)
        XCTAssertNil(preview.sourceSnapshotTask)
        try await gate.deliver(makeWallpaperImage(), finishing: late)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === shown)
        preview.refreshSource(monitor: fixture.monitor)
        XCTAssertNil(preview.sourceSnapshotTask)
        guard late.isCancelled else { return }
        swipe.didSubmitPlacement(flight)
        let handoff = try XCTUnwrap(flight.handoff)
        await handoff.readback?.value
        XCTAssertTrue(swipe.flight === flight)
        try await publishWorkspaceSwipeTestFrame(
            through: XCTUnwrap(fixture.driver.streams.last), into: fixture.capture
        )
        XCTAssertFalse(preview.isVisible)
    }

    func testRefreshContinuesThroughReleaseAndCatchOfCancellingSettle() async throws {
        let gate = SnapshotGate()
        let fixture = try await swipeWaitingForDestination(gate)
        let swipe = fixture.swipe
        let preview = fixture.preview
        let now = swipe.mediaTimeProvider()
        let moved = Double(TrackpadGestureIntent.recognitionThreshold) + WorkspaceSwipeMotion.travelUnits / 4
        XCTAssertTrue(swipe.update(cumulative: moved, timestamp: now))
        XCTAssertTrue(swipe.release(timestamp: now, allowFlick: false))
        XCTAssertEqual(swipe.flight?.motion.target, 0)
        let flight = try XCTUnwrap(swipe.flight)
        func checkRefresh() async throws {
            preview.refreshSource(monitor: fixture.monitor)
            let refresh = try XCTUnwrap(preview.sourceSnapshotTask)
            let picture = try makeWallpaperImage()
            try await gate.deliver(picture, finishing: refresh)
            XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === picture)
            XCTAssertFalse(preview.isVisible)
        }
        try await checkRefresh()
        XCTAssertTrue(swipe.prepare(monitorId: fixture.monitor.id, timestamp: now))
        XCTAssertTrue(swipe.flight === flight)
        XCTAssertNil(flight.motion.target)
        try await checkRefresh()
    }

    func testContactDuringLandingRequestsItsOwnSnapshotWhenRecognizedAfterHandoff() throws {
        let fixture = try previewFixture()
        let swipe = fixture.swipe
        let monitor = fixture.monitor
        let now = swipe.mediaTimeProvider()
        let preparation = try XCTUnwrap(swipe.makePreparation(monitorId: monitor.id))
        let destination = try XCTUnwrap(preparation.next)
        let recognized = Double(TrackpadGestureIntent.recognitionThreshold)
        let flight = WorkspaceSwipePresentation.Flight(
            preparation: preparation, destination: destination, axis: .vertical,
            cumulative: recognized, isNext: true, timestamp: now, recognitionMovement: nil
        )
        swipe.install(flight, after: nil)
        swipe.commit(flight)
        XCTAssertEqual(flight.phase, .waitingForPlacement)
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: now))
        XCTAssertNil(fixture.preview.sourceSnapshotTask)
        swipe.finishHandoff(flight, confirmed: true)
        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertNil(fixture.preview.sourceSnapshotTask)
        XCTAssertFalse(swipe.begin(axis: .vertical, cumulative: -recognized, timestamp: now))
        XCTAssertEqual(swipe.preparation?.source.id, destination.id)
        XCTAssertNotNil(fixture.preview.sourceSnapshotTask)
    }

    func testTouchCatchesCancellingSettleAtCurrentProgress() throws {
        var mediaTime = 1.3
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { mediaTime })
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        swipe.update(cumulative: 80, timestamp: 1.05)
        swipe.release(timestamp: 1.3, allowFlick: true)
        XCTAssertEqual(swipe.flight?.motion.target, 0)
        mediaTime = 1.31
        let expected = try XCTUnwrap(swipe.flight).motion.progress(at: mediaTime)
        XCTAssertTrue(swipe.prepare(monitorId: monitor.id, timestamp: 1.31))
        XCTAssertEqual(try XCTUnwrap(swipe.flight).progress, expected)
        XCTAssertNil(swipe.flight?.motion.target)
        mediaTime = 1.6
        swipe.release(timestamp: 1.6, allowFlick: true)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, source)
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testOnePastSwipeCreatesItsDestinationOnlyOnceRecognized() throws {
        let (controller, swipe, monitor, _) = try fixture()
        let manager = controller.workspaceManager
        controller.settings.workspaces.configurations = ["1", "2"].map { WorkspaceConfiguration(name: $0) }
        manager.applySettings()
        let last = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        _ = WindowAdmissionTestSupport.track(
            WindowToken(pid: 982_001, windowId: 982_002), in: last, controller: controller
        )
        XCTAssertTrue(manager.setActiveWorkspace(last, on: monitor.id))
        controller.settings.gestures.workspaceSwipeEdgeBehavior = .onePast

        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        XCTAssertNil(swipe.preparation?.next)
        XCTAssertNil(manager.workspaceId(named: "3"))

        swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.01)

        let created = try XCTUnwrap(manager.workspaceId(named: "3"))
        XCTAssertEqual(try XCTUnwrap(swipe.flight).destination.id, created)
        swipe.cancel(reason: "test-complete")
    }

    func testTouchDuringCommittingSettleLeavesTheSwitchRunning() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: { mediaTime })
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        swipe.update(cumulative: 80, timestamp: 1.05)
        swipe.release(timestamp: 1.06, allowFlick: true)
        let destination = try XCTUnwrap(swipe.flight).destination.id
        mediaTime = 1.07
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.07))
        XCTAssertNil(swipe.flight)
        XCTAssertEqual(swipe.flights[monitor.id]?.motion.target, 1)
        swipe.stopPreparing(warm: true)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, destination)
    }

    func testSwipeDuringCommittingSettleChainsFromTheDestination() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: { mediaTime })
        let manager = controller.workspaceManager
        let third = try XCTUnwrap(manager.workspaceId(for: "3", createIfMissing: true))
        manager.assignWorkspaceToMonitor(third, monitorId: monitor.id)
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.01)
        swipe.update(cumulative: -80, timestamp: 1.05)
        swipe.release(timestamp: 1.06, allowFlick: true)
        let first = try XCTUnwrap(swipe.flight)
        XCTAssertEqual(first.motion.target, 1)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))
        let residual = try XCTUnwrap(first.residual(at: mediaTime))
        XCTAssertGreaterThan(residual.dx, 0)

        swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12)

        let second = try XCTUnwrap(swipe.flight)
        XCTAssertFalse(second === first)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(second.preparation.source.id, first.destination.id)
        XCTAssertEqual(
            second.destination.id,
            manager.nextWorkspaceInOrder(on: monitor.id, from: first.destination.id, wrapAround: true)?.id
        )
        XCTAssertEqual(second.offset(destination: false).dx, residual.dx)
        XCTAssertTrue(swipe.hasDisplayWork(monitor.displayId))

        XCTAssertTrue(swipe.update(cumulative: -260, timestamp: 1.2))
        mediaTime = 1.4
        XCTAssertTrue(swipe.release(timestamp: 1.4, allowFlick: true))
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, second.destination.id)
        XCTAssertEqual(second.carried, .zero)
        swipe.didSubmitPlacement()
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testKeyboardSlideStartsAfterPreviewCapture() throws {
        var mediaTime = 0.0
        var captureDuration: TimeInterval = 0
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: try makeBackdrop { mediaTime += captureDuration },
            hasCaptureAccess: { true }, captureDisplay: { _, _ in nil }
        )
        let (controller, swipe, monitor, source) = try fixture(
            previewSurface: preview,
            mediaTimeProvider: { mediaTime }
        )
        let duration = slideDuration(controller)
        captureDuration = duration
        let manager = controller.workspaceManager
        let next = try XCTUnwrap(manager.nextWorkspaceInOrder(on: monitor.id, from: source, wrapAround: true))

        XCTAssertTrue(swipe.animateSwitch(to: next.id, on: monitor.id, isNext: true))
        let flight = try XCTUnwrap(swipe.flights[monitor.id])
        swipe.didSubmitPlacement(flight)
        XCTAssertEqual(mediaTime, captureDuration)
        XCTAssertEqual(flight.motion.progress(at: mediaTime), 0)
        swipe.tick(displayId: monitor.displayId, timestamp: mediaTime + duration / 2)
        XCTAssertGreaterThan(flight.progress, 0)
        XCTAssertLessThan(flight.progress, 1)
        swipe.tick(displayId: monitor.displayId, timestamp: mediaTime + duration)
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testKeyboardSwitchCommitsAtOnceAndSlidesUntilBothFinish() throws {
        var mediaTime = 0.0
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { mediaTime })
        let duration = slideDuration(controller)
        let manager = controller.workspaceManager
        let next = try XCTUnwrap(manager.nextWorkspaceInOrder(on: monitor.id, from: source, wrapAround: true))
        let previous = manager.onSessionStateChanged
        var previewVisibleAtCommit: Bool?
        manager.onSessionStateChanged = { scope in
            defer { previous?(scope) }
            guard previewVisibleAtCommit == nil, manager.activeWorkspace(on: monitor.id)?.id == next.id else { return }
            let panel = controller.ownedWindowRegistry.visibleWindows(kind: .workspaceSwipe).first
            let info = panel.flatMap {
                CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID($0.windowNumber)) as? [[String: Any]]
            }
            previewVisibleAtCommit = info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
        }

        XCTAssertTrue(swipe.animateSwitch(to: next.id, on: monitor.id, isNext: true))
        manager.onSessionStateChanged = previous

        XCTAssertEqual(previewVisibleAtCommit, true)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, next.id)
        let flight = try XCTUnwrap(swipe.flights[monitor.id])
        XCTAssertTrue(flight.isKeyboard)
        XCTAssertNil(swipe.flight)
        XCTAssertTrue(swipe.hasDisplayWork(monitor.displayId))

        swipe.didSubmitPlacement(flight)
        XCTAssertTrue(swipe.hasPresentation)

        mediaTime = duration / 2
        swipe.tick(displayId: monitor.displayId, timestamp: mediaTime)
        XCTAssertGreaterThan(flight.progress, 0)
        XCTAssertLessThan(flight.progress, 1)
        XCTAssertTrue(swipe.hasPresentation)

        swipe.tick(displayId: monitor.displayId, timestamp: duration)
        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertFalse(swipe.hasDisplayWork(monitor.displayId))
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, next.id)
    }

    func testConfirmedSwipeAndKeyboardSlideFadeAfterThePreviewFinishes() throws {
        for keyboard in [false, true] {
            let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { .zero })
            let duration = slideDuration(controller)
            let manager = controller.workspaceManager
            let destination = try XCTUnwrap(manager.nextWorkspaceInOrder(
                on: monitor.id,
                from: source,
                wrapAround: true
            ))
            controller.settings.borders.enabled = true
            controller.settings.workspaceBar.enabled = false
            controller.settings.workspaces.focusBorderFadeIn = true
            let token = WindowToken(pid: 764_945, windowId: 764_946)
            _ = WindowAdmissionTestSupport.track(token, in: destination.id, controller: controller)
            controller.axManager.confirmFrameWrite(for: token.windowId, frame: Self.sourceFrame)
            let oldPanels = NSApp.windows.compactMap { $0 as? BorderLayerPanel }.map(\.windowNumber)
            defer {
                controller.hasStartedServices = false
                swipe.cancelAll(reason: "test")
                controller.surfaceReconciler.cleanup()
            }
            if keyboard {
                XCTAssertTrue(swipe.animateSwitch(to: destination.id, on: monitor.id, isNext: true))
            } else {
                _ = try settleForwardSwipe(swipe, on: monitor)
                swipe.tick(displayId: monitor.displayId, timestamp: duration)
            }
            let flight = try XCTUnwrap(swipe.flights[monitor.id])
            XCTAssertEqual(flight.destination.id, destination.id)
            XCTAssertTrue(swipe.previews[monitor.id]?.isVisible == true)
            XCTAssertTrue(manager.setManagedFocus(token, in: destination.id))
            controller.hasStartedServices = true
            controller.surfaceReconciler.reconcileNow()
            let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? BorderLayerPanel }.first {
                !oldPanels.contains($0.windowNumber)
            })
            let root = try XCTUnwrap(panel.gradientStrokeLayer.superlayer)
            root.speed = .zero
            XCTAssertNil(root.animationKeys())

            swipe.didSubmitPlacement(flight)
            if keyboard {
                XCTAssertTrue(swipe.hasPresentation)
                XCTAssertNil(root.animationKeys())
                swipe.finishHandoff(flight, confirmed: false)
                swipe.tick(displayId: monitor.displayId, timestamp: duration)
            }
            XCTAssertFalse(swipe.hasPresentation)
            XCTAssertEqual(controller.surfaceReconciler.appliedScene.border?.token, token)
            XCTAssertEqual(root.animationKeys()?.count, 1)
        }
    }

    func testKeyboardSwitchDuringSlideChainsFromTheDestination() throws {
        var mediaTime = 0.0
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { mediaTime })
        let duration = slideDuration(controller)
        let manager = controller.workspaceManager
        let third = try XCTUnwrap(manager.workspaceId(for: "3", createIfMissing: true))
        manager.assignWorkspaceToMonitor(third, monitorId: monitor.id)
        let second = try XCTUnwrap(manager.nextWorkspaceInOrder(on: monitor.id, from: source, wrapAround: false))
        XCTAssertTrue(swipe.animateSwitch(to: second.id, on: monitor.id, isNext: true))
        let first = try XCTUnwrap(swipe.flights[monitor.id])

        mediaTime = duration / 2
        swipe.tick(displayId: monitor.displayId, timestamp: mediaTime)
        let residual = try XCTUnwrap(first.residual(at: mediaTime))
        XCTAssertTrue(swipe.animateSwitch(to: third, on: monitor.id, isNext: true))

        let chained = try XCTUnwrap(swipe.flights[monitor.id])
        XCTAssertFalse(chained === first)
        XCTAssertTrue(try XCTUnwrap(first.handoffDeadline).isCancelled)
        XCTAssertFalse(try XCTUnwrap(chained.handoffDeadline).isCancelled)
        XCTAssertEqual(chained.preparation.source.id, second.id)
        XCTAssertEqual(chained.destination.id, third)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, third)
        XCTAssertEqual(chained.offset(destination: false).dy, residual.dy)

        swipe.didSubmitPlacement(chained)
        swipe.tick(displayId: monitor.displayId, timestamp: 2 * duration)
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testKeyboardSwitchDuringSlideReusesTheOverlayOnlyWhenTheCropMatches() throws {
        for changesCrop in [false, true] {
            let (controller, swipe, monitor, source) = try fixture()
            defer { swipe.cancelAll(reason: "test-complete") }
            let manager = controller.workspaceManager
            controller.settings.slideWorkspaceSwitches = true
            controller.settings.gaps.fullscreenUsesOuterGaps = true
            let thirdName = "3"
            let third = try XCTUnwrap(manager.workspaceId(for: thirdName, createIfMissing: true))
            manager.assignWorkspaceToMonitor(third, monitorId: monitor.id)
            let second = try XCTUnwrap(manager.nextWorkspaceInOrder(on: monitor.id, from: source, wrapAround: false))
            XCTAssertTrue(swipe.animateSwitch(to: second.id, on: monitor.id, isNext: true))
            let first = try XCTUnwrap(swipe.flights[monitor.id])
            let preview = swipe.previewSurface(controller, for: monitor.id)
            XCTAssertTrue(first.committing)
            XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, second.id)

            if changesCrop { controller.settings.gaps.outerGapTop = Double(Self.sourceFrame.minY) }
            let crop = controller.workspaceSwipeFrame(for: monitor, scale: controller.backingScaleFactor(for: monitor))
            XCTAssertEqual(first.preparation.frame != crop, changesCrop)
            XCTAssertTrue(swipe.flights[monitor.id] === first)
            XCTAssertTrue(preview.isVisible)
            XCTAssertTrue(controller.workspaceNavigationHandler.switchWorkspace(rawWorkspaceID: thirdName))
            XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, third)

            if changesCrop {
                XCTAssertNil(swipe.flights[monitor.id])
                XCTAssertFalse(preview.isVisible)
            } else {
                let chained = try XCTUnwrap(swipe.flights[monitor.id])
                XCTAssertEqual(chained.preparation.source.id, second.id)
                XCTAssertEqual(chained.destination.id, third)
                XCTAssertTrue(preview.isVisible)
            }
        }
    }

    func testKeyboardSwitchDoesNothingWithAnimationsOff() throws {
        let (controller, swipe, monitor, source) = try fixture()
        controller.motionPolicy.animationsEnabled = false
        let next = try XCTUnwrap(controller.workspaceManager.nextWorkspaceInOrder(
            on: monitor.id, from: source, wrapAround: true
        ))

        XCTAssertFalse(swipe.animateSwitch(to: next.id, on: monitor.id, isNext: true))

        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, source)
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testKeyboardSlideFollowsTheConfiguredAxis() throws {
        let (controller, swipe, monitor, source) = try fixture()
        let gestures = controller.settings.gestures
        gestures.workspaceSwipeAxis = .horizontal
        XCTAssertEqual(gestures.effectiveWorkspaceSwipeAxis, .vertical)
        let next = try XCTUnwrap(controller.workspaceManager.nextWorkspaceInOrder(
            on: monitor.id, from: source, wrapAround: true
        ))

        XCTAssertTrue(swipe.animateSwitch(to: next.id, on: monitor.id, isNext: true))

        XCTAssertEqual(swipe.flights[monitor.id]?.axis, .horizontal)
        swipe.cancelAll(reason: "test-complete")
    }

    func testSlideDirectionOverridesTheSwipeAxisForKeyboardSlidesOnly() throws {
        for (direction, horizontal) in [
            (WorkspaceSlideDirection.swipe, false), (.horizontal, true), (.vertical, false)
        ] {
            var mediaTime = 0.0
            let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { mediaTime })
            controller.settings.workspaceSlideDirection = direction
            let next = try XCTUnwrap(controller.workspaceManager.nextWorkspaceInOrder(
                on: monitor.id, from: source, wrapAround: true
            ))
            XCTAssertTrue(swipe.animateSwitch(to: next.id, on: monitor.id, isNext: true))
            mediaTime = slideDuration(controller) / 2
            swipe.tick(displayId: monitor.displayId, timestamp: mediaTime)

            let offset = try XCTUnwrap(swipe.flights[monitor.id]).offset(destination: true)

            if horizontal {
                XCTAssertGreaterThan(offset.dx, 0)
                XCTAssertEqual(offset.dy, 0)
            } else {
                XCTAssertEqual(offset.dx, 0)
                XCTAssertLessThan(offset.dy, 0)
            }
            XCTAssertEqual(controller.settings.gestures.effectiveWorkspaceSwipeAxis, .vertical)
            swipe.cancelAll(reason: "test-complete")
        }
    }

    func testShortcutDuringSettlingSwipeCountsFromTheSwipeOnlyWhileSlidesAreOn() throws {
        for slides in [false, true] {
            let (controller, swipe, monitor, source) = try fixture()
            let manager = controller.workspaceManager
            controller.settings.slideWorkspaceSwitches = slides
            let second = try XCTUnwrap(manager.nextWorkspaceInOrder(on: monitor.id, from: source, wrapAround: false))
            let third = try XCTUnwrap(manager.workspaceId(for: "3", createIfMissing: true))
            manager.assignWorkspaceToMonitor(third, monitorId: monitor.id)
            XCTAssertEqual(try settleForwardSwipe(swipe, on: monitor).destination.id, second.id)

            controller.workspaceNavigationHandler.switchWorkspaceRelative(isNext: true)

            XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, slides ? third : second.id)
            XCTAssertEqual(swipe.flights[monitor.id]?.isKeyboard ?? false, slides)
            swipe.cancelAll(reason: "test-complete")
        }
    }

    func testTurningSlidesOffMidSlideRemovesItAndKeepsTheSwipePreview() throws {
        var mediaTime = 0.0
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { mediaTime })
        controller.settings.gestures.workspaceSwipeEnabled = true
        controller.settings.slideWorkspaceSwitches = true
        let next = try XCTUnwrap(controller.workspaceManager.nextWorkspaceInOrder(
            on: monitor.id, from: source, wrapAround: true
        ))
        XCTAssertTrue(swipe.animateSwitch(to: next.id, on: monitor.id, isNext: true))
        let preview = swipe.previewSurface(controller, for: monitor.id)
        mediaTime = slideDuration(controller) / 2
        swipe.tick(displayId: monitor.displayId, timestamp: mediaTime)
        XCTAssertTrue(swipe.hasPresentation)

        controller.settings.slideWorkspaceSwitches = false

        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertTrue(swipe.previewSurface(controller, for: monitor.id) === preview)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, next.id)
    }

    func testWarmingWaitsForSwipesOrSlides() throws {
        let (controller, swipe, monitor, _) = try fixture()
        controller.hasStartedServices = true

        swipe.warmPreviews()
        XCTAssertNil(swipe.previews[monitor.id])

        controller.settings.slideWorkspaceSwitches = true
        swipe.warmPreviews()
        XCTAssertNotNil(swipe.previews[monitor.id])
    }

    func testSwipeOnAnotherMonitorRunsAlongsideTheSettlingSwitch() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, source, otherSource) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1

        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))
        XCTAssertTrue(manager.setInteractionMonitor(other.id))
        swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12)

        let second = try XCTUnwrap(swipe.flight)
        XCTAssertTrue(swipe.flights[monitor.id] === first)
        XCTAssertTrue(swipe.flights[other.id] === second)
        XCTAssertEqual(second.preparation.source.id, otherSource)
        XCTAssertEqual(second.carried, .zero)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, source)

        swipe.tick(displayId: monitor.displayId, timestamp: 3)

        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(first.phase, .waitingForPlacement)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, otherSource)
        XCTAssertNil(second.motion.target)

        XCTAssertTrue(swipe.update(cumulative: -260, timestamp: 1.2))
        mediaTime = 1.4
        XCTAssertTrue(swipe.release(timestamp: 1.4, allowFlick: true))
        swipe.tick(displayId: other.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, second.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.cancelAll(reason: "test-complete")
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testCancelledNewerSwipeTakesTheFocusTheBackgroundSwitchSkipped() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, otherSource) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))
        swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, monitor.id)

        swipe.update(cumulative: -30, timestamp: 1.5)
        mediaTime = 2
        XCTAssertTrue(swipe.release(timestamp: 2, allowFlick: true))
        XCTAssertEqual(swipe.flight?.motion.target, 0)
        swipe.tick(displayId: other.displayId, timestamp: 4)

        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, otherSource)
        XCTAssertNil(swipe.flights[other.id])
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.cancelAll(reason: "test-complete")
    }

    func testStatusItemScrollKeepsFocusWhenAnOlderSwipeCommitsOnAnotherDisplay() async throws {
        for overlapping in [false, true] {
            for focusedOnWheelDisplay in [false, true] {
                try await checkStatusItemFocus(overlapping: overlapping, focusedOnWheelDisplay: focusedOnWheelDisplay)
            }
        }
    }

    private func checkStatusItemFocus(overlapping: Bool, focusedOnWheelDisplay: Bool) async throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, source, otherSource) = try twoMonitorFixture { mediaTime }
        defer { swipe.cancelAll(reason: "test-complete") }
        let manager = controller.workspaceManager
        controller.setMoveMouseToFocusedWindow(true)
        let destination = try XCTUnwrap(manager.workspaceId(for: "4", createIfMissing: true))
        let prior = WindowToken(pid: 764_991, windowId: 764_992)
        let target = WindowToken(pid: 764_993, windowId: 764_994)
        let focused = focusedOnWheelDisplay ? otherSource : source
        _ = WindowAdmissionTestSupport.track(prior, in: focused, controller: controller)
        _ = WindowAdmissionTestSupport.track(target, in: destination, controller: controller)
        XCTAssertTrue(manager.confirmManagedFocus(prior, in: focused, activateWorkspaceOnMonitor: false))
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        if overlapping {
            _ = swipe.prepare(monitorId: other.id, timestamp: 1.1)
            XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))
        }

        XCTAssertTrue(controller.workspaceNavigationHandler.scrollStatusItem(by: 1, on: other.id))
        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, destination)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        XCTAssertEqual(manager.nativeManagedFocusToken, prior)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)

        XCTAssertEqual(manager.interactionMonitorId, other.id)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, target)
        XCTAssertFalse(controller.intentLedger.allowsMouseToFocusedWarp(for: target))
    }

    func testWheelReversingAnOverlappingSwipeKeepsPointerFocus() async throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, source, destination) = try twoMonitorFixture { mediaTime }
        defer { swipe.cancelAll(reason: "test-complete") }
        let manager = controller.workspaceManager
        controller.setMoveMouseToFocusedWindow(true)
        controller.settings.workspaces.configurations.append(
            WorkspaceConfiguration(name: "5", monitorAssignment: .specificDisplay(OutputId(from: other)))
        )
        manager.applySettings()
        let middle = try XCTUnwrap(manager.workspaceId(for: "4", createIfMissing: true))
        let next = try XCTUnwrap(manager.workspaceId(for: "5", createIfMissing: true))
        XCTAssertTrue(manager.setActiveWorkspace(middle, on: other.id))
        let prior = WindowToken(pid: 764_991, windowId: 764_992)
        let target = WindowToken(pid: 764_993, windowId: 764_994)
        _ = WindowAdmissionTestSupport.track(prior, in: middle, controller: controller)
        _ = WindowAdmissionTestSupport.track(target, in: destination, controller: controller)
        XCTAssertTrue(manager.confirmManagedFocus(prior, in: middle, activateWorkspaceOnMonitor: false))
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        _ = swipe.prepare(monitorId: other.id, timestamp: 1.1)
        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))
        XCTAssertEqual(swipe.flights[other.id]?.destination.id, next)

        XCTAssertTrue(controller.workspaceNavigationHandler.scrollStatusItem(by: -1, on: other.id))
        XCTAssertNil(swipe.flights[other.id])
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, source)
        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, destination)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, target)
        XCTAssertFalse(controller.intentLedger.allowsMouseToFocusedWarp(for: target))

        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, target)
        XCTAssertFalse(controller.intentLedger.allowsMouseToFocusedWarp(for: target))
    }

    func testKeyboardSwitchAfterStatusItemScrollRetainsKeyboardFocusDuringSettlement() async throws {
        for drainFirst in [false, true] {
            var mediaTime = 1.06
            let (controller, swipe, monitor, other, source, otherSource) = try twoMonitorFixture { mediaTime }
            defer { swipe.cancelAll(reason: "test-complete") }
            let manager = controller.workspaceManager
            controller.setMoveMouseToFocusedWindow(true)
            controller.settings.slideWorkspaceSwitches = false
            let destination = try XCTUnwrap(manager.workspaceId(for: "4", createIfMissing: true))
            let prior = WindowToken(pid: 764_991, windowId: 764_992)
            let wheel = WindowToken(pid: 764_993, windowId: 764_994)
            let keyboard = WindowToken(pid: 764_995, windowId: 764_996)
            _ = WindowAdmissionTestSupport.track(prior, in: source, controller: controller)
            _ = WindowAdmissionTestSupport.track(wheel, in: destination, controller: controller)
            _ = WindowAdmissionTestSupport.track(keyboard, in: otherSource, controller: controller)
            XCTAssertTrue(manager.confirmManagedFocus(prior, in: source, activateWorkspaceOnMonitor: false))
            let first = try settleForwardSwipe(swipe, on: monitor)
            mediaTime = 1.1
            let navigation = controller.workspaceNavigationHandler
            XCTAssertTrue(navigation.scrollStatusItem(by: 1, on: other.id))
            XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, destination)
            XCTAssertEqual(navigation.switchWorkspaceSlotResult(1, autoBackAndForth: false, on: other.id), .executed)
            XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, otherSource)
            if drainFirst { await WindowAdmissionTestSupport.drainLayoutRefreshes(controller) }
            XCTAssertEqual(manager.nativeManagedFocusToken, prior)

            swipe.tick(displayId: monitor.displayId, timestamp: 3)
            XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
            XCTAssertEqual(manager.interactionMonitorId, other.id)
            XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, keyboard)
            XCTAssertTrue(controller.intentLedger.allowsMouseToFocusedWarp(for: keyboard), "drainFirst=\(drainFirst)")
        }
    }

    func testWheelRoundTripSupersedesTheUnfinishedSwipe() async throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { mediaTime })
        defer { swipe.cancelAll(reason: "test-complete") }
        let manager = controller.workspaceManager
        let prior = WindowToken(pid: 764_991, windowId: 764_992)
        _ = WindowAdmissionTestSupport.track(prior, in: source, controller: controller)
        XCTAssertTrue(manager.confirmManagedFocus(prior, in: source, activateWorkspaceOnMonitor: false))
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        let navigation = controller.workspaceNavigationHandler
        XCTAssertTrue(navigation.scrollStatusItem(by: 1, on: monitor.id))
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertNil(swipe.flights[monitor.id])
        XCTAssertTrue(navigation.scrollStatusItem(by: -1, on: monitor.id))
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, source)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, source)
        XCTAssertFalse(controller.intentLedger.allowsMouseToFocusedWarp(for: prior))
    }

    func testBackgroundSwipeCannotReclaimFocusFromANewerRequestOnAThirdDisplay() async throws {
        try await checkBackgroundSwipeFocus(.pending)
    }

    func testBackgroundSwipeCannotReclaimFocusFromAReissuedRequestOnAThirdDisplay() async throws {
        try await checkBackgroundSwipeFocus(.reissued)
    }

    func testBackgroundSwipeRecoversHiddenFocusAfterANewerRequestIsCancelled() async throws {
        try await checkBackgroundSwipeFocus(.cancelled)
    }

    func testBackgroundSwipeKeepsConfirmedFocusOnAThirdDisplay() async throws {
        try await checkBackgroundSwipeFocus(.confirmed)
        try await checkBackgroundSwipeFocus(.confirmedAfterCommit)
    }

    func testBackgroundSwipeRecoversHiddenFocusIfThePendingRequestFailsAfterCommit() async throws {
        try await checkBackgroundSwipeFocus(.cancelledAfterCommit)
    }

    func testBackgroundSwipeRecoversHiddenFocusWhenRulesMoveThePendingTarget() async throws {
        try await checkBackgroundSwipeFocus(.ruleMove)
    }

    func testBackgroundSwipeDiscardsRecoveryWhenTheUserMovesOnBeforeCancellation() async throws {
        for change in [ThirdDisplayRequest.sourceVisible, .destinationReplaced, .newGesture] {
            try await checkBackgroundSwipeFocus(change)
        }
    }

    private enum ThirdDisplayRequest {
        case pending, reissued, cancelled, confirmed, cancelledAfterCommit, confirmedAfterCommit
        case sourceVisible, destinationReplaced, newGesture, ruleMove
    }

    private func checkBackgroundSwipeFocus(_ request: ThirdDisplayRequest) async throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, source, otherSource) = try twoMonitorFixture { mediaTime }
        defer { swipe.cancelAll(reason: "test-complete") }
        let manager = controller.workspaceManager
        let third = makeMonitor(3, x: 3200, y: 0)
        controller.settings.workspaces.configurations.append(
            WorkspaceConfiguration(name: "5", monitorAssignment: .specificDisplay(OutputId(from: third)))
        )
        if request == .ruleMove {
            controller.settings.workspaces.configurations.append(
                WorkspaceConfiguration(name: "6", monitorAssignment: .specificDisplay(OutputId(from: third)))
            )
        }
        manager.applyMonitorConfigurationChange([monitor, other, third])
        manager.applySettings()
        let last = try XCTUnwrap(manager.workspaceId(for: "5", createIfMissing: true))
        let destination = try XCTUnwrap(manager.workspaceId(for: "4", createIfMissing: true))
        _ = manager.setActiveWorkspace(last, on: third.id)
        _ = manager.setActiveWorkspace(otherSource, on: other.id)
        _ = manager.setActiveWorkspace(source, on: monitor.id)
        let prior = WindowToken(pid: 764_991, windowId: 764_992)
        let target = WindowToken(pid: 764_993, windowId: 764_994)
        let newer = WindowToken(pid: 764_995, windowId: 764_996)
        _ = WindowAdmissionTestSupport.track(prior, in: source, controller: controller)
        _ = WindowAdmissionTestSupport.track(target, in: destination, controller: controller)
        _ = WindowAdmissionTestSupport.track(newer, in: last, controller: controller)
        XCTAssertTrue(manager.confirmManagedFocus(prior, in: source, activateWorkspaceOnMonitor: false))
        let first = try settleForwardSwipe(swipe, on: monitor)
        if request == .reissued { XCTAssertNotNil(controller.focusWindow(newer)) }
        let pending = controller.intentLedger.activeManagedRequest?.requestId
        mediaTime = 1.1
        XCTAssertTrue(controller.workspaceNavigationHandler.scrollStatusItem(by: 1, on: other.id))
        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, destination)
        _ = manager.setInteractionMonitor(third.id)
        let generation = controller.intentLedger.focusIssuanceGeneration
        let issued = try XCTUnwrap(controller.focusWindow(newer))
        if request == .reissued { XCTAssertEqual(issued.requestId, pending) }
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, newer)
        func confirmThirdDisplay() {
            XCTAssertTrue(manager.confirmManagedFocus(
                newer, in: last, activateWorkspaceOnMonitor: false, requestId: issued.requestId
            ))
            XCTAssertNotNil(controller.intentLedger.confirmManagedRequest(token: newer, source: .focusedWindowChanged))
        }
        if request == .cancelled {
            XCTAssertNotNil(controller.cancelManagedFocusRequest(issued))
            XCTAssertNil(controller.intentLedger.activeManagedRequest)
        } else if request == .confirmed {
            confirmThirdDisplay()
        }
        XCTAssertEqual(manager.nativeManagedFocusToken, request == .confirmed ? newer : prior)
        XCTAssertEqual(controller.intentLedger.allowsFocusRecovery(since: generation), request == .cancelled)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        if request != .cancelled { XCTAssertEqual(manager.interactionMonitorId, third.id) }
        switch request {
        case .pending,
             .reissued:
            XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, newer)
            return
        case .confirmed,
             .confirmedAfterCommit:
            if request == .confirmedAfterCommit {
                confirmThirdDisplay()
                await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
            }
            XCTAssertNil(swipe.deferredFocus)
            XCTAssertEqual(manager.interactionMonitorId, third.id)
            XCTAssertNil(controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(manager.nativeManagedFocusToken, newer)
            return
        case .sourceVisible,
             .destinationReplaced,
             .newGesture:
            if request == .sourceVisible {
                XCTAssertTrue(manager.setActiveWorkspace(source, on: monitor.id, updateInteractionMonitor: false))
            } else if request == .destinationReplaced {
                XCTAssertTrue(manager.setActiveWorkspace(otherSource, on: other.id, updateInteractionMonitor: false))
            } else {
                swipe.noteSwitchWithoutPresentation(on: other.id)
            }
            XCTAssertNotNil(controller.cancelManagedFocusRequest(issued))
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
            XCTAssertEqual(manager.interactionMonitorId, third.id)
            XCTAssertNil(controller.intentLedger.activeManagedRequest)
            return
        case .ruleMove:
            let moved = try XCTUnwrap(manager.workspaceId(for: "6", createIfMissing: true))
            let evaluation = titleReevaluation(
                for: newer, oldMetadata: titleMetadata(in: last, title: Self.oldTitle), workspaceName: "6"
            )
            controller.windowDispositionEvaluationForTests = { $0 == newer ? evaluation : nil }
            controller.axEventHandler.windowInfoBatchProvider = { _ in [:] }
            let outcome = await controller.reevaluateWindowRules(for: [.window(newer)], context: .explicitRuleApply)
            XCTAssertTrue(outcome.evaluatedAnyWindow)
            XCTAssertTrue(outcome.relayoutNeeded)
            XCTAssertEqual(manager.workspace(for: newer), moved)
            XCTAssertNil(controller.intentLedger.activeManagedRequest(requestId: issued.requestId))
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        case .cancelledAfterCommit:
            XCTAssertEqual(manager.nativeManagedFocusToken, prior)
            XCTAssertNotNil(controller.cancelManagedFocusRequest(issued))
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        case .cancelled:
            break
        }
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, target)
        XCTAssertFalse(controller.intentLedger.allowsMouseToFocusedWarp(for: target))
    }

    func testInstantSwitchOnAnotherDisplayKeepsFocusFromTheSettlingSwitch() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, otherSource) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1

        controller.workspaceNavigationHandler.switchWorkspaceBySwipe(isNext: true, monitorId: other.id)

        XCTAssertNotEqual(manager.activeWorkspace(on: other.id)?.id, otherSource)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.cancelAll(reason: "test-complete")
    }

    func testSettlingSwitchStillTakesFocusWhenNothingNewerSwitched() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, _) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertTrue(manager.setInteractionMonitor(other.id))

        swipe.tick(displayId: monitor.displayId, timestamp: 3)

        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, monitor.id)
        swipe.cancelAll(reason: "test-complete")
    }

    func testNewerSwipeCancellingBeforeTheOlderCommitTakesFocus() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, otherSource) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))
        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))
        swipe.update(cumulative: -30, timestamp: 1.5)
        mediaTime = 2
        XCTAssertTrue(swipe.release(timestamp: 2, allowFlick: true))
        XCTAssertEqual(swipe.flight?.motion.target, 0)

        swipe.tick(displayId: other.displayId, timestamp: 4)

        XCTAssertNil(swipe.flights[other.id])
        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, otherSource)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        XCTAssertTrue(swipe.flights[monitor.id] === first)
        swipe.tick(displayId: monitor.displayId, timestamp: 4)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.cancelAll(reason: "test-complete")
    }

    func testDisconnectedDisplayReleasesItsOverlay() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, _) = try twoMonitorFixture { mediaTime }
        _ = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))
        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))
        XCTAssertNotNil(swipe.previews[other.id])

        swipe.cancelFlights(onDisplay: other.displayId, reason: "display-disconnected")

        XCTAssertNil(swipe.flights[other.id])
        XCTAssertNil(swipe.previews[other.id])
        XCTAssertNotNil(swipe.flights[monitor.id])
        XCTAssertNotNil(swipe.previews[monitor.id])
        withExtendedLifetime(controller) { swipe.cancelAll(reason: "test-complete") }
    }

    func testOtherGestureOnAnotherDisplayKeepsFocusFromTheSettlingSwitch() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, _) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))

        swipe.otherGestureRecognized(on: other.id)
        XCTAssertTrue(manager.setInteractionMonitor(other.id))

        XCTAssertTrue(swipe.flights[monitor.id] === first)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.cancelAll(reason: "test-complete")
    }

    func testOtherGestureLeavingFocusOnTheHiddenWorkspaceMovesFocusToItsDisplay() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, source, _) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let token = WindowToken(pid: 985_001, windowId: 985_002)
        _ = WindowAdmissionTestSupport.track(token, in: source, controller: controller)
        XCTAssertTrue(manager.confirmManagedFocus(token, in: source, activateWorkspaceOnMonitor: false))
        XCTAssertEqual(manager.nativeManagedFocusToken, token)
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))

        swipe.otherGestureRecognized(on: other.id)

        XCTAssertEqual(manager.interactionMonitorId, monitor.id)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.cancelAll(reason: "test-complete")
    }

    func testZeroProgressReleaseOnAnotherDisplayTakesFocusBeforeTheOlderCommit() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, otherSource) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))
        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        XCTAssertTrue(swipe.release(timestamp: 1.12, allowFlick: true))
        XCTAssertEqual(swipe.flight?.motion.target, 0)
        swipe.tick(displayId: other.displayId, timestamp: 1.1)

        XCTAssertNil(swipe.flights[other.id])
        XCTAssertEqual(manager.activeWorkspace(on: other.id)?.id, otherSource)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        XCTAssertTrue(swipe.flights[monitor.id] === first)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, other.id)
        swipe.cancelAll(reason: "test-complete")
    }

    func testChainTowardUncapturedWindowsCommitsAndFallsBackToAnInstantSwitch() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, ids) = try chainFallbackFixture(targetLayout: .dwindle) { mediaTime }
        let first = try settleForwardSwipe(swipe, on: monitor)
        XCTAssertEqual(first.destination.id, ids["2"])
        let chained = try XCTUnwrap(swipe.makePreparation(monitorId: monitor.id, chainedSource: first.destination))
        XCTAssertEqual(chained.next?.id, ids["3"])
        XCTAssertFalse(try XCTUnwrap(chained.next).items.isEmpty)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))

        XCTAssertFalse(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        assertChainFellBack(controller, swipe, monitor, from: first, to: try XCTUnwrap(ids["3"]))
    }

    func testChainTowardAWorkspaceThatCannotBeBuiltCommitsAndFallsBack() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, ids) = try chainFallbackFixture(targetLayout: nil) { mediaTime }
        let manager = controller.workspaceManager
        let target = try XCTUnwrap(ids["3"])
        let token = try XCTUnwrap(manager.entries(in: target).first?.token)
        manager.setLayoutReason(.nativeFullscreen, for: token)
        let first = try settleForwardSwipe(swipe, on: monitor)
        XCTAssertNil(swipe.makePreparation(monitorId: monitor.id, chainedSource: first.destination)?.next)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))

        XCTAssertFalse(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        assertChainFellBack(controller, swipe, monitor, from: first, to: target)
    }

    private func assertChainFellBack(
        _ controller: WMController,
        _ swipe: WorkspaceSwipePresentation,
        _ monitor: Monitor,
        from first: WorkspaceSwipePresentation.Flight,
        to target: WorkspaceDescriptor.ID,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let manager = controller.workspaceManager
        XCTAssertNil(swipe.flight, file: file, line: line)
        XCTAssertNil(swipe.flights[monitor.id], file: file, line: line)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id, file: file, line: line)
        XCTAssertNotEqual(swipe.previews[monitor.id]?.isVisible, true, file: file, line: line)
        controller.workspaceNavigationHandler.switchWorkspaceBySwipe(isNext: true, monitorId: monitor.id)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, target, file: file, line: line)
    }

    private func chainFallbackFixture(
        targetLayout: LayoutType?,
        mediaTimeProvider: @escaping () -> TimeInterval
    ) throws -> (WMController, WorkspaceSwipePresentation, Monitor, [String: WorkspaceDescriptor.ID]) {
        let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: mediaTimeProvider)
        let manager = controller.workspaceManager
        let dwindle = DwindleLayoutEngine()
        dwindle.animationClock = controller.animationClock
        controller.dwindleEngine = dwindle
        controller.settings.workspaces.configurations = [
            WorkspaceConfiguration(name: "1"),
            WorkspaceConfiguration(name: "2"),
            targetLayout.map { WorkspaceConfiguration(name: "3", layoutType: $0) } ?? WorkspaceConfiguration(name: "3")
        ]
        manager.applySettings()
        var ids: [String: WorkspaceDescriptor.ID] = [:]
        for name in ["1", "2", "3"] {
            ids[name] = try XCTUnwrap(manager.workspaceId(for: name, createIfMissing: true))
        }
        let token = WindowToken(pid: 986_001, windowId: 986_002)
        let target = try XCTUnwrap(ids["3"])
        _ = WindowAdmissionTestSupport.track(token, in: target, controller: controller)
        if targetLayout == .dwindle {
            _ = dwindle.addWindow(token: token, to: target, activeWindowFrame: nil)
        }
        XCTAssertTrue(manager.setActiveWorkspace(try XCTUnwrap(ids["1"]), on: monitor.id))
        return (controller, swipe, monitor, ids)
    }

    func testCancellingEverySwipeLeavesFocusAlone() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, _) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        _ = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))
        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))
        XCTAssertEqual(manager.interactionMonitorId, monitor.id)

        swipe.cancelAll(reason: "overview")

        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertEqual(manager.interactionMonitorId, monitor.id)
    }

    func testDisconnectingTheNewestSwipesDisplayLeavesFocusWithTheSurvivingSwitch() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, other, _, _) = try twoMonitorFixture { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: other.id, timestamp: 1.1))
        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        swipe.cancelFlights(onDisplay: other.displayId, reason: "display-disconnected")

        XCTAssertNil(swipe.flights[other.id])
        XCTAssertEqual(manager.interactionMonitorId, monitor.id)
        XCTAssertTrue(manager.setInteractionMonitor(other.id))
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, first.destination.id)
        XCTAssertEqual(manager.interactionMonitorId, monitor.id)
        swipe.cancelAll(reason: "test-complete")
    }

    private func settleForwardSwipe(
        _ swipe: WorkspaceSwipePresentation, on monitor: Monitor
    ) throws -> WorkspaceSwipePresentation.Flight {
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.01)
        swipe.update(cumulative: -80, timestamp: 1.05)
        swipe.release(timestamp: 1.06, allowFlick: true)
        let flight = try XCTUnwrap(swipe.flight)
        XCTAssertEqual(flight.motion.target, 1)
        return flight
    }

    private func twoMonitorFixture(
        mediaTimeProvider: @escaping () -> TimeInterval
    ) throws -> (
        WMController, WorkspaceSwipePresentation, Monitor, Monitor, WorkspaceDescriptor.ID, WorkspaceDescriptor.ID
    ) {
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: mediaTimeProvider)
        let manager = controller.workspaceManager
        let other = makeMonitor(2, x: 1600, y: 0)
        controller.settings.workspaces.configurations = ["1", "2", "3", "4"].map {
            WorkspaceConfiguration(
                name: $0,
                monitorAssignment: .specificDisplay(OutputId(from: Int($0)! <= 2 ? monitor : other))
            )
        }
        manager.applyMonitorConfigurationChange([monitor, other])
        manager.applySettings()
        let otherSource = try XCTUnwrap(manager.workspaceId(named: "3"))
        XCTAssertTrue(manager.setActiveWorkspace(otherSource, on: other.id))
        XCTAssertTrue(manager.setActiveWorkspace(source, on: monitor.id))
        return (controller, swipe, monitor, other, source, otherSource)
    }

    func testRefusedChainDetachesTheGestureAndLetsTheFirstSwitchFinish() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: { mediaTime })
        let manager = controller.workspaceManager
        controller.settings.workspaces.configurations = ["1", "2"].map { WorkspaceConfiguration(name: $0) }
        controller.settings.workspaceBar.hideEmptyWorkspaces = true
        manager.applySettings()
        let empty = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        let occupied = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        _ = WindowAdmissionTestSupport.track(
            WindowToken(pid: 983_001, windowId: 983_002), in: occupied, controller: controller
        )
        XCTAssertTrue(manager.setActiveWorkspace(empty, on: monitor.id))
        let first = try settleForwardSwipe(swipe, on: monitor)
        XCTAssertEqual(first.destination.id, occupied)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))

        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        XCTAssertNil(swipe.flight)
        XCTAssertFalse(swipe.release(timestamp: 1.15, allowFlick: true))
        XCTAssertTrue(swipe.flights[monitor.id] === first)
        XCTAssertEqual(first.motion.target, 1)
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, occupied)
        XCTAssertEqual(first.phase, .waitingForPlacement)
        swipe.cancelAll(reason: "test-complete")
    }

    func testChainPastANoneEdgeDetachesAndKeepsTheFirstSwitch() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, ids) = try edgeFixture(.none, active: "1") { mediaTime }
        let first = try settleForwardSwipe(swipe, on: monitor)
        XCTAssertEqual(first.destination.id, ids["2"])
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))

        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        XCTAssertNil(swipe.flight)
        XCTAssertFalse(swipe.release(timestamp: 1.15, allowFlick: true))
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: monitor.id)?.id, ids["2"])
        swipe.cancelAll(reason: "test-complete")
    }

    func testChainFromOnePastsCreatedWorkspaceDetachesAndKeepsTheFirstSwitch() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, _) = try edgeFixture(.onePast, active: "2") { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        let created = try XCTUnwrap(manager.workspaceId(named: "3"))
        XCTAssertEqual(first.destination.id, created)
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))

        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        XCTAssertNil(swipe.flight)
        XCTAssertNil(manager.workspaceId(named: "4"))
        XCTAssertFalse(swipe.release(timestamp: 1.15, allowFlick: true))
        swipe.tick(displayId: monitor.displayId, timestamp: 3)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, created)
        swipe.cancelAll(reason: "test-complete")
    }

    func testChainIntoOnePastsCreatedWorkspaceAnimatesFromTheLastOccupied() throws {
        var mediaTime = 1.06
        let (controller, swipe, monitor, ids) = try edgeFixture(.onePast, active: "1") { mediaTime }
        let manager = controller.workspaceManager
        let first = try settleForwardSwipe(swipe, on: monitor)
        XCTAssertEqual(first.destination.id, ids["2"])
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))

        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        let second = try XCTUnwrap(swipe.flight)
        let created = try XCTUnwrap(manager.workspaceId(named: "3"))
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, ids["2"])
        XCTAssertEqual(second.preparation.source.id, ids["2"])
        XCTAssertEqual(second.destination.id, created)
        swipe.cancelAll(reason: "test-complete")
    }

    private func edgeFixture(
        _ behavior: WorkspaceSwipeEdgeBehavior,
        active: String,
        mediaTimeProvider: @escaping () -> TimeInterval
    ) throws -> (WMController, WorkspaceSwipePresentation, Monitor, [String: WorkspaceDescriptor.ID]) {
        let (controller, swipe, monitor, _) = try fixture(mediaTimeProvider: mediaTimeProvider)
        let manager = controller.workspaceManager
        controller.settings.workspaces.configurations = ["1", "2"].map { WorkspaceConfiguration(name: $0) }
        controller.settings.gestures.workspaceSwipeEdgeBehavior = behavior
        manager.applySettings()
        var ids: [String: WorkspaceDescriptor.ID] = [:]
        for (index, name) in ["1", "2"].enumerated() {
            let id = try XCTUnwrap(manager.workspaceId(for: name, createIfMissing: true))
            ids[name] = id
            _ = WindowAdmissionTestSupport.track(
                WindowToken(pid: 984_001, windowId: 984_100 + index), in: id, controller: controller
            )
        }
        XCTAssertTrue(manager.setActiveWorkspace(try XCTUnwrap(ids[active]), on: monitor.id))
        return (controller, swipe, monitor, ids)
    }

    func testChainKeepsTheOverlayAndWallpaperWithoutRecapturing() throws {
        var captures = 0
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: try makeBackdrop { captures += 1 },
            hasCaptureAccess: { true }, captureDisplay: { _, _ in nil }
        )
        let overlayCloses = OverlayCloseCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: nil
        ) { note in
            if let window = note.object as? NSWindow,
               String(describing: type(of: window)).contains("WorkspaceSwipePreviewPanel")
            {
                overlayCloses.increment()
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        var mediaTime = 1.06
        let (controller, swipe, monitor, _) = try fixture(previewSurface: preview, mediaTimeProvider: { mediaTime })
        let third = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "3", createIfMissing: true))
        controller.workspaceManager.assignWorkspaceToMonitor(third, monitorId: monitor.id)
        _ = try settleForwardSwipe(swipe, on: monitor)
        XCTAssertTrue(preview.isVisible)
        let capturesBeforeChain = captures
        mediaTime = 1.1
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1.1))

        XCTAssertTrue(swipe.begin(axis: .horizontal, cumulative: -20, timestamp: 1.12))

        XCTAssertNotNil(swipe.flight)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(captures, capturesBeforeChain, "chaining re-captured the wallpaper on the main thread")
        XCTAssertEqual(overlayCloses.value, 0, "chaining closed the overlay window and opened a new one")
        swipe.cancelAll(reason: "test-complete")
    }

    private func makeWallpaperImage() throws -> CGImage {
        let size = Self.monitorSize
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        return try XCTUnwrap(context.makeImage())
    }

    func testOverlayReplaceRefusesUncapturedWindowsAndKeepsItsWindow() async throws {
        let fixture = try previewFixture()
        let preview = fixture.preview
        let monitor = fixture.monitor
        let item = fixture.sourceItem
        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))

        XCTAssertFalse(preview.replace(source: [], destination: [item], monitor: monitor))

        XCTAssertTrue(preview.isVisible)
        preview.stop()
        try await cachePreviewThroughContact(fixture)
        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))

        XCTAssertTrue(preview.replace(source: [], destination: [item], monitor: monitor))

        XCTAssertTrue(preview.isVisible)
    }

    func testOverlayPrefetchKeepsLiveCapturesWhileFetchingUpcomingWindows() async throws {
        let fixture = try previewFixture()
        let preview = fixture.preview
        let monitor = fixture.monitor
        let manager = fixture.controller.workspaceManager
        let neighbor = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        let upcomingToken = WindowToken(pid: 987_001, windowId: 987_002)
        _ = WindowAdmissionTestSupport.track(upcomingToken, in: neighbor, controller: fixture.controller)
        let upcomingHandle = try XCTUnwrap(manager.handle(for: upcomingToken))
        let shown = fixture.sourceItem
        let upcoming = WorkspaceSwipePreview.Item(handle: upcomingHandle, frame: shown.frame)
        try await cachePreviewThroughContact(fixture)
        XCTAssertTrue(preview.begin(source: [shown], destination: [], monitor: monitor))
        preview.prepare(source: [shown], destination: [], monitor: monitor)
        try await fixture.driver.waitForStarts(2)
        fixture.driver.completeAllStarts()
        let live = fixture.driver.streams[1]
        try await publishWorkspaceSwipeTestFrame(through: live, into: fixture.capture)
        XCTAssertFalse(preview.replace(source: [shown], destination: [upcoming], monitor: monitor))

        preview.prefetch(shown: [shown], upcoming: [upcoming], monitor: monitor)

        XCTAssertFalse(preview.isWarming)
        try await fixture.driver.waitForStarts(3)
        fixture.driver.completeAllStarts()
        let oneShot = fixture.driver.streams[2]
        XCTAssertEqual(oneShot.request.handle, upcomingHandle)
        try await publishWorkspaceSwipeTestFrame(through: oneShot, into: fixture.capture)
        try await fixture.driver.waitForStops(2)
        XCTAssertEqual(live.stopCount, 0)
        XCTAssertTrue(fixture.capture.isPresenting)
        XCTAssertNotNil(fixture.capture.preview(for: upcomingHandle))
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(preview.replace(source: [shown], destination: [upcoming], monitor: monitor))
        XCTAssertEqual(live.stopCount, 0)
    }

    func testPreviousWorkspaceWrapsAsOneVisualStep() throws {
        let (controller, swipe, monitor, source) = try fixture()
        let last = controller.workspaceManager.workspaces(on: monitor.id).last?.id
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: -20, timestamp: 1.01)
        let flight = try XCTUnwrap(swipe.flight)
        XCTAssertEqual(flight.destination.id, last)
        XCTAssertNotEqual(flight.destination.id, source)
        XCTAssertEqual(flight.offset(destination: true).dy, monitor.visibleFrame.height * 1.1)
        swipe.cancel(reason: "test-complete")
    }

    func testLayoutInvalidationRetiresPresentation() throws {
        let (controller, swipe, monitor, source) = try fixture()
        defer { withExtendedLifetime(controller) {} }
        _ = swipe.prepare(monitorId: monitor.id, timestamp: 1)
        swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        XCTAssertTrue(swipe.hasPresentation)
        swipe.handleInvalidation(workspaceId: source, domains: .layout)
        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertFalse(swipe.release(timestamp: 1.2, allowFlick: true))
        swipe.tick(displayId: monitor.displayId, timestamp: 4)
        XCTAssertFalse(swipe.hasPresentation)
    }

    func testTitleChangeKeepsPresentation() throws {
        let (controller, swipe, monitor, source) = try fixture()
        defer { swipe.cancel(reason: "test-complete") }
        let manager = controller.workspaceManager
        let token = Self.previewToken
        let oldMetadata = titleMetadata(in: source, title: Self.oldTitle)
        addTitleWindow(token, metadata: oldMetadata, to: manager)
        let flight = try beginTitleSwipe(swipe, on: monitor, controller: controller)
        XCTAssertTrue(swipe.hasPresentation)

        changeTitle(of: token, to: Self.newTitle, controller: controller)

        var expected = oldMetadata
        expected.title = Self.newTitle
        XCTAssertEqual(manager.managedReplacementMetadata(for: token), expected)
        XCTAssertTrue(swipe.flight === flight)
        XCTAssertEqual(flight.phase, .tracking)
        XCTAssertTrue(swipe.hasPresentation)
    }

    func testTitleOnlyRuleReevaluationKeepsPresentation() async throws {
        let (controller, swipe, monitor, source) = try fixture()
        defer { swipe.cancel(reason: "test-complete") }
        let manager = controller.workspaceManager
        let token = Self.previewToken
        let oldMetadata = titleMetadata(in: source, title: Self.oldTitle)
        addTitleWindow(token, metadata: oldMetadata, to: manager)
        let evaluation = titleReevaluation(for: token, oldMetadata: oldMetadata)
        controller.windowDispositionEvaluationForTests = { $0 == token ? evaluation : nil }
        controller.axEventHandler.windowInfoBatchProvider = { ids in
            XCTAssertEqual(ids, [UInt32(token.windowId)])
            return [:]
        }
        let flight = try beginTitleSwipe(swipe, on: monitor, controller: controller)

        let outcome = await controller.reevaluateWindowRules(for: [.window(token)])

        var expected = oldMetadata
        expected.title = Self.newTitle
        XCTAssertTrue(outcome.evaluatedAnyWindow)
        XCTAssertFalse(outcome.stale)
        XCTAssertFalse(outcome.relayoutNeeded)
        XCTAssertEqual(manager.managedReplacementMetadata(for: token), expected)
        XCTAssertEqual(manager.workspace(for: token), source)
        XCTAssertEqual(manager.windowMode(for: token), oldMetadata.mode)
        XCTAssertTrue(swipe.flight === flight)
        XCTAssertEqual(flight.phase, .tracking)
        XCTAssertTrue(swipe.hasPresentation)
    }

    func testTitleChangeThatRestoresFloatingPlacementRetiresPresentation() async throws {
        let restore = try titleRestoreCatalog()
        let fixture = try previewFixture(
            bootRestoreCatalog: restore.catalog,
            managedReplacementMetadata: titleMetadata(in: WorkspaceDescriptor.ID(), title: Self.oldTitle)
        )
        let manager = fixture.controller.workspaceManager
        let token = fixture.handle.token
        XCTAssertEqual(manager.windowMode(for: token), .tiling)
        XCTAssertNil(manager.floatingState(for: token))
        try await cachePreviewThroughContact(fixture)
        let flight = try beginTitleSwipe(fixture.swipe, on: fixture.monitor, controller: fixture.controller)
        XCTAssertEqual(flight.preparation.source.items.map(\.token), [token])

        changeTitle(of: token, to: Self.newTitle, controller: fixture.controller)

        XCTAssertEqual(manager.managedReplacementMetadata(for: token)?.title, Self.newTitle)
        XCTAssertEqual(manager.workspace(for: token), flight.preparation.source.id)
        XCTAssertEqual(manager.windowMode(for: token), .floating)
        XCTAssertEqual(manager.floatingState(for: token)?.lastFrame, restore.frame)
        XCTAssertNil(fixture.swipe.flight)
        XCTAssertFalse(fixture.swipe.hasPresentation)
    }

    func testTitleChangeThatRestoresIntoSwipeWorkspaceRetiresPresentation() throws {
        let restore = try titleRestoreCatalog()
        let (controller, swipe, monitor, source) = try fixture(bootRestoreCatalog: restore.catalog)
        defer { swipe.cancel(reason: "test-complete") }
        controller.settings.workspaceBar.hideEmptyWorkspaces = false
        let manager = controller.workspaceManager
        let other = try XCTUnwrap(manager.createDynamicWorkspace(named: "3", on: monitor.id))
        let token = Self.previewToken
        addTitleWindow(token, metadata: titleMetadata(in: other.id, title: Self.oldTitle), to: manager)
        XCTAssertEqual(manager.workspace(for: token), other.id)
        XCTAssertEqual(manager.windowMode(for: token), .tiling)
        XCTAssertNil(manager.floatingState(for: token))
        let flight = try beginTitleSwipe(swipe, on: monitor, controller: controller)
        XCTAssertEqual(flight.preparation.source.id, source)
        XCTAssertNotEqual(flight.preparation.source.id, other.id)
        XCTAssertNotEqual(flight.destination.id, other.id)

        changeTitle(of: token, to: Self.newTitle, controller: controller)

        XCTAssertEqual(manager.managedReplacementMetadata(for: token)?.title, Self.newTitle)
        XCTAssertEqual(manager.workspace(for: token), source)
        XCTAssertEqual(manager.windowMode(for: token), .floating)
        XCTAssertEqual(manager.floatingState(for: token)?.lastFrame, restore.frame)
        XCTAssertNil(swipe.flight)
        XCTAssertFalse(swipe.hasPresentation)
    }

    private func beginTitleSwipe(
        _ swipe: WorkspaceSwipePresentation, on monitor: Monitor, controller: WMController
    ) throws -> WorkspaceSwipePresentation.Flight {
        let timestamp = swipe.mediaTimeProvider()
        let displacement = Double(monitor.visibleFrame.height)
        let forward = controller.settings.gestures.invertDirection ? displacement : -displacement
        _ = swipe.prepare(monitorId: monitor.id, timestamp: timestamp)
        XCTAssertTrue(swipe.begin(axis: .vertical, cumulative: forward, timestamp: timestamp))
        let flight = try XCTUnwrap(swipe.flight)
        XCTAssertEqual(flight.phase, .tracking)
        XCTAssertFalse(flight.chained)
        return flight
    }

    private func titleMetadata(in workspaceId: WorkspaceDescriptor.ID, title: String) -> ManagedReplacementMetadata {
        ManagedReplacementMetadata(
            bundleId: "org.omniwm.fixture.swipe-title", workspaceId: workspaceId, mode: .tiling,
            role: kAXWindowRole as String, subrole: kAXStandardWindowSubrole as String, title: title
        )
    }

    private func addTitleWindow(
        _ token: WindowToken, metadata: ManagedReplacementMetadata, to manager: WorkspaceManager
    ) {
        manager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token), pid: token.pid, windowId: token.windowId,
            to: metadata.workspaceId, mode: metadata.mode, managedReplacementMetadata: metadata
        )
    }

    private func changeTitle(of token: WindowToken, to title: String, controller: WMController) {
        let windowId = UInt32(token.windowId)
        controller.axEventHandler.windowTitleProvider = { $0 == windowId ? title : nil }
        controller.axEventHandler.handleWindowTitleChanged(windowId: windowId, pid: token.pid)
    }

    private func titleReevaluation(
        for token: WindowToken, oldMetadata: ManagedReplacementMetadata, workspaceName: String? = nil
    ) -> WMController.WindowDecisionEvaluation {
        let facts = WindowRuleFacts(
            appName: nil,
            ax: AXWindowFacts(
                role: oldMetadata.role, subrole: oldMetadata.subrole, title: Self.newTitle,
                hasCloseButton: true, hasFullscreenButton: true, fullscreenButtonEnabled: true,
                hasZoomButton: true, hasMinimizeButton: true, appPolicy: .regular,
                bundleId: oldMetadata.bundleId, attributeFetchSucceeded: true
            ),
            sizeConstraints: .unconstrained,
            windowServer: nil
        )
        return WMController.WindowDecisionEvaluation(
            token: token, facts: facts,
            decision: WindowDecision(
                disposition: .managed, source: workspaceName == nil ? .heuristic : .userRule(UUID()),
                layoutDecisionKind: .fallbackLayout,
                workspaceName: workspaceName, ruleEffects: .none, admissionHints: .none, ruleProvenance: .none,
                heuristicReasons: [], deferredReason: nil
            ),
            appFullscreen: false, manualOverride: nil, admissionGeometry: nil
        )
    }

    private func titleRestoreCatalog() throws -> (catalog: PersistedWindowRestoreCatalog, frame: CGRect) {
        let metadata = titleMetadata(in: WorkspaceDescriptor.ID(), title: Self.newTitle)
        let original = WindowToken(pid: Self.previewToken.pid, windowId: Self.previewToken.windowId - 1)
        let key = try XCTUnwrap(PersistedWindowRestoreKey(metadata: metadata))
        let identity = try XCTUnwrap(PersistedWindowRestoreIdentity(token: original, metadata: metadata))
        let frame = Self.sourceFrame.offsetBy(dx: Self.sourceFrame.width / 2, dy: 0)
        let entry = PersistedWindowRestoreEntry(
            key: key, identity: identity,
            restoreIntent: PersistedRestoreIntent(
                workspaceName: Self.swipeSourceName, topologyProfile: TopologyProfile(sortedMonitors: []),
                preferredMonitor: nil, floatingFrame: frame, normalizedFloatingOrigin: nil,
                restoreToFloating: true, rescueEligible: true
            )
        )
        return (PersistedWindowRestoreCatalog(entries: [entry]), frame)
    }

    func testReduceMotionDoesNotPrepare() throws {
        let (controller, swipe, monitor, _) = try fixture()
        controller.motionPolicy.systemReducesMotion = true
        XCTAssertFalse(swipe.prepare(monitorId: monitor.id, timestamp: 1))
        XCTAssertNil(swipe.preparation)
    }

    func testFirstSnapshotAfterRecognitionStartsAtCurrentFingerTravel() async throws {
        let image = try makeWallpaperImage()
        let recognized = Double(TrackpadGestureIntent.recognitionThreshold)
        let moved = Double(TrackpadGestureIntent.workspaceSwipeTriggerUnits) / 2
        let continued = (moved + Double(TrackpadGestureIntent.workspaceSwipeTriggerUnits)) / 2
        for deferred in [false, true] {
            let fixture = try previewFixture(snapshot: image)
            let swipe = fixture.swipe
            XCTAssertFalse(swipe.prepare(monitorId: fixture.monitor.id, timestamp: 1, waitForDirection: deferred))
            XCTAssertEqual(fixture.preview.sourceSnapshotTask == nil, deferred)
            XCTAssertEqual(swipe.preparation == nil, deferred)
            let initial = fixture.preview.sourceSnapshotTask
            XCTAssertFalse(swipe.begin(axis: .vertical, cumulative: recognized, timestamp: 1.01))
            let capture = try XCTUnwrap(fixture.preview.sourceSnapshotTask)
            if let initial { XCTAssertEqual(initial, capture) }
            XCTAssertFalse(swipe.update(cumulative: moved, timestamp: 1.04))
            XCTAssertFalse(swipe.hasPresentation)
            swipe.handleInvalidation(workspaceId: nil, domains: .focus)
            swipe.handleInvalidation(workspaceId: WorkspaceDescriptor.ID(), domains: .layout)

            await capture.value

            let flight = try XCTUnwrap(swipe.flight)
            XCTAssertTrue(fixture.preview.presentedSourceSnapshot as AnyObject? === image)
            XCTAssertEqual(flight.progress, (moved - recognized) / WorkspaceSwipeMotion.travelUnits)
            XCTAssertTrue(swipe.update(cumulative: continued, timestamp: 1.06))
            XCTAssertEqual(flight.progress, (continued - recognized) / WorkspaceSwipeMotion.travelUnits)
            XCTAssertTrue(swipe.release(timestamp: 1.08, allowFlick: false))
        }
    }

    func testFastSharedGestureOnlyStartsItsLateSnapshotWhileStillHeld() async throws {
        let image = try makeWallpaperImage()
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        for cancelled in [false, true] {
            let fixture = try previewFixture(snapshot: image)
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let source = try XCTUnwrap(manager.activeWorkspaceOrFirst(on: fixture.monitor.id)?.id)
            let gestures = controller.settings.gestures
            gestures.scrollEnabled = true
            gestures.workspaceSwipeEnabled = true
            gestures.workspaceSwipeFingerCount = .three
            gestures.fingerCount = .three
            gestures.workspaceSwipeAxis = .vertical
            let fingers = gestures.workspaceSwipeFingerCount.rawValue
            let center = CGPoint(x: 0.5, y: 0.5)
            let samplesPerSecond: TimeInterval = 120
            let rounding = Double(units * units) * .ulpOfOne
            var timestamp: TimeInterval = 1
            func frame(_ phase: NSEvent.Phase, travel: CGFloat = 0) {
                let touch = MouseEventHandler.GestureTouchSample(
                    phase: .moved, normalizedPosition: CGPoint(x: center.x, y: center.y + travel / units)
                )
                controller.mouseEventHandler.receiveTapGestureEvent(.init(
                    location: fixture.monitor.frame.center, phaseRawValue: phase.rawValue, timestamp: timestamp,
                    touches: phase == .cancelled ? [] : Array(repeating: touch, count: fingers)
                ))
                timestamp += 1 / samplesPerSecond
            }

            frame(.began)
            XCTAssertNil(fixture.preview.sourceSnapshotTask)
            frame(.changed, travel: TrackpadGestureIntent.recognitionThreshold * 2)
            let capture = try XCTUnwrap(fixture.preview.sourceSnapshotTask)
            frame(.changed, travel: TrackpadGestureIntent.workspaceSwipeTriggerUnits / 2)
            XCTAssertEqual(fixture.preview.sourceSnapshotTask, capture)
            XCTAssertFalse(fixture.swipe.hasPresentation)
            if cancelled { frame(.cancelled) }
            await capture.value
            XCTAssertEqual(fixture.swipe.hasPresentation, !cancelled)
            XCTAssertEqual(manager.activeWorkspaceOrFirst(on: fixture.monitor.id)?.id, source)
            if !cancelled {
                XCTAssertTrue(fixture.preview.presentedSourceSnapshot as AnyObject? === image)
                let recognized = TrackpadGestureIntent.recognitionThreshold * 2
                let taken = TrackpadGestureIntent.workspaceSwipeTriggerUnits * 5 / 8
                let followed = TrackpadGestureIntent.workspaceSwipeTriggerUnits * 3 / 4
                let releaseTracker = controller.mouseEventHandler.state.workspaceSwipeTracker
                frame(.changed, travel: taken)
                XCTAssertEqual(releaseTracker.position, Double(taken), accuracy: rounding)
                frame(.changed, travel: followed)
                XCTAssertEqual(releaseTracker.position, Double(taken), accuracy: rounding)
                XCTAssertEqual(
                    try XCTUnwrap(fixture.swipe.flight).progress,
                    Double(followed - recognized) / WorkspaceSwipeMotion.travelUnits,
                    accuracy: rounding
                )
                frame(.cancelled)
            }
        }
    }

    func testLateSnapshotCannotPresentAnEmptyDestinationAfterWindowAdmission() async throws {
        let recognized = Double(TrackpadGestureIntent.recognitionThreshold)
        let moved = Double(TrackpadGestureIntent.workspaceSwipeTriggerUnits) / 2
        let fixture = try previewFixture(snapshot: makeWallpaperImage())
        let swipe = fixture.swipe
        XCTAssertFalse(swipe.prepare(monitorId: fixture.monitor.id, timestamp: 1))
        let capture = try XCTUnwrap(fixture.preview.sourceSnapshotTask)
        XCTAssertFalse(swipe.begin(axis: .vertical, cumulative: recognized, timestamp: 1.01))
        let destination = try XCTUnwrap(swipe.pendingFlight?.destination)
        XCTAssertTrue(destination.items.isEmpty)

        let manager = fixture.controller.workspaceManager
        let token = WindowToken(pid: Self.previewToken.pid, windowId: Self.previewToken.windowId + 1)
        manager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token), pid: token.pid, windowId: token.windowId, to: destination.id
        )
        XCTAssertEqual(manager.workspace(for: token), destination.id)
        await capture.value

        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertFalse(swipe.update(cumulative: moved, timestamp: 1.04))
    }

    func testUncachedSwipeStartsWhenTheFirstWindowFrameArrives() async throws {
        let recognized = Double(TrackpadGestureIntent.recognitionThreshold)
        let moved = Double(TrackpadGestureIntent.workspaceSwipeTriggerUnits) / 2
        let fixture = try previewFixture()
        let swipe = fixture.swipe
        XCTAssertFalse(swipe.prepare(monitorId: fixture.monitor.id, timestamp: 1))
        XCTAssertFalse(swipe.begin(axis: .vertical, cumulative: recognized, timestamp: 1.01))
        try await requireContactWarmup(fixture)
        try await fixture.driver.waitForStarts(1)
        fixture.driver.completeAllStarts()
        XCTAssertFalse(swipe.hasPresentation)

        try await publishWorkspaceSwipeTestFrame(through: fixture.driver.streams[0], into: fixture.capture)

        try await fixture.driver.waitForStarts(2)
        XCTAssertTrue(swipe.hasPresentation)
        XCTAssertTrue(swipe.update(cumulative: moved, timestamp: 1.04))
    }

    func testLateSnapshotCannotRestartAReleasedOrDiscreteSwipe() async throws {
        let recognized = Double(TrackpadGestureIntent.recognitionThreshold)
        let moved = Double(TrackpadGestureIntent.workspaceSwipeTriggerUnits) / 2
        let image = try makeWallpaperImage()
        for released in [true, false] {
            let fixture = try previewFixture(snapshot: image)
            let swipe = fixture.swipe
            XCTAssertFalse(swipe.prepare(monitorId: fixture.monitor.id, timestamp: 1))
            let capture = try XCTUnwrap(fixture.preview.sourceSnapshotTask)
            XCTAssertFalse(swipe.begin(axis: .vertical, cumulative: recognized, timestamp: 1.01))
            if released {
                XCTAssertFalse(swipe.release(timestamp: 1.02, allowFlick: true))
            } else {
                swipe.noteSwitchWithoutPresentation(on: fixture.monitor.id)
            }
            await capture.value
            XCTAssertFalse(swipe.hasPresentation)
            XCTAssertFalse(swipe.update(cumulative: moved, timestamp: 1.04))
        }
    }

    func testContactCapturesOnlyMissingPreviewsUntilTheirFirstFrame() async throws {
        let fixture = try previewFixture()

        XCTAssertFalse(fixture.swipe.prepare(monitorId: fixture.monitor.id, timestamp: 1))

        XCTAssertNotNil(fixture.swipe.preparation)
        try await requireContactWarmup(fixture)
        try await fixture.driver.waitForStarts(1)
        fixture.driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: fixture.driver.streams[0], into: fixture.capture)
        try await fixture.driver.waitForStops(1)
        XCTAssertFalse(fixture.preview.isWarming)
        XCTAssertNotNil(fixture.capture.preview(for: fixture.handle))
        XCTAssertEqual(fixture.driver.streams.count, 1)
        fixture.swipe.stopPreparing()
    }

    func testSingleFingerReleaseDoesNotStartOrRestartWorkspacePreviewCapture() async throws {
        let fixture = try previewFixture()
        let controller = fixture.controller
        controller.settings.gestures.workspaceSwipeEnabled = true
        controller.hasStartedServices = true
        let location = fixture.monitor.frame.center
        let touch = MouseEventHandler.GestureTouchSample(phase: .began, normalizedPosition: CGPoint(x: 0.5, y: 0.5))

        func tap(began: TimeInterval, ended: TimeInterval) {
            controller.mouseEventHandler.receiveTapGestureEvent(.init(
                location: location, phaseRawValue: NSEvent.Phase.began.rawValue, timestamp: began, touches: [touch]
            ))
            controller.mouseEventHandler.receiveTapGestureEvent(.init(
                location: location, phaseRawValue: NSEvent.Phase.ended.rawValue, timestamp: ended, touches: []
            ))
        }

        tap(began: 1, ended: 1.2)
        XCTAssertFalse(fixture.capture.hasPendingFirstFrames)

        fixture.swipe.warmPreviews()
        try await fixture.driver.waitForStarts(1)
        let stream = fixture.driver.streams[0]
        tap(began: 2, ended: 2.2)
        stream.completeStart()
        try await publishWorkspaceSwipeTestFrame(through: stream, into: fixture.capture)
        try await fixture.driver.waitForStops(1)

        XCTAssertEqual(fixture.driver.streams.count, 1)
        XCTAssertNotNil(fixture.capture.preview(for: fixture.handle))
    }

    func testContactWithCachedPreviewsStartsNoWindowCapture() async throws {
        let fixture = try previewFixture()
        try await cachePreviewThroughContact(fixture)

        XCTAssertFalse(fixture.swipe.prepare(monitorId: fixture.monitor.id, timestamp: 2))
        await fixture.preview.sourceSnapshotTask?.value

        XCTAssertFalse(fixture.preview.isWarming)
        XCTAssertNotNil(fixture.swipe.preparation)
        XCTAssertEqual(fixture.driver.streams.count, 1)
        fixture.swipe.stopPreparing()
    }

    func testRecognitionStartsLiveSourceStreamOnlyAfterDisplayCaptureFails() async throws {
        let fixture = try previewFixture()
        try await cachePreviewThroughContact(fixture)
        XCTAssertFalse(fixture.swipe.prepare(monitorId: fixture.monitor.id, timestamp: 2))
        XCTAssertEqual(fixture.driver.streams.count, 1)

        fixture.swipe.begin(axis: .vertical, cumulative: 20, timestamp: 2.01)

        XCTAssertTrue(fixture.swipe.hasPresentation)
        let combined = try XCTUnwrap(fixture.preview.sourceSnapshotTask)
        XCTAssertFalse(fixture.capture.hasPendingFirstFrames)
        await combined.value
        _ = try XCTUnwrap(
            fixture.capture.hasPendingFirstFrames ? fixture.capture : nil,
            "Recognition must start continuous capture for the swipe"
        )
        try await fixture.driver.waitForStarts(2)
        XCTAssertFalse(fixture.preview.isWarming)
        let stream = fixture.driver.streams[1]
        XCTAssertTrue(stream.request.handle === fixture.handle)
        fixture.driver.completeAllStarts()
        for _ in 0 ..< 2 {
            let frame = try await publishWorkspaceSwipeTestFrame(through: stream, into: fixture.capture)
            XCTAssertTrue(fixture.capture.preview(for: fixture.handle) === frame)
            XCTAssertEqual(stream.stopCount, 0)
        }
        XCTAssertEqual(fixture.driver.streams.count, 2)
        fixture.swipe.cancel(reason: "test")
        XCTAssertEqual(stream.stopCount, 1)
    }

    func testSwipeDeadlineReleasesTheOverlayWhileAnAppStillOwesAFrame() async throws {
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { .zero })
        defer { swipe.cancelAll(reason: "test-complete") }
        let manager = controller.workspaceManager
        let destination = try XCTUnwrap(manager.nextWorkspaceInOrder(on: monitor.id, from: source, wrapAround: true))
        let ready = Self.previewToken
        let blocked = WindowToken(pid: ready.pid + 1, windowId: ready.windowId + 1)
        let readyWindow = WindowAdmissionTestSupport.track(ready, in: destination.id, controller: controller)
        let blockedWindow = WindowAdmissionTestSupport.track(blocked, in: destination.id, controller: controller)
        _ = manager.rememberFocus(ready, in: destination.id)
        let sleeper = ManualSleeper()
        swipe.handoffSleep = { _, limit in try await sleeper.sleep(for: limit) }
        let flight = try settleForwardSwipe(swipe, on: monitor)
        XCTAssertNil(flight.handoffDeadline)
        swipe.tick(displayId: monitor.displayId, timestamp: slideDuration(controller))
        let deadline = try XCTUnwrap(flight.handoffDeadline)
        let settlement = try XCTUnwrap(flight.settlement)
        let ledger = controller.axManager.frameLedger
        func submit(_ window: AXWindowRef, for token: WindowToken) throws -> AXFrameApplicationRequest {
            let target = AXFrameApplicationTarget(pid: token.pid, window: window, frame: Self.sourceFrame)
            let terminal = try XCTUnwrap(settlement.observe(target))
            return try XCTUnwrap(ledger.prepareFrameApplication(
                target, isRetry: false, terminalObserver: terminal
            ).request)
        }
        let late = try submit(blockedWindow, for: blocked)
        let early = try submit(readyWindow, for: ready)
        controller.axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: early)])
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertTrue(settlement.sealed)
        XCTAssertFalse(settlement.isSettled)
        XCTAssertNil(flight.handoff)
        XCTAssertTrue(swipe.hasPresentation)

        sleeper.resumeNext()
        await deadline.value
        XCTAssertEqual(sleeper.requestedDurations, [WorkspaceSwipePresentation.handoffTimeout])
        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertTrue(controller.axManager.workspaceFrameSettlements.isEmpty)
        XCTAssertNil(settlement.onChange)
        XCTAssertTrue(ledger.hasPendingFrameWrite(for: blocked.windowId))
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, ready)

        XCTAssertTrue(swipe.animateSwitch(to: source, on: monitor.id, isNext: false))
        let next = try XCTUnwrap(swipe.flights[monitor.id])
        controller.axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: late)])
        XCTAssertTrue(settlement.isSettled)
        XCTAssertTrue(swipe.flights[monitor.id] === next)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, source)
    }

    func testKeyboardDeadlineDefersUntilMotionEndsAndLeavesThePendingRevealAlone() async throws {
        let (controller, swipe, monitor, source) = try fixture(mediaTimeProvider: { .zero })
        defer { swipe.cancelAll(reason: "test-complete") }
        let manager = controller.workspaceManager
        let destination = try XCTUnwrap(manager.nextWorkspaceInOrder(on: monitor.id, from: source, wrapAround: true))
        let token = Self.previewToken
        _ = WindowAdmissionTestSupport.track(token, in: destination.id, controller: controller)
        let sleeper = ManualSleeper()
        swipe.handoffSleep = { _, limit in try await sleeper.sleep(for: limit) }
        XCTAssertTrue(swipe.animateSwitch(to: destination.id, on: monitor.id, isNext: true))
        let flight = try XCTUnwrap(swipe.flights[monitor.id])
        let deadline = try XCTUnwrap(flight.handoffDeadline)
        let refresh = controller.layoutRefreshController
        let transaction = try XCTUnwrap(refresh.beginPendingRevealTransaction(
            for: XCTUnwrap(manager.entry(for: token)),
            hiddenState: HiddenState(proportionalPosition: .zero, referenceMonitorId: monitor.id, reason: .scratchpad),
            targetFrame: Self.sourceFrame, monitor: monitor
        ))
        swipe.didSubmitPlacement(flight)
        XCTAssertTrue(try XCTUnwrap(flight.settlement).isSettled)
        XCTAssertNil(flight.handoff)
        XCTAssertNil(flight.deferredHandoffConfirmation)
        sleeper.resumeNext()
        await deadline.value
        XCTAssertEqual(flight.deferredHandoffConfirmation, false)
        XCTAssertTrue(swipe.hasDisplayWork(monitor.displayId))
        swipe.tick(displayId: monitor.displayId, timestamp: slideDuration(controller))
        XCTAssertFalse(swipe.hasPresentation)
        XCTAssertFalse(swipe.hasDisplayWork(monitor.displayId))
        XCTAssertTrue(controller.axManager.workspaceFrameSettlements.isEmpty)
        XCTAssertNotNil(refresh.takePendingRevealTransaction(for: token.windowId, matching: transaction))
    }

    func testCommittedSwipeKeepsOverlayUntilWindowServerParksTheSourceWindow() async throws {
        let fixture = try previewFixture()
        defer { fixture.swipe.cancel(reason: "test") }
        try await cachePreviewThroughContact(fixture)
        let sleeper = ManualSleeper()
        var parked = false
        var reads = 0
        fixture.swipe.handoffSleep = { _, limit in try await sleeper.sleep(for: limit) }
        fixture.swipe.handoffWindowInfo = { ids in
            reads += 1
            return Dictionary(uniqueKeysWithValues: ids.map {
                ($0, Self.windowInfo(id: $0, appKitFrame: parked ? Self.parkedFrame : Self.sourceFrame))
            })
        }
        commitSwipe(fixture)

        fixture.swipe.didSubmitPlacement()
        let handoff = try XCTUnwrap(fixture.swipe.flight?.handoff)
        let firstReadback = try XCTUnwrap(handoff.readback)
        await firstReadback.value

        XCTAssertEqual(reads, 1)
        XCTAssertTrue(fixture.swipe.hasPresentation)
        parked = true
        fixture.swipe.windowFrameChanged(764_942)
        let confirmedReadback = try XCTUnwrap(handoff.readback)
        await confirmedReadback.value
        XCTAssertFalse(fixture.swipe.hasPresentation)
        XCTAssertEqual(reads, 2)
    }

    func testHandoffDeadlineRemovesTheOverlayWithoutConfirmation() async throws {
        let fixture = try previewFixture()
        defer { fixture.swipe.cancel(reason: "test") }
        try await cachePreviewThroughContact(fixture)
        let sleeper = ManualSleeper()
        let waiting = expectation(description: "Handoff deadline entered the controlled sleep")
        var reads = 0
        fixture.swipe.handoffSleep = { _, limit in
            waiting.fulfill()
            try await sleeper.sleep(for: limit)
        }
        fixture.swipe.handoffWindowInfo = { ids in
            reads += 1
            return Dictionary(uniqueKeysWithValues: ids.map {
                ($0, Self.windowInfo(id: $0, appKitFrame: Self.sourceFrame))
            })
        }
        commitSwipe(fixture)

        fixture.swipe.didSubmitPlacement()
        let handoff = try XCTUnwrap(fixture.swipe.flight?.handoff)
        let readback = try XCTUnwrap(handoff.readback)
        let deadline = try XCTUnwrap(fixture.swipe.flight?.handoffDeadline)
        await readback.value
        await fulfillment(of: [waiting], timeout: failureBound)
        guard sleeper.pendingCount == 1 else {
            XCTFail("Handoff deadline did not enter the controlled sleep")
            return
        }

        XCTAssertEqual(reads, 1)
        XCTAssertTrue(fixture.swipe.hasPresentation)
        sleeper.resumeNext()
        await deadline.value
        XCTAssertFalse(fixture.swipe.hasPresentation)
    }

    func testHandoffDoesNotWaitForSourceWindowsAlreadyParkedAtTheDisplayEdge() {
        let monitor = makeMonitor(1, x: 0, y: 0)
        let visible = WorkspaceSwipePreview.Item(
            handle: WindowHandle(id: WindowToken(pid: 764_961, windowId: 11)), frame: Self.sourceFrame
        )
        let edgeSliver = CGRect(x: monitor.visibleFrame.maxX - 1, y: 50, width: 600, height: 500)
        let parked = WorkspaceSwipePreview.Item(
            handle: WindowHandle(id: WindowToken(pid: 764_961, windowId: 12)), frame: edgeSliver
        )
        let destination = WorkspaceSwipePresentation.Workspace(id: UUID(), items: [])
        let flight = WorkspaceSwipePresentation.Flight(
            preparation: WorkspaceSwipePresentation.Preparation(
                monitor: monitor, frame: monitor.visibleFrame,
                source: WorkspaceSwipePresentation.Workspace(id: UUID(), items: [visible, parked]),
                previous: destination, next: destination
            ),
            destination: destination, axis: .vertical, cumulative: 20, isNext: true, timestamp: 1,
            recognitionMovement: nil
        )
        let handoff = WorkspaceSwipePresentation.Handoff(flight: flight)

        XCTAssertEqual(handoff.windowIds, [11])
        XCTAssertFalse(handoff.shortfalls(in: [
            11: Self.windowInfo(id: 11, appKitFrame: Self.sourceFrame),
            12: Self.windowInfo(id: 12, appKitFrame: edgeSliver)
        ]).isEmpty)
        XCTAssertTrue(handoff.shortfalls(in: [
            11: Self.windowInfo(id: 11, appKitFrame: Self.parkedFrame),
            12: Self.windowInfo(id: 12, appKitFrame: edgeSliver)
        ]).isEmpty)
    }

    func testHandoffWithoutWindowServerAccessRemovesTheOverlayAtSettlement() async throws {
        let fixture = try previewFixture()
        defer { fixture.swipe.cancel(reason: "test") }
        try await cachePreviewThroughContact(fixture)
        let sleeper = ManualSleeper()
        fixture.swipe.handoffSleep = { _, limit in try await sleeper.sleep(for: limit) }
        fixture.swipe.handoffWindowInfo = { _ in nil }
        commitSwipe(fixture)

        fixture.swipe.didSubmitPlacement()
        let readback = try XCTUnwrap(fixture.swipe.flight?.handoff?.readback)
        await readback.value
        XCTAssertFalse(fixture.swipe.hasPresentation)
    }

    func testWarmingPreviewsUsesSettledFramesWithoutCommittingWorldEvents() async throws {
        let fixture = try previewFixture()
        fixture.controller.hasStartedServices = true
        fixture.controller.settings.gestures.workspaceSwipeEnabled = true
        let liveWidth = try XCTUnwrap(
            fixture.swipe.makePreparation(monitorId: fixture.monitor.id)?.source.items.first?.frame.width
        )
        let settledWidth = try XCTUnwrap(
            fixture.swipe.makePreparation(monitorId: fixture.monitor.id, liveFrames: false)?.source.items.first?
                .frame.width
        )
        XCTAssertEqual(liveWidth, Self.sourceFrame.width)
        XCTAssertNotEqual(settledWidth, liveWidth)

        let seq = fixture.controller.workspaceManager.worldSeq
        fixture.swipe.warmPreviews()
        XCTAssertEqual(fixture.controller.workspaceManager.worldSeq, seq)
        try await fixture.driver.waitForStarts(1)
        let width = Int(ceil(settledWidth * fixture.monitor.backingScale))
        XCTAssertEqual(fixture.driver.streams[0].request.pixelWidth, width)
    }

    func testTurningFeaturesOffReleasesThePreviewAndItsCacheOnlyWhenNothingUsesThem() async throws {
        typealias Change = @MainActor (WMController) -> Void
        let swipesOn: Change = { $0.settings.gestures.workspaceSwipeEnabled = true }
        let cases: [(enable: Change, disable: Change, releases: Bool)] = [
            (swipesOn, { $0.settings.gestures.workspaceSwipeEnabled = false }, true),
            ({ $0.settings.slideWorkspaceSwitches = true }, { $0.settings.slideWorkspaceSwitches = false }, true),
            (swipesOn, { $0.setAnimationsEnabled(false) }, true),
            (swipesOn, { $0.motionPolicy.systemReducesMotion = true }, true),
            (
                {
                    swipesOn($0)
                    $0.settings.slideWorkspaceSwitches = true
                },
                { $0.settings.gestures.workspaceSwipeEnabled = false },
                false
            )
        ]
        for (enable, disable, releases) in cases {
            let driver = OverviewPreviewTestDriver()
            let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
            let preview = try WorkspaceSwipePreview(
                ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
                backdrop: makeBackdrop(), hasCaptureAccess: { true }, captureDisplay: { _, _ in nil }
            )
            let (controller, swipe, monitor, _) = try fixture(previewSurface: preview)
            defer {
                swipe.cancel(reason: "test")
                preview.stop()
                capture.clear()
                driver.finish()
            }
            enable(controller)
            let handle = WindowHandle(id: WindowToken(pid: 764_951, windowId: 1))
            let item = WorkspaceSwipePreview.Item(handle: handle, frame: Self.sourceFrame)
            capture.reconcile(
                represented: [handle],
                visible: [item.captureRequest(backingScale: monitor.backingScale)]
            )
            try await driver.waitForStarts(1)
            driver.completeAllStarts()
            try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
            capture.clear()
            try await driver.waitForStops(1)
            XCTAssertGreaterThan(capture.cachedByteCount, 0)

            disable(controller)

            if releases {
                XCTAssertEqual(capture.cachedByteCount, 0)
                XCTAssertFalse(swipe.previewSurface(controller, for: monitor.id) === preview)
            } else {
                XCTAssertGreaterThan(capture.cachedByteCount, 0)
                XCTAssertTrue(swipe.previewSurface(controller, for: monitor.id) === preview)
            }
        }
    }

    private func slideDuration(_ controller: WMController) -> TimeInterval {
        SpringAnimation(
            from: 0, to: 1, startTime: 0,
            config: controller.motionPolicy.snapshot().scaled(WorkspaceSwipeMotion.springConfig)
        ).duration
    }

    private func makeSettings() -> SettingsStore {
        let root = TestTemporaryDirectory.make()
        return SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
    }

    private func fixture(
        previewSurface: WorkspaceSwipePreview? = nil,
        bootRestoreCatalog: PersistedWindowRestoreCatalog? = nil,
        menuBarInset: CGFloat = 0,
        mediaTimeProvider: @escaping () -> TimeInterval = { 1.4 }
    ) throws -> (WMController, WorkspaceSwipePresentation, Monitor, WorkspaceDescriptor.ID) {
        let settings = makeSettings()
        if let bootRestoreCatalog { settings.savePersistedWindowRestoreCatalog(bootRestoreCatalog) }
        let controller = WMController(settings: settings, windowFocusOperations: WindowFocusOperations(
            activateApp: { _ in }, focusSpecificWindow: { _, _, _ in }, raiseWindow: { _ in }
        ))
        controller.motionPolicy.animationsEnabled = true
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        let monitor = makeMonitor(1, x: 0, y: 0, menuBarInset: menuBarInset)
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let source = try XCTUnwrap(controller.workspaceManager.workspaceId(
            for: Self.swipeSourceName,
            createIfMissing: true
        ))
        _ = controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        XCTAssertTrue(controller.workspaceManager.setActiveWorkspace(source, on: monitor.id))
        let preview = try previewSurface ?? WorkspaceSwipePreview(
            ownedWindowRegistry: controller.ownedWindowRegistry,
            backdrop: makeBackdrop(), hasCaptureAccess: { true }, captureDisplay: { _, _ in nil }
        )
        let backdrop = try makeBackdrop()
        let swipe = WorkspaceSwipePresentation(
            refreshController: controller.layoutRefreshController,
            previewSurface: preview,
            previewFactory: { controller in
                WorkspaceSwipePreview(
                    ownedWindowRegistry: controller.ownedWindowRegistry,
                    backdrop: backdrop, hasCaptureAccess: { true }, captureDisplay: { _, _ in nil }
                )
            },
            mediaTimeProvider: mediaTimeProvider
        )
        controller.layoutRefreshController.workspaceSwipe = swipe
        return (controller, swipe, monitor, source)
    }

    private func makeMonitor(_ id: UInt32, x: CGFloat, y: CGFloat, menuBarInset: CGFloat = 0) -> Monitor {
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: Self.monitorSize)
        var visibleFrame = frame
        visibleFrame.size.height -= menuBarInset
        return Monitor(
            id: .init(displayId: id),
            displayId: id,
            frame: frame,
            visibleFrame: visibleFrame,
            hasNotch: false,
            name: "Swipe test"
        )
    }

    private static let swipeSourceName = "1"
    private static let oldTitle = "Original title"
    private static let newTitle = "New title"
    private static let previewToken = WindowToken(pid: 764_941, windowId: 764_942)
    private static let monitorSize = CGSize(width: 1600, height: 900)
    private static let sourceFrame = CGRect(x: 50, y: 50, width: 600, height: 500)
    private static let parkedFrame = CGRect(x: 100_000, y: 100_000, width: 600, height: 500)

    private static func windowInfo(id: UInt32, appKitFrame: CGRect) -> WindowServerInfo {
        WindowServerInfo(id: id, pid: 764_941, level: 0, frame: ScreenCoordinateSpace.toWindowServer(rect: appKitFrame))
    }

    private func commitSwipe(_ fixture: PreviewFixture) {
        XCTAssertFalse(fixture.swipe.prepare(monitorId: fixture.monitor.id, timestamp: 1))
        fixture.swipe.begin(axis: .vertical, cumulative: 20, timestamp: 1.01)
        XCTAssertTrue(fixture.swipe.update(cumulative: 260, timestamp: 1.11))
        XCTAssertTrue(fixture.swipe.release(timestamp: 1.4, allowFlick: true))
        fixture.swipe.tick(displayId: fixture.monitor.displayId, timestamp: 3)
        XCTAssertEqual(fixture.swipe.flight?.phase, .waitingForPlacement)
    }

    private struct PreviewFixture {
        let controller: WMController
        let driver: OverviewPreviewTestDriver
        let capture: OverviewThumbnailCapture
        let preview: WorkspaceSwipePreview
        let swipe: WorkspaceSwipePresentation
        let monitor: Monitor
        let sourceItem: WorkspaceSwipePreview.Item

        var handle: WindowHandle {
            sourceItem.handle
        }
    }

    private func previewFixture(
        bootRestoreCatalog: PersistedWindowRestoreCatalog? = nil,
        managedReplacementMetadata: ManagedReplacementMetadata? = nil,
        snapshot: CGImage? = nil
    ) throws -> PreviewFixture {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: makeBackdrop(), hasCaptureAccess: { true }, captureDisplay: { _, _ in snapshot }
        )
        let (controller, swipe, monitor, source) = try fixture(
            previewSurface: preview, bootRestoreCatalog: bootRestoreCatalog
        )
        addTeardownBlock { @MainActor in
            swipe.cancel(reason: "test")
            preview.stop()
            capture.clear()
            driver.finish()
        }
        controller.niriLayoutHandler.enableNiriLayout()
        let (pid, windowId) = (Self.previewToken.pid, Self.previewToken.windowId)
        var metadata = managedReplacementMetadata
        metadata?.workspaceId = source
        let token = controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid, windowId: windowId, to: source, managedReplacementMetadata: metadata
        )
        controller.workspaceManager.setCachedConstraints(.unconstrained, for: token)
        let engine = try XCTUnwrap(controller.niriEngine)
        let node = engine.addWindow(token: token, to: source, afterSelection: nil)
        controller.workspaceManager.withNiriViewportState(for: source) { $0.selectedNodeId = node.id }
        controller.axManager.confirmFrameWrite(for: windowId, frame: Self.sourceFrame)
        let preparation = try XCTUnwrap(swipe.makePreparation(monitorId: monitor.id))
        XCTAssertEqual(preparation.source.items.map(\.handle.token), [token])
        let item = try XCTUnwrap(preparation.source.items.first)
        return PreviewFixture(
            controller: controller, driver: driver, capture: capture, preview: preview, swipe: swipe,
            monitor: monitor, sourceItem: item
        )
    }

    private func requireContactWarmup(_ fixture: PreviewFixture) async throws {
        await fixture.preview.sourceSnapshotTask?.value
        XCTAssertTrue(
            fixture.preview.isWarming,
            "Contact must capture only missing previews, not start continuous capture"
        )
    }

    private func cachePreviewThroughContact(_ fixture: PreviewFixture) async throws {
        XCTAssertFalse(fixture.swipe.prepare(monitorId: fixture.monitor.id, timestamp: 1))
        try await requireContactWarmup(fixture)
        try await fixture.driver.waitForStarts(1)
        fixture.driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: fixture.driver.streams[0], into: fixture.capture)
        try await fixture.driver.waitForStops(1)
        fixture.swipe.stopPreparing()
        XCTAssertNotNil(fixture.capture.preview(for: fixture.handle))
    }

    private func makeBackdrop(onCapture: @escaping () -> Void = {}) throws -> WorkspaceSwipeBackdrop {
        let image = try makeWallpaperImage()
        let wallpaper = OverviewWallpaperCache()
        wallpaper.desktopImageURL = { _ in nil }
        wallpaper.captureWallpaper = { _ in
            onCapture()
            return image
        }
        return WorkspaceSwipeBackdrop(wallpaperCache: wallpaper)
    }
}

private final class OverlayCloseCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.withLock { count }
    }

    func increment() {
        lock.withLock { count += 1 }
    }
}
