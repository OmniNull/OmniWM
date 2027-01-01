// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class AnimationDriverTests: XCTestCase {
    private let workspaceId = WorkspaceDescriptor.ID()

    private func state(viewOffset: CGFloat) -> ViewportState {
        var state = ViewportState()
        state.viewOffset = viewOffset
        return state
    }

    private func commit(
        _ driver: AnimationDriver,
        previous: CGFloat?,
        at time: TimeInterval = CACurrentMediaTime(),
        mutate: (inout ViewportState) -> Void
    ) -> ViewportState {
        var next = state(viewOffset: previous ?? 0)
        mutate(&next)
        driver.reconcileViewportCommit(
            workspaceId: workspaceId,
            previous: previous.map(state(viewOffset:)),
            next: next,
            transition: next.offsetTransition,
            at: time
        )
        return next
    }

    func testOffsetMutatorsAccumulateRebaseAndLastKindWins() {
        var state = state(viewOffset: 10)

        state.rebaseOffset(by: 5)
        XCTAssertEqual(state.viewOffset, 15)
        XCTAssertEqual(state.offsetTransition.rebaseDelta, 5)
        XCTAssertNil(state.offsetTransition.kind)

        state.springOffset(to: 100)
        XCTAssertEqual(state.viewOffset, 100)
        XCTAssertTrue(state.hasPendingOffsetAnimation)

        state.rebaseOffset(by: -3)
        XCTAssertEqual(state.viewOffset, 97)
        XCTAssertEqual(state.offsetTransition.rebaseDelta, 2)
        XCTAssertTrue(state.hasPendingOffsetAnimation)

        state.jumpOffset(to: 40)
        XCTAssertEqual(state.offsetTransition.kind, .jump)
        XCTAssertFalse(state.hasPendingOffsetAnimation)

        state.clearOffsetTransition()
        XCTAssertEqual(state.offsetTransition, OffsetTransition())
    }

    func testOnlyAGestureMomentumOrEdgeScrollCountsAsUserMotion() {
        let driver = AnimationDriver()
        XCTAssertFalse(driver.hasUserMotion(in: workspaceId))

        _ = commit(driver, previous: 0) { $0.springOffset(to: 200) }
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
        XCTAssertFalse(driver.hasUserMotion(in: workspaceId))

        driver.beginGesture(in: workspaceId, isTrackpad: true)
        XCTAssertTrue(driver.hasUserMotion(in: workspaceId))

        driver.removeMotions(for: [workspaceId])
        _ = commit(driver, previous: 0) { $0.edgeScrollOffset(to: 500, speed: 1_000) }
        XCTAssertTrue(driver.hasUserMotion(in: workspaceId))
    }

    func testJumpCommitClearsMotion() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0) { $0.springOffset(to: 200) }
        XCTAssertTrue(driver.hasMotion(in: workspaceId))

        _ = commit(driver, previous: 200) { $0.jumpOffset(to: 50) }
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
    }

    func testSpringCommitFromIdleStartsAtPreviousSemanticOffset() {
        let driver = AnimationDriver()
        let time: TimeInterval = 100
        _ = commit(driver, previous: 10, at: time) { $0.springOffset(to: 110) }

        let live = driver.liveViewOffset(in: workspaceId, semanticOffset: 110, at: time)!
        XCTAssertEqual(live, 10)
    }

    func testRebaseCommitShiftsLiveSpring() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0) { $0.springOffset(to: 100) }
        let time = CACurrentMediaTime()
        let before = driver.liveViewOffset(in: workspaceId, semanticOffset: 100, at: time)!

        _ = commit(driver, previous: 100) { $0.rebaseOffset(by: 30) }
        let after = driver.liveViewOffset(in: workspaceId, semanticOffset: 130, at: time)!
        XCTAssertEqual(after - before, 30)
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
    }

    func testOnlyAnOpposingNavigationTargetBrakesTheMovingSpring() throws {
        let driver = AnimationDriver()
        let config = SpringConfig.niriHorizontalViewMovement
        let step = 1 / ViewportState().displayRefreshRate
        let columnWidth: CGFloat = 640
        let first = commit(driver, previous: 0, at: 0) {
            $0.viewOffset = columnWidth
            $0.offsetTransition.kind = .navigationSpring(config)
        }
        XCTAssertTrue(first.hasPendingOffsetAnimation)
        XCTAssertEqual(driver.navigationSpring(in: workspaceId), .forward)
        let next = commit(driver, previous: first.viewOffset, at: step) {
            $0.viewOffset = first.viewOffset + columnWidth
            $0.offsetTransition.kind = .navigationSpring(config)
        }
        XCTAssertEqual(driver.navigationSpring(in: workspaceId), .forward)
        let turn = step + step
        let live = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: next.viewOffset, at: turn))
        XCTAssertGreaterThan(live, 0)
        _ = commit(driver, previous: next.viewOffset, at: turn) {
            $0.viewOffset = 0
            $0.offsetTransition.kind = .navigationSpring(config)
        }
        XCTAssertEqual(driver.navigationSpring(in: workspaceId), .reversal)
        XCTAssertEqual(driver.liveViewOffset(in: workspaceId, semanticOffset: 0, at: turn), live)
        _ = commit(driver, previous: 0, at: turn) { $0.springOffset(to: -columnWidth) }
        XCTAssertEqual(driver.navigationSpring(in: workspaceId), .none)
    }

    func testSpringCommitRetargetsLiveSpringContinuously() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0, at: 100) { $0.springOffset(to: 100) }
        let retargetTime: TimeInterval = 100.05
        let liveBefore = driver.liveViewOffset(in: workspaceId, semanticOffset: 100, at: retargetTime)!

        _ = commit(driver, previous: 100, at: retargetTime) { $0.springOffset(to: 300) }
        let liveAfter = driver.liveViewOffset(in: workspaceId, semanticOffset: 300, at: retargetTime)!
        XCTAssertEqual(liveAfter, 300 + (liveBefore - 300))
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
    }

    func testGestureRidesSemanticRebaseAndSurvivesPlainCommits() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 60,
            timestamp: 1.0,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        XCTAssertEqual(driver.liveViewOffset(in: workspaceId, semanticOffset: 0)!, 60)

        _ = commit(driver, previous: 0) { $0.rebaseOffset(by: -20) }
        XCTAssertTrue(driver.hasGesture(in: workspaceId))
        XCTAssertEqual(driver.liveViewOffset(in: workspaceId, semanticOffset: -20)!, 40)
    }

    private func fingerScroll(
        reports: [Double], interval: TimeInterval
    ) -> (driver: AnimationDriver, last: TimeInterval) {
        let driver = AnimationDriver()
        for (index, delta) in reports.enumerated() {
            let now = 1 + Double(index) * interval
            driver.gestureLivenessNow = { now }
            if index == 0 { driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: now) }
            driver.updateGesture(
                in: workspaceId, delta: delta, timestamp: now, isTrackpad: true,
                viewportWidth: AnimationDriver.gestureWorkingAreaMovement, clockOffset: 0
            )
        }
        return (driver, 1 + Double(reports.count - 1) * interval)
    }

    func testColumnsMoveOnARefreshBetweenTwoFingerReports() throws {
        let interval = 0.015, travel = 30.0
        let (driver, last) = fingerScroll(reports: [0, travel, travel], interval: interval)
        let raw = travel * 2
        let caughtUp = last + interval * SwipeTracker.trailingShare
        var layout: AnimationDriver.TrackpadLayout?
        for refresh in [caughtUp - interval / 3, caughtUp, caughtUp + interval / 3] {
            XCTAssertTrue(driver.tickResult(in: workspaceId, at: refresh, trackpad: &layout).isRunning)
            XCTAssertEqual(layout?.needsLayout, true)
            XCTAssertEqual(
                Double(try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: 0))),
                raw + travel * (refresh - caughtUp) / interval, accuracy: 1e-6
            )
        }
        let farthest = caughtUp + interval
        _ = driver.tickResult(in: workspaceId, at: farthest, trackpad: &layout)
        _ = driver.tickResult(in: workspaceId, at: farthest + interval, trackpad: &layout)
        XCTAssertEqual(layout?.needsLayout, false)
    }

    func testASmallStepBackWaitsForTheNextRefreshAndALargeOneDoesNot() throws {
        let interval = 0.015, travel = 30.0
        let farthest = interval * (SwipeTracker.trailingShare + SwipeTracker.reachShare)
        for (keptSpeed, waits) in [(0.75, true), (0.25, false)] {
            let (driver, last) = fingerScroll(reports: [0, travel, travel], interval: interval)
            _ = driver.tick(in: workspaceId, at: last + farthest)
            let ahead = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: 0))
            driver.gestureLivenessNow = { last + interval }
            XCTAssertEqual(driver.updateGesture(
                in: workspaceId, delta: travel * keptSpeed, timestamp: last + interval, isTrackpad: true,
                viewportWidth: AnimationDriver.gestureWorkingAreaMovement, clockOffset: 0
            ), !waits)
            let shown = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: 0))
            if waits { XCTAssertEqual(shown, ahead) } else { XCTAssertLessThan(shown, ahead) }
            _ = driver.tick(in: workspaceId, at: last + farthest + interval / 2)
            XCTAssertGreaterThan(try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: 0)), shown)
        }
    }

    func testAFingerThatGoesSilentSettlesAtItsNewestReport() {
        let interval = 0.015, travel = 30.0
        let (driver, last) = fingerScroll(reports: [0, travel, travel], interval: interval)
        _ = driver.tick(in: workspaceId, at: last + interval)
        let silent = last + AnimationDriver.gestureLivenessInterval
        driver.gestureLivenessNow = { silent }
        guard case let .expiredGesture(relativeOffset, _) = driver.tickResult(in: workspaceId, at: silent) else {
            return XCTFail("A silent gesture has to end")
        }
        XCTAssertEqual(relativeOffset, travel * 2)
    }

    func testLiftingKeepsTheRawTargetAndStartsWhereTheColumnsAre() throws {
        let interval = 0.015, travel = 30.0
        for decelerates in [false, true] {
            let (driver, last) = fingerScroll(reports: [0, travel, travel, travel], interval: interval)
            let refresh = last + interval / 2
            _ = driver.tick(in: workspaceId, at: refresh)
            let shown = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: 0))
            let sample = try XCTUnwrap(driver.sampleGestureEnd(
                in: workspaceId, isTrackpad: true, viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
                timestamp: last
            ))
            XCTAssertEqual(sample.relativeOffset, travel * 3)
            XCTAssertLessThan(Double(shown), sample.relativeOffset)
            _ = commit(driver, previous: 0, at: last) {
                decelerates ? $0.decelerateOffset(to: CGFloat(sample.relativeProjectedOffset)) : $0
                    .springOffset(to: 500)
            }
            let live = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: 0, at: refresh))
            XCTAssertEqual(live, shown, accuracy: 1e-6)
            guard decelerates else { continue }
            let rest = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: 0, at: .infinity))
            XCTAssertEqual(Double(rest), sample.relativeProjectedOffset, accuracy: 1e-6)
        }
    }

    func testSpringCommitConvertsGestureWithPositionContinuity() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 60,
            timestamp: 1.0,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.1
        )
        XCTAssertEqual(sample!.relativeOffset, 60)
        XCTAssertTrue(driver.hasGesture(in: workspaceId))

        let time: TimeInterval = 100
        _ = commit(driver, previous: 0, at: time) { state in
            state.rebaseOffset(by: -10)
            state.springOffset(to: 120)
        }
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
        XCTAssertFalse(driver.hasGesture(in: workspaceId))
        let live = driver.liveViewOffset(in: workspaceId, semanticOffset: 110, at: time)!
        XCTAssertEqual(live, 50)
    }

    func testGestureEndAfterStillTailProjectsCurrentOffset() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 120,
            timestamp: 1.00,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        driver.updateGesture(
            in: workspaceId,
            delta: 0,
            timestamp: 1.04,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )

        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.09
        )!

        XCTAssertEqual(sample.relativeOffset, 120)
        XCTAssertEqual(sample.relativeProjectedOffset, sample.relativeOffset)
    }

    func testBelowFloorGestureEndCommitsCompletedDeceleration() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 4,
            timestamp: 1.00,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )

        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.05
        )!

        XCTAssertEqual(sample.relativeProjectedOffset, sample.relativeOffset)

        _ = commit(driver, previous: 0) { state in
            state.decelerateOffset(to: CGFloat(sample.relativeProjectedOffset))
        }

        XCTAssertFalse(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
    }

    func testFlingGestureEndProjectsAndCommitsDeceleration() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 120,
            timestamp: 1.00,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )

        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.04
        )!
        let expectedVelocity = 120.0 / (1.04 - 1.00)

        XCTAssertEqual(
            sample.relativeProjectedOffset - sample.relativeOffset,
            120.0 - expectedVelocity / DecelerationAnimation.decayRate - 120.0
        )

        _ = commit(driver, previous: 0) { state in
            state.decelerateOffset(to: CGFloat(sample.relativeProjectedOffset))
        }

        XCTAssertTrue(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
    }

    func testJumpThenSpringCommitStartsAtJumpedOffset() {
        let driver = AnimationDriver()
        let time: TimeInterval = 100
        _ = commit(driver, previous: 0, at: time) { state in
            state.jumpOffset(to: 80)
            state.springOffset(to: 200)
        }
        let live = driver.liveViewOffset(in: workspaceId, semanticOffset: 200, at: time)!
        XCTAssertEqual(live, 80)
    }

    func testJumpCommitClearsActiveGesture() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        _ = commit(driver, previous: 0) { $0.jumpOffset(to: 25) }
        XCTAssertFalse(driver.hasGesture(in: workspaceId))
        XCTAssertNil(driver.liveViewOffset(in: workspaceId, semanticOffset: 25))
    }

    func testOlderDisplayTargetChecksActualGestureAgeWithoutRefreshingIt() throws {
        let driver = AnimationDriver()
        let updatedAt: TimeInterval = 1
        let target = updatedAt.nextDown
        let clock = GestureLivenessTestClock(time: target)
        var reads = 0
        driver.gestureLivenessNow = {
            reads += 1
            return clock.time
        }
        let session = try XCTUnwrap(driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: target))
        let delta = AnimationDriver.gestureWorkingAreaMovement
        clock.time = updatedAt
        driver.updateGesture(
            in: workspaceId,
            delta: delta,
            timestamp: clock.time,
            isTrackpad: true,
            viewportWidth: delta
        )

        let expiresAt = updatedAt + AnimationDriver.gestureLivenessInterval
        let inputReads = reads
        XCTAssertEqual(driver.tickResult(in: workspaceId, at: updatedAt), .running)
        XCTAssertEqual(reads, inputReads)
        clock.time = expiresAt.nextDown
        XCTAssertEqual(driver.tickResult(in: workspaceId, at: target), .running)
        XCTAssertEqual(reads, inputReads + 1)
        XCTAssertEqual(driver.gestureSessionID(in: workspaceId), session)
        clock.time = expiresAt
        XCTAssertEqual(
            driver.tickResult(in: workspaceId, at: target),
            .expiredGesture(relativeOffset: delta, sessionID: session)
        )
    }

    func testOlderDisplayTargetCannotRescueAnInvalidGestureClock() {
        let driver = AnimationDriver()
        let clock = GestureLivenessTestClock(time: 1)
        driver.gestureLivenessNow = { clock.time }
        let target = clock.time.nextDown
        for invalidTime in [target, .nan, .infinity] {
            clock.time = target.nextUp
            driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: clock.time)
            clock.time = invalidTime
            XCTAssertFalse(driver.tick(in: workspaceId, at: target))
            XCTAssertFalse(driver.hasGesture(in: workspaceId))
        }
        clock.time = target.nextUp
        driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: clock.time)
        XCTAssertFalse(driver.tick(in: workspaceId, at: -.infinity))
    }

    func testTickExpiresGestureOneSecondAfterLastUpdateAndCompletesSpring() throws {
        let driver = AnimationDriver()
        let livenessClock = GestureLivenessTestClock(time: 10)
        driver.gestureLivenessNow = { livenessClock.time }
        let sessionID = try XCTUnwrap(
            driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: 10)
        )
        livenessClock.time = 10.25
        driver.updateGesture(
            in: workspaceId,
            delta: 10,
            timestamp: 10.25,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        let expiresAt = livenessClock.time + AnimationDriver.gestureLivenessInterval
        XCTAssertTrue(driver.tick(in: workspaceId, at: expiresAt.nextDown))
        XCTAssertEqual(
            driver.tickResult(in: workspaceId, at: expiresAt),
            .expiredGesture(relativeOffset: 10, sessionID: sessionID)
        )
        XCTAssertFalse(driver.hasGesture(in: workspaceId))

        _ = commit(driver, previous: 0) { $0.springOffset(to: 100) }
        XCTAssertTrue(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
        XCTAssertFalse(driver.tick(in: workspaceId, at: CACurrentMediaTime() + 600))
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
    }

    func testNonfiniteGestureInputFailsClosed() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: .nan)
        XCTAssertFalse(driver.hasGesture(in: workspaceId))

        driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: 1)
        driver.gestureLivenessNow = { .nan }
        driver.updateGesture(
            in: workspaceId,
            delta: .infinity,
            timestamp: 1.1,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        XCTAssertEqual(driver.liveViewOffset(in: workspaceId, semanticOffset: 50), 50)
        XCTAssertFalse(driver.tick(in: workspaceId, at: .nan))
        XCTAssertFalse(driver.hasGesture(in: workspaceId))
    }

    func testRemoveMotionsDropsWorkspaceState() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0) { $0.springOffset(to: 100) }
        driver.removeMotions(for: [workspaceId])
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
        XCTAssertFalse(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
    }
}

