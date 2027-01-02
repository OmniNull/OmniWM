// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class StopWindowRecoveryTests: XCTestCase {
    func testAllParkingReasonsAndInterruptedRevealAreCapturedBeforeReset() throws {
        let fixture = try Fixture()
        defer { fixture.controller.serviceLifecycleManager.stop() }
        for (index, reason) in [HiddenReason.workspaceInactive, .scratchpad, .layoutTransient(.left)].enumerated() {
            let token = fixture.track(index)
            fixture.hide(token, reason: reason)
        }
        let revealed = fixture.track(4)
        let entry = try XCTUnwrap(fixture.manager.entry(for: revealed))
        _ = fixture.controller.layoutRefreshController.beginPendingRevealTransaction(
            for: entry, hiddenState: fixture.hidden(.workspaceInactive),
            targetFrame: CGRect(x: 200, y: 100, width: 400, height: 300), monitor: fixture.monitor
        )
        XCTAssertNil(fixture.manager.entry(for: revealed)?.hiddenState)
        let targets = fixture.controller.serviceLifecycleManager.stopWindowTargets()
        XCTAssertEqual(Set(targets.map(\.token)), Set([0, 1, 2, 4].map(fixture.token)))
        fixture.controller.layoutRefreshController.resetState()
        XCTAssertEqual(targets.count, 4)
    }

    func testOffscreenFallbackExcludesOnscreenFullscreenAndInactiveNativeSpaces() throws {
        let fixture = try Fixture()
        defer { fixture.controller.serviceLifecycleManager.stop() }
        let onscreen = fixture.track(0)
        let offscreen = fixture.track(1)
        let fullscreen = fixture.track(2)
        let inactive = fixture.track(3)
        fixture.controller.layoutRefreshController.fastFrameProvider = { token, _ in
            token == onscreen ? CGRect(x: 100, y: 100, width: 300, height: 200)
                : CGRect(x: 3000, y: -200, width: 300, height: 200)
        }
        fixture.manager.setLayoutReason(.nativeFullscreen, for: fullscreen)
        fixture.manager.commitSpaceTopology(SpaceTopology(
            displays: [.init(displayIdentifier: "696", spaceIds: [1, 2], currentSpaceId: 1)],
            activeSpaceId: 1, windowSpace: [inactive.windowId: 2]
        ))
        XCTAssertEqual(fixture.controller.serviceLifecycleManager.stopWindowTargets().map(\.token), [offscreen])
    }

    func testMissingReferenceMonitorUsesConnectedWorkspaceMonitor() throws {
        let fixture = try Fixture()
        defer { fixture.controller.serviceLifecycleManager.stop() }
        let token = fixture.track(0)
        fixture.hide(token, reason: .workspaceInactive)
        let target = try XCTUnwrap(fixture.controller.serviceLifecycleManager.stopWindowTargets().first)
        XCTAssertEqual(target.visibleFrame, fixture.monitor.visibleFrame)
        XCTAssertEqual(
            target.destination(for: CGRect(x: 2000, y: -100, width: 300, height: 200)),
            CGRect(x: 500, y: 200, width: 300, height: 200)
        )
    }

    func testNativeWithdrawalRecoversOnlyWindowsOmniWMParked() throws {
        let fixture = try Fixture()
        defer { fixture.controller.serviceLifecycleManager.stop() }
        let parked = fixture.track(0)
        let offscreen = fixture.track(1)
        let minimized = fixture.track(2)
        for token in [parked, minimized] { fixture.hide(token, reason: .workspaceInactive) }
        for token in [parked, offscreen] { fixture.manager.setWindowNativeWithdrawn(true, token: token) }
        fixture.manager.setWindowMinimized(true, token: minimized)
        fixture.controller.layoutRefreshController.fastFrameProvider = { token, _ in
            token == offscreen ? CGRect(x: 3000, y: -200, width: 300, height: 200)
                : CGRect(x: 100, y: 100, width: 300, height: 200)
        }

        let targets = fixture.controller.serviceLifecycleManager.stopWindowTargets()
        XCTAssertEqual(Set(targets.map(\.token)), [parked, minimized])
    }

    func testLatestFloatingOriginWinsOverOldHiddenProportion() throws {
        let fixture = try Fixture()
        defer { fixture.controller.serviceLifecycleManager.stop() }
        let token = fixture.track(0)
        fixture.hide(token, reason: .scratchpad)
        _ = fixture.manager.setWindowMode(.floating, for: token)
        fixture.manager.setFloatingState(.init(
            lastFrame: CGRect(x: 150, y: 180, width: 900, height: 300), normalizedOrigin: nil,
            referenceMonitorId: fixture.monitor.id, restoreToFloating: true
        ), for: token)
        let target = try XCTUnwrap(fixture.controller.serviceLifecycleManager.stopWindowTargets().first)
        XCTAssertEqual(
            target.destination(for: CGRect(x: 3000, y: -400, width: 320, height: 200)),
            CGRect(x: 150, y: 180, width: 320, height: 200)
        )
    }

    func testRecoveryRevealsEachAppOnceAndOnlyUnminimizesCandidates() async throws {
        let fixture = try Fixture()
        defer { fixture.controller.serviceLifecycleManager.stop() }
        let first = fixture.track(0)
        let second = fixture.track(1)
        let unrelated = fixture.track(2)
        for token in [first, second] { fixture.hide(token, reason: .workspaceInactive) }
        for token in [first, second, unrelated] { fixture.manager.setWindowMinimized(true, token: token) }
        fixture.manager.setAppHidden(true, pid: first.pid, source: .service)
        var reveals: [pid_t] = []
        var restores: [WindowToken] = []
        let operations = StopRecoveryOperations(
            hasContext: { _ in true }, reveal: { pid, _ in reveals.append(pid)
                return true
            },
            restore: { target, _ in
                restores.append(target.token)
                return StopWindowOutcome(
                    target: target,
                    confirmedMinimized: false,
                    frame: CGRect(x: 100, y: 100, width: 400, height: 300)
                )
            }
        )
        let lifecycle = fixture.controller.serviceLifecycleManager
        await lifecycle.recoverStopWindows(lifecycle.stopWindowTargets(), deadline: 100, operations: operations)
        XCTAssertEqual(reveals, [first.pid])
        XCTAssertEqual(Set(restores), [first, second])
        XCTAssertFalse(fixture.manager.isAppHidden(first))
        XCTAssertEqual(fixture.manager.entry(for: unrelated)?.observedState.isMinimized, true)
        for token in [first, second] {
            XCTAssertNil(fixture.manager.entry(for: token)?.hiddenState)
            XCTAssertEqual(fixture.manager.entry(for: token)?.observedState.isMinimized, false)
        }
    }

    func testAnIgnoredParkedWindowIsPutBackAndKeptUntilThatWorked() async throws {
        let fixture = try Fixture()
        let lifecycle = fixture.controller.serviceLifecycleManager
        defer { lifecycle.stop() }
        let app = fixture.releasedApp()
        let (visible, parked, rejected) = (fixture.track(0), fixture.track(1), fixture.track(2))
        for token in [parked, rejected] { fixture.hide(token, reason: .workspaceInactive) }
        let current = CGRect(x: 2000, y: -100, width: 300, height: 200)
        let expected = lifecycle.stopWindowTargets().first { $0.token == parked }?.destination(for: current)
        for token in [visible, rejected] { try fixture.retire(token, ignored: token == visible) }
        XCTAssertTrue(fixture.releases.isEmpty)

        try fixture.retire(parked, ignored: true)
        await app.waitForAttempt()
        lifecycle.putBackReleasedWindow(parked)
        app.finish(failure: StopRestorationError.positionRefused.rawValue)
        await app.waitForAnswer()
        XCTAssertEqual(app.attempts.count, 1, "one try at a time")

        lifecycle.putBackReleasedWindow(parked)
        await app.waitForAttempt()
        app.finish(failure: nil)
        await app.waitForAnswer()
        lifecycle.putBackReleasedWindow(parked)
        XCTAssertTrue(lifecycle.stopWindowTargets().isEmpty)
        XCTAssertEqual(app.attempts.map(\.token), [parked, parked])
        XCTAssertEqual(app.attempts.map { $0.destination(for: current) }, [expected, expected])
        XCTAssertTrue(app.attempts.allSatisfy { $0.release != nil })
    }

    func testAReturnEndsOnceItsWindowIsManagedAgain() async throws {
        let fixture = try Fixture()
        let lifecycle = fixture.controller.serviceLifecycleManager
        defer { lifecycle.stop() }
        let app = fixture.releasedApp()
        let token = fixture.track(0)
        fixture.hide(token, reason: .workspaceInactive)
        try fixture.retire(token, ignored: true)
        let waiting = try XCTUnwrap(fixture.releases[token]?.attempt)
        fixture.readmit(0)
        app.answersAtOnce = true
        await waiting.value
        XCTAssertTrue(app.attempts.isEmpty)
        app.answersAtOnce = false

        fixture.hide(token, reason: .workspaceInactive)
        try fixture.retire(token, ignored: true)
        await app.waitForAttempt()
        app.finish(failure: StopRestorationError.positionRefused.rawValue)
        await app.waitForAnswer()
        fixture.readmit(0)
        try fixture.retire(token, ignored: false)
        XCTAssertTrue(lifecycle.stopWindowTargets().isEmpty)
    }

    func testALateAnswerDoesNotEndANewerReturn() async throws {
        let fixture = try Fixture()
        let lifecycle = fixture.controller.serviceLifecycleManager
        defer { lifecycle.stop() }
        let app = fixture.releasedApp()
        let token = fixture.track(0)
        fixture.hide(token, reason: .workspaceInactive)
        try fixture.retire(token, ignored: true)
        await app.waitForAttempt()
        fixture.readmit(0)
        fixture.hide(token, reason: .workspaceInactive)
        try fixture.retire(token, ignored: true)
        await app.waitForAttempt()

        app.finish(failure: nil)
        await app.waitForAnswer()
        XCTAssertNotNil(fixture.releases[token])
        app.finish(failure: nil)
        await app.waitForAnswer()
        XCTAssertNil(fixture.releases[token])
        XCTAssertEqual(app.cancellations, [true, false])
    }

    func testAReturnAimsAtTheDisplaysConnectedWhenItIsSent() async throws {
        let fixture = try Fixture()
        let lifecycle = fixture.controller.serviceLifecycleManager
        defer { lifecycle.stop() }
        let app = fixture.releasedApp()
        let token = fixture.track(0)
        fixture.hide(token, reason: .workspaceInactive)
        try fixture.retire(token, ignored: true)
        let other = Monitor(
            id: .init(displayId: 697), displayId: 697,
            frame: CGRect(x: 0, y: 0, width: 600, height: 500),
            visibleFrame: CGRect(x: 0, y: 0, width: 600, height: 480), hasNotch: false, name: "Other"
        )
        fixture.manager.applyMonitorConfigurationChange([other])
        await app.waitForAttempt()
        XCTAssertEqual(app.attempts.map(\.visibleFrame), [other.visibleFrame])
        XCTAssertEqual(app.attempts.first?.release?.displays, [other])
        app.finish(failure: nil)
    }

    func testQuittingTakesOverAReturnThatIsStillWaiting() async throws {
        let fixture = try Fixture()
        let lifecycle = fixture.controller.serviceLifecycleManager
        defer { lifecycle.stop() }
        let app = fixture.releasedApp()
        let (sent, unsent) = (fixture.track(0), fixture.track(1))
        for token in [sent, unsent] { fixture.hide(token, reason: .workspaceInactive) }
        try fixture.retire(sent, ignored: true)
        await app.waitForAttempt()
        try fixture.retire(unsent, ignored: true)
        let waiting = try XCTUnwrap(fixture.releases[unsent]?.attempt)
        XCTAssertEqual(Set(lifecycle.stopWindowTargets().map(\.token)), [sent, unsent])
        app.answersAtOnce = true
        await waiting.value
        app.finish(failure: StopRestorationError.positionRefused.rawValue)
        await app.waitForAnswer()
        XCTAssertEqual(app.attempts.map(\.token), [sent])
        XCTAssertEqual(app.cancellations, [true])
    }

    func testARememberedParkTargetCountsEvenBeforeItIsVerified() throws {
        let fixture = try Fixture()
        defer { fixture.controller.serviceLifecycleManager.stop() }
        let token = fixture.track(0)
        fixture.hide(token, reason: .workspaceInactive)
        let entry = try XCTUnwrap(fixture.manager.entry(for: token))
        let parked = CGRect(x: 999, y: 300, width: 300, height: 200)
        fixture.controller.axManager.markParkPending(AXFrameApplicationTarget(
            pid: token.pid, window: try XCTUnwrap(entry.axRef), frame: parked
        ))
        XCTAssertNil(fixture.controller.axManager.verifiedParkFrame(for: token.windowId))
        XCTAssertEqual(fixture.controller.serviceLifecycleManager.parkedWindow(entry)?.parkedFrame, parked)
    }

    func testQuittingUnhidesAnAppOnlyForWindowsOmniWMStillManages() async throws {
        for managesOne in [false, true] {
            let fixture = try Fixture()
            let lifecycle = fixture.controller.serviceLifecycleManager
            defer { lifecycle.stop() }
            let (ignored, managed) = (fixture.track(0), fixture.track(1))
            fixture.hide(ignored, reason: .workspaceInactive)
            if managesOne { fixture.hide(managed, reason: .workspaceInactive) }
            try fixture.retire(ignored, ignored: true)
            var reveals = 0
            var restores: Set<WindowToken> = []
            await lifecycle.recoverStopWindows(
                lifecycle.stopWindowTargets(), deadline: 100,
                operations: StopRecoveryOperations(
                    hasContext: { _ in true },
                    reveal: { _, _ in
                        reveals += 1
                        return true
                    },
                    restore: { target, _ in
                        restores.insert(target.token)
                        return StopWindowOutcome(target: target)
                    }
                )
            )
            XCTAssertEqual(reveals, managesOne ? 1 : 0)
            XCTAssertEqual(restores, managesOne ? [ignored, managed] : [ignored])
            XCTAssertTrue(fixture.releases.isEmpty)
        }
    }

    func testMissingContextOrRefusedAppLeavesParkingStateIntact() async throws {
        for hasContext in [false, true] {
            let fixture = try Fixture()
            defer { fixture.controller.serviceLifecycleManager.stop() }
            let token = fixture.track(0)
            fixture.hide(token, reason: .scratchpad)
            var revealCount = 0
            let operations = StopRecoveryOperations(
                hasContext: { _ in hasContext },
                reveal: { _, _ in revealCount += 1
                    return !hasContext
                },
                restore: { target, _ in XCTFail("Must not move without native reveal")
                    return StopWindowOutcome(target: target)
                }
            )
            let lifecycle = fixture.controller.serviceLifecycleManager
            await lifecycle.recoverStopWindows(lifecycle.stopWindowTargets(), deadline: 100, operations: operations)
            XCTAssertNotNil(fixture.manager.entry(for: token)?.hiddenState)
            XCTAssertEqual(revealCount, 1)
        }
    }

    @MainActor
    private final class ReleasedApp {
        var answersAtOnce = false
        private(set) var attempts: [StopWindowTarget] = []
        private(set) var cancellations: [Bool] = []
        private var answers: [CheckedContinuation<String?, Never>] = []
        private var attempt = XCTestExpectation(description: "a window is sent back")
        private var answer = XCTestExpectation(description: "the app has answered")

        func putBack(_ target: StopWindowTarget) async -> StopWindowOutcome {
            attempts.append(target)
            attempt.fulfill()
            let failure = answersAtOnce ? nil : await withCheckedContinuation { answers.append($0) }
            cancellations.append(Task.isCancelled)
            answer.fulfill()
            return StopWindowOutcome(target: target, failure: failure)
        }

        func finish(failure: String?) {
            guard !answers.isEmpty else { return XCTFail("no window was sent back") }
            answers.removeFirst().resume(returning: failure)
        }

        func waitForAttempt() async {
            await wait(for: attempt)
            attempt = XCTestExpectation(description: attempt.expectationDescription)
        }

        func waitForAnswer() async {
            await wait(for: answer)
            answer = XCTestExpectation(description: answer.expectationDescription)
        }

        private func wait(for event: XCTestExpectation) async {
            let result = await XCTWaiter.fulfillment(of: [event], timeout: failureBound)
            XCTAssertEqual(result, .completed, event.expectationDescription)
        }
    }

    @MainActor
    private final class Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StopWindowRecovery")
        let monitor = Monitor(
            id: .init(displayId: 696), displayId: 696,
            frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
            visibleFrame: CGRect(x: 0, y: 40, width: 1000, height: 720), hasNotch: false, name: "Recovery"
        )
        let workspace: WorkspaceDescriptor.ID
        var manager: WorkspaceManager {
            controller.workspaceManager
        }

        init() throws {
            controller.workspaceManager.applyMonitorConfigurationChange([monitor])
            workspace = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
                named: "91",
                layoutType: .niri,
                controller: controller
            ))
            controller.layoutRefreshController.fastFrameProvider = { _, _ in CGRect(
                x: 100,
                y: 100,
                width: 300,
                height: 200
            ) }
        }

        func token(_ index: Int) -> WindowToken {
            WindowToken(pid: 696_011, windowId: 696_020 + index)
        }

        func track(_ index: Int) -> WindowToken {
            let token = token(index)
            _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
            return token
        }

        func hidden(_ reason: HiddenReason) -> HiddenState {
            HiddenState(
                proportionalPosition: CGPoint(x: 0.5, y: 0.5),
                referenceMonitorId: .init(displayId: 999),
                reason: reason
            )
        }

        func hide(_ token: WindowToken, reason: HiddenReason) {
            manager.setHiddenState(hidden(reason), for: token)
        }

        var releases: [WindowToken: ReleasedWindows.Release] {
            controller.axEventHandler.releasedWindows.releases
        }

        func releasedApp() -> ReleasedApp {
            let app = ReleasedApp()
            controller.axEventHandler.releasedWindows.putBack = { await app.putBack($0) }
            return app
        }

        func readmit(_ index: Int) {
            controller.axEventHandler.finishAdmissionRetryAfterTracking(windowId: UInt32(track(index).windowId))
        }

        func retire(_ token: WindowToken, ignored: Bool) throws {
            controller.axEventHandler.retireManagedWindowAfterDecisionRejection(
                try XCTUnwrap(manager.entry(for: token)), ignored: ignored
            )
            XCTAssertNil(manager.entry(for: token))
        }
    }
}