@MainActor
private final class GestureLivenessTestClock {
    var time: TimeInterval

    init(time: TimeInterval) {
        self.time = time
    }
}

extension AnimationDriverTests {
    func testRelayoutCannotRewindAViewportSpringBetweenDisplayTicks() throws {
        let driver = AnimationDriver()
        let travel: CGFloat = 1000
        var local = commit(driver, previous: 0, at: 0) { $0.springOffset(to: travel) }
        local.clearOffsetTransition()
        let target = 1 / local.displayRefreshRate
        let between = target / 2
        let before = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: travel, at: between))
        XCTAssertTrue(driver.tick(in: workspaceId, at: target))
        let displayed = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: travel, at: target))
        XCTAssertGreaterThan(displayed, before)

        func planned(at time: TimeInterval) -> CGFloat {
            driver.plannedRenderOffset(in: workspaceId, localState: local, storeOffset: travel, at: time)
        }

        XCTAssertEqual(planned(at: between), displayed)
        let later = target + between
        XCTAssertEqual(planned(at: later), driver.liveViewOffset(in: workspaceId, semanticOffset: travel, at: later))
        XCTAssertGreaterThan(planned(at: later), displayed)
        let rebase = -travel
        local.rebaseOffset(by: rebase)
        XCTAssertEqual(planned(at: between), displayed + rebase)

        local = state(viewOffset: travel)
        local.springOffset(to: 0)
        XCTAssertEqual(planned(at: between), before)
        driver.reconcileViewportCommit(
            workspaceId: workspaceId, previous: state(viewOffset: travel), next: local,
            transition: local.offsetTransition, at: between
        )
        local.clearOffsetTransition()
        XCTAssertEqual(planned(at: between), before)
    }

    func testRelayoutKeepsTheLatestGlideSampleUntilTheNextTouch() throws {
        let span = AnimationDriver.gestureWorkingAreaMovement
        let interval = 1 / ViewportState().displayRefreshRate
        let release = interval
        let target = release + interval
        let earlier = release + interval / 2

        for movement in [span, -span] {
            let driver = AnimationDriver()
            driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: 0)
            driver.updateGesture(
                in: workspaceId, delta: movement * interval, timestamp: 0, isTrackpad: true, viewportWidth: span
            )
            let end = try XCTUnwrap(driver.sampleGestureEnd(
                in: workspaceId, isTrackpad: true, viewportWidth: span, timestamp: release
            ))
            let destination = CGFloat(end.relativeProjectedOffset)
            var local = commit(driver, previous: 0, at: release) { $0.decelerateOffset(to: destination) }
            local.clearOffsetTransition()
            XCTAssertTrue(driver.tick(in: workspaceId, at: target))
            let drawn = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: destination, at: target))
            let prior = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: destination, at: earlier))
            XCTAssertGreaterThan((drawn - prior) * movement, 0)

            let held = driver.plannedRenderSample(
                in: workspaceId, localState: local, storeOffset: destination, at: earlier
            )
            XCTAssertEqual(held.time, target)
            XCTAssertEqual(held.offset, drawn)
            let later = target + interval
            let advancing = driver.plannedRenderSample(
                in: workspaceId, localState: local, storeOffset: destination, at: later
            )
            XCTAssertEqual(advancing.time, later)
            XCTAssertGreaterThan((advancing.offset - drawn) * movement, 0)

            local.rebaseOffset(by: -destination)
            XCTAssertEqual(driver.plannedRenderOffset(
                in: workspaceId, localState: local, storeOffset: destination, at: earlier
            ), drawn - destination)
            XCTAssertNotNil(driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: earlier))
            let touch = driver.plannedRenderSample(
                in: workspaceId, localState: local, storeOffset: destination, at: earlier
            )
            XCTAssertEqual(touch.time, earlier)
            XCTAssertEqual(touch.offset, local.viewOffset)
        }
    }

    func testTickTimeStaysWithItsSpringWhenWorkspacesOrGesturesChange() throws {
        let driver = AnimationDriver()
        let other = WorkspaceDescriptor.ID()
        let travel: CGFloat = 1000
        var local = commit(driver, previous: 0, at: 0) { $0.springOffset(to: travel) }
        driver.reconcileViewportCommit(
            workspaceId: other, previous: state(viewOffset: 0), next: local,
            transition: local.offsetTransition, at: 0
        )
        local.clearOffsetTransition()
        let target = 1 / local.displayRefreshRate
        let earlier = target / 2
        XCTAssertTrue(driver.tick(in: workspaceId, at: target))
        let advancing = try XCTUnwrap(driver.liveViewOffset(in: workspaceId, semanticOffset: travel, at: target))
        let unchanged = try XCTUnwrap(driver.liveViewOffset(in: other, semanticOffset: travel, at: earlier))
        XCTAssertGreaterThan(advancing, unchanged)
        XCTAssertEqual(driver.plannedRenderOffset(
            in: other, localState: local, storeOffset: travel, at: earlier
        ), unchanged)

        XCTAssertNotNil(driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: earlier))
        let delta = AnimationDriver.gestureWorkingAreaMovement / 2
        driver.updateGesture(
            in: workspaceId, delta: delta, timestamp: target, isTrackpad: true, viewportWidth: Double(travel)
        )
        XCTAssertEqual(driver.plannedRenderOffset(
            in: workspaceId, localState: local, storeOffset: travel, at: earlier
        ), travel + travel / 2)
    }
}
