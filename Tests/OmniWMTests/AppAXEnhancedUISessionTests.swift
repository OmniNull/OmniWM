// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
@testable import OmniWM
import QuartzCore
import Synchronization
import XCTest

private let animationTicks = 12
private let managedWindowId = 410_301
private let otherWindowId = 410_302
private let display: CGDirectDisplayID = 410_401
private let otherDisplay: CGDirectDisplayID = 410_402
private let baseFrame = CGRect(x: 10, y: 20, width: 300, height: 200)

@MainActor
final class AppAXEnhancedUISessionTests: XCTestCase {
    func testHoldDisablesEnhancedUIOnceAndSettlingRestoresIt() {
        let app = SimulatedApp(pid: 410_311, isEnabled: true)
        let session = app.makeSession()
        let metrics = AppAXContextRuntimeMetrics.shared
        metrics.beginCapture()
        defer { metrics.endCapture() }

        for _ in 0 ..< animationTicks {
            write(to: app, through: session, holding: true)
            XCTAssertFalse(app.isEnabled)
        }
        XCTAssertEqual(app.calls, [.read, .write(false)])

        write(to: app, through: session, holding: false)
        XCTAssertTrue(app.isEnabled)
        XCTAssertEqual(app.calls, [.read, .write(false), .write(true)])
        XCTAssertFalse(session.restoreNow())

        write(to: app, through: session, holding: true)
        XCTAssertFalse(app.isEnabled)
        XCTAssertEqual(app.calls, [.read, .write(false), .write(true), .write(false)])
        XCTAssertEqual(metrics.snapshot().enhancedUICalls, UInt64(app.calls.count))
    }

    func testSkippedBatchesMakeNoCallsWhenNothingIsOwed() {
        for holding in [false, true] {
            for skip in Skip.allCases {
                let app = SimulatedApp(pid: 410_312, isEnabled: true)
                let reasons = write(to: app, through: app.makeSession(), holding: holding, skipping: skip)
                XCTAssertEqual(reasons, [skip.failureReason])
                XCTAssertTrue(app.calls.isEmpty, "\(skip) holding=\(holding)")
            }
        }
    }

    func testSkippedSettlingBatchStillRestoresEnhancedUI() {
        for skip in Skip.allCases {
            let app = SimulatedApp(pid: 410_313, isEnabled: true)
            let session = app.makeSession()
            write(to: app, through: session, holding: true)
            write(to: app, through: session, holding: true, skipping: skip)
            XCTAssertEqual(app.calls, [.read, .write(false)], "\(skip)")

            write(to: app, through: session, holding: false, skipping: skip)

            XCTAssertTrue(app.isEnabled, "\(skip)")
            XCTAssertEqual(app.calls, [.read, .write(false), .write(true)], "\(skip)")
        }
    }

    func testChangeAppliedDespiteAnErrorIsHeldAndRestored() {
        for error: AXError in [.notImplemented, .attributeUnsupported, .failure] {
            let app = SimulatedApp(pid: 410_314, isEnabled: true)
            app.respond(applying: true, returning: error)
            let session = app.makeSession()
            write(to: app, through: session, holding: true)
            let callsAfterFirstTick = app.calls
            for _ in 1 ..< animationTicks {
                write(to: app, through: session, holding: true)
            }
            XCTAssertFalse(app.isEnabled)
            XCTAssertEqual(app.calls, callsAfterFirstTick)

            write(to: app, through: session, holding: false)
            XCTAssertTrue(app.isEnabled)
            XCTAssertEqual(app.writes, [false, true])
            XCTAssertTrue(session.restoreNow())
            XCTAssertFalse(session.restoreNow())
        }
    }

    func testBatchesOutsideAHoldNeverReadBack() {
        let app = SimulatedApp(pid: 410_320, isEnabled: true)
        app.respond(applying: true, returning: .notImplemented)
        let session = app.makeSession()
        for _ in 0 ..< animationTicks {
            write(to: app, through: session, holding: false)
            XCTAssertTrue(app.isEnabled)
        }
        XCTAssertEqual(app.calls.filter { $0 == .read }, [.read])
        XCTAssertEqual(app.writes.count, 2 * animationTicks)
    }

    func testRefusedDisableIsRetriedUntilItTakesEffect() {
        let app = SimulatedApp(pid: 410_315, isEnabled: true)
        let session = app.makeSession()
        app.respond(applying: false, returning: .failure)
        write(to: app, through: session, holding: true)
        XCTAssertTrue(app.isEnabled)
        XCTAssertEqual(app.writes, [false])

        app.respond(applying: true, returning: .success)
        write(to: app, through: session, holding: true)
        XCTAssertFalse(app.isEnabled)
        write(to: app, through: session, holding: true)
        XCTAssertEqual(app.writes, [false, false])

        app.activate()
        app.respond(applying: false, returning: .failure)
        write(to: app, through: session, holding: true)
        XCTAssertTrue(app.isEnabled)
        XCTAssertEqual(app.writes, [false, false, false])

        app.respond(applying: true, returning: .success)
        write(to: app, through: session, holding: true)
        XCTAssertFalse(app.isEnabled)
        write(to: app, through: session, holding: true)
        XCTAssertEqual(app.writes, [false, false, false, false])

        write(to: app, through: session, holding: false)
        XCTAssertTrue(app.isEnabled)
        XCTAssertEqual(app.writes, [false, false, false, false, true])
    }

    func testTimedOutCallsAreNotReadBackAndStayOwed() {
        for applied in [false, true] {
            let app = SimulatedApp(pid: 410_316, isEnabled: true)
            let session = app.makeSession()
            app.respond(applying: applied, returning: .cannotComplete)
            write(to: app, through: session, holding: true)
            XCTAssertEqual(app.calls, [.read, .write(false)])

            app.respond(applying: true, returning: .success)
            write(to: app, through: session, holding: true)
            write(to: app, through: session, holding: true)
            XCTAssertFalse(app.isEnabled)
            XCTAssertEqual(app.calls, [.read, .write(false), .write(false)])

            app.respond(applying: applied, returning: .cannotComplete)
            write(to: app, through: session, holding: false)
            XCTAssertEqual(app.calls, [.read, .write(false), .write(false), .write(true)])

            app.respond(applying: true, returning: .success)
            XCTAssertTrue(session.restoreNow())
            XCTAssertTrue(app.isEnabled)
            XCTAssertFalse(session.restoreNow())
            XCTAssertEqual(app.calls, [.read, .write(false), .write(false), .write(true), .write(true)])
        }
    }

    func testFailedRestoreStaysOwedUntilItTakesEffect() {
        let app = SimulatedApp(pid: 410_317, isEnabled: true)
        let session = app.makeSession()
        write(to: app, through: session, holding: true)

        app.respond(applying: false, returning: .failure)
        write(to: app, through: session, holding: false)
        XCTAssertFalse(app.isEnabled)
        XCTAssertFalse(session.restoreNow())
        XCTAssertEqual(app.writes, [false, true, true])

        app.respond(applying: true, returning: .success)
        XCTAssertTrue(session.restoreNow())
        XCTAssertTrue(app.isEnabled)
        XCTAssertFalse(session.restoreNow())
        XCTAssertEqual(app.writes, [false, true, true, true])
    }

    func testEveryLaterBatchPaysAnOwedRestore() {
        let laterBatches: [Skip?] = [nil, .stale, .suppressed, .cancelled]
        for skip in laterBatches {
            let app = SimulatedApp(pid: 410_318, isEnabled: true)
            let session = app.makeSession()
            write(to: app, through: session, holding: true)
            app.respond(applying: false, returning: .failure)
            write(to: app, through: session, holding: false)
            XCTAssertFalse(app.isEnabled)

            app.respond(applying: true, returning: .success)
            write(to: app, through: session, holding: false, skipping: skip)

            XCTAssertTrue(app.isEnabled)
            XCTAssertFalse(session.restoreNow())
        }
    }

    func testDisabledAppIsReadOnceUntilItsCachedAnswerExpires() {
        let app = SimulatedApp(pid: 410_319, isEnabled: false)
        let session = app.makeSession()
        for _ in 0 ..< animationTicks {
            write(to: app, through: session, holding: true)
        }
        write(to: app, through: session, holding: false)
        XCTAssertEqual(app.calls, [.read])

        app.turnOn()
        write(to: app, through: session, holding: true)
        XCTAssertEqual(app.calls, [.read])

        app.clock.advance(by: LockedEnhancedUIStateMap.disabledStateLifetime)
        write(to: app, through: session, holding: true)
        XCTAssertFalse(app.isEnabled)
        XCTAssertEqual(app.calls, [.read, .read, .write(false)])
    }
}

extension AppAXEnhancedUISessionTests {
    func testActivationDuringTheReadIsNotCached() {
        let app = SimulatedApp(pid: 410_321, isEnabled: false)
        let session = app.makeSession()
        app.interruptNextRead { app.activate() }

        write(to: app, through: session, holding: true)
        XCTAssertTrue(app.isEnabled)
        XCTAssertEqual(app.calls, [.read])
        XCTAssertNil(app.cache.state(for: app.pid))

        write(to: app, through: session, holding: true)
        XCTAssertFalse(app.isEnabled)
        XCTAssertEqual(app.calls, [.read, .read, .write(false)])
    }

    func testActivationDuringAHoldDisablesEnhancedUIOnceMore() {
        let app = SimulatedApp(pid: 410_322, isEnabled: true)
        let session = app.makeSession()
        write(to: app, through: session, holding: true)
        app.activate()
        XCTAssertTrue(app.isEnabled)

        write(to: app, through: session, holding: true)
        XCTAssertFalse(app.isEnabled)
        write(to: app, through: session, holding: true)
        XCTAssertEqual(app.calls, [.read, .write(false), .write(false)])

        XCTAssertTrue(session.restoreNow())
        XCTAssertTrue(app.isEnabled)
        XCTAssertFalse(session.restoreNow())
        XCTAssertEqual(app.calls, [.read, .write(false), .write(false), .write(true)])
    }

    func testActivationDuringMotionRechecksDisabledAnswerBeforeNextWrite() {
        let app = SimulatedApp(pid: pid_t(managedWindowId), isEnabled: false)
        let session = app.makeSession()
        write(to: app, through: session, holding: true)
        XCTAssertEqual(app.calls, [.read])
        app.activate()
        XCTAssertTrue(app.isEnabled)

        for _ in 0 ..< animationTicks {
            write(to: app, through: session, holding: true)
            XCTAssertFalse(app.isEnabled)
        }
        XCTAssertEqual(app.calls, [.read, .read, .write(false)])

        write(to: app, through: session, holding: false)
        XCTAssertEqual(app.calls, [.read, .read, .write(false), .write(true)])
        XCTAssertTrue(app.isEnabled)
    }

    func testMotionDoesNotExtendTheDisabledLifetimeAcrossActivation() {
        let app = SimulatedApp(pid: 410_328, isEnabled: false)
        let session = app.makeSession()
        write(to: app, through: session, holding: true)
        app.activate()
        app.clock.advance(by: LockedEnhancedUIStateMap.disabledStateLifetime)

        write(to: app, through: session, holding: true)

        XCTAssertEqual(app.calls, [.read, .read, .write(false)])
        XCTAssertTrue(session.restoreNow())
        XCTAssertTrue(app.isEnabled)
    }

    func testLinkEndWithoutSettlingWriteDoesNotCarryAnInvalidatedAnswerIntoAnotherSwipe() {
        let app = SimulatedApp(pid: 410_330, isEnabled: false)
        withContext(for: app) { context in
            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)
            app.activate()
            context.endAnimation(on: display)
            finishQueuedWork()

            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)

            XCTAssertEqual(app.calls, [.read, .read, .write(false)])
            context.endAnimation(on: display)
            finishQueuedWork()
            XCTAssertTrue(app.isEnabled)
        }
    }

    func testNewHoldRechecksDisabledAnswerWhenItCancelsTheQueuedRestore() {
        let app = SimulatedApp(pid: 410_351, isEnabled: false)
        withContext(for: app) { context in
            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)
            context.endAnimation(on: display)
            app.activate()
            let next = sendFrame(for: app, to: context, animatedOn: display)
            wait(for: [next], timeout: failureBound)

            XCTAssertEqual(app.calls, [.read, .read, .write(false)])
            context.endAnimation(on: display)
            finishQueuedWork()
            XCTAssertTrue(app.isEnabled)
        }
    }

    func testFailedReadAtStartOfMotionRetriesOnTheNextFrame() {
        let app = SimulatedApp(pid: 410_352, isEnabled: false)
        let session = app.makeSession()
        write(to: app, through: session, holding: false)
        app.activate()
        app.failNextRead()

        write(to: app, through: session, holding: true)
        XCTAssertEqual(app.calls, [.read, .read])
        write(to: app, through: session, holding: true)

        XCTAssertEqual(app.calls, [.read, .read, .read, .write(false)])
        XCTAssertTrue(session.restoreNow())
    }

    func testActivationBetweenAnimationsRechecksBeforeTheFirstFrame() {
        let app = SimulatedApp(pid: 410_329, isEnabled: false)
        let session = app.makeSession()
        write(to: app, through: session, holding: true)
        write(to: app, through: session, holding: false)
        app.activate()

        write(to: app, through: session, holding: true)

        XCTAssertEqual(app.calls, [.read, .read, .write(false)])
        XCTAssertTrue(session.restoreNow())
    }

    func testActivationReprobesACachedDisabledAnswer() {
        let app = SimulatedApp(pid: 410_323, isEnabled: false)
        let session = app.makeSession()
        XCTAssertFalse(session.acquire(pid: app.pid, tracing: false).wasEnabled)
        XCTAssertFalse(session.acquire(pid: app.pid, tracing: false).wasEnabled)
        XCTAssertEqual(app.calls, [.read])

        app.activate()

        XCTAssertTrue(session.acquire(pid: app.pid, tracing: false).wasEnabled)
        XCTAssertEqual(app.calls, [.read, .read, .write(false)])
        XCTAssertEqual(app.cache.state(for: app.pid), true)
    }

    func testActivationForgetsOnlyTheActivatedAppsDisabledAnswer() {
        let clock = CacheClock()
        let cache = LockedEnhancedUIStateMap(clock: { clock.now })
        let activatedPid = pid_t(410_324)
        let enabledPid = pid_t(410_325)
        let untouchedPid = pid_t(410_326)
        cache.store(false, for: activatedPid)
        cache.store(true, for: enabledPid)
        cache.store(false, for: untouchedPid)

        cache.invalidateDisabled(activatedPid)
        cache.invalidateDisabled(enabledPid)

        XCTAssertNil(cache.state(for: activatedPid))
        XCTAssertEqual(cache.state(for: enabledPid), true)
        XCTAssertEqual(cache.state(for: untouchedPid), false)
    }

    func testActivationNotificationReachesTheSharedCache() {
        let cache = LockedEnhancedUIStateMap.shared
        let activatedApp = NSRunningApplication.current
        let pid = activatedApp.processIdentifier
        var observation = WorkspaceEventObservation()
        observation.setupAppActivationObserver()
        defer {
            observation.stop()
            cache.invalidate(pid)
        }
        let activationBefore = cache.observation(for: pid).activation

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification,
            object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: activatedApp]
        )
        let delivered = expectation(description: "Activation observers ran")
        OperationQueue.main.addOperation { delivered.fulfill() }
        wait(for: [delivered], timeout: failureBound)

        XCTAssertNotEqual(cache.observation(for: pid).activation, activationBefore)
    }
}

extension AppAXEnhancedUISessionTests {
    func testOnlyTheLastDisplayToWriteCanEndTheHold() {
        let app = SimulatedApp(pid: 410_331, isEnabled: true)
        let delivery = AppAXFrameDelivery()
        defer { delivery.shutdown() }
        enqueueFrame(for: app, in: delivery, animatedOn: display)
        enqueueFrame(for: app, in: delivery, animatedOn: otherDisplay)

        XCTAssertFalse(delivery.endAnimation(on: display))
        XCTAssertEqual(delivery.animationDisplay, otherDisplay)
        XCTAssertTrue(delivery.endAnimation(on: otherDisplay))
        XCTAssertNil(delivery.animationDisplay)
        XCTAssertFalse(delivery.endAnimation(on: otherDisplay))
    }

    func testSettlingParkingAndShutdownClearTheAnimationDisplay() {
        let app = SimulatedApp(pid: 410_332, isEnabled: true)
        let delivery = AppAXFrameDelivery()
        let endings: [(name: String, end: () -> Void)] = [
            ("settling write", { self.enqueueFrame(for: app, in: delivery, animatedOn: nil) }),
            ("park", {
                _ = delivery.enqueueParkFrames([self.frameRequest(for: app)], callbackGeneration: 0) { _ in }
            }),
            ("shutdown", { delivery.shutdown() })
        ]
        for ending in endings {
            enqueueFrame(for: app, in: delivery, animatedOn: display)
            XCTAssertEqual(delivery.animationDisplay, display, ending.name)
            ending.end()
            XCTAssertNil(delivery.animationDisplay, ending.name)
        }
    }

    func testLinkEndRestoresBehindTheBatchInFlight() {
        let app = SimulatedApp(pid: 410_333, isEnabled: true)
        withContext(for: app) { context in
            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)
            context.endAnimation(on: otherDisplay)
            finishQueuedWork()
            XCTAssertFalse(app.isEnabled)
            XCTAssertEqual(app.calls, [.read, .write(false)])

            let inFlight = sendFrame(for: app, to: context, animatedOn: display)
            context.endAnimation(on: display)
            wait(for: [inFlight], timeout: failureBound)
            finishQueuedWork()
            XCTAssertTrue(app.isEnabled)
            XCTAssertEqual(app.calls, [.read, .write(false), .write(true)])
        }
    }

    func testActivationWithoutARestoreFailureSchedulesNoWorkerJob() {
        let app = SimulatedApp(pid: 410_346, isEnabled: true)
        withContext(for: app) { context in
            XCTAssertFalse(context.restoreEnhancedUIIfIdle())
            finishQueuedWork()
            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)
            context.endAnimation(on: display)
            finishQueuedWork()
            XCTAssertTrue(app.isEnabled)
            XCTAssertFalse(context.restoreEnhancedUIIfIdle())
            finishQueuedWork()
            XCTAssertEqual(app.writes, [false, true])
        }
    }

    func testActivationDuringAnUnfinishedRestoreRetriesAfterItFails() async throws {
        let app = SimulatedApp(pid: 410_347, isEnabled: true)
        let context = try await makeRegisteredContext(pid: app.pid)
        defer { context.destroy() }
        let worker = try XCTUnwrap(context.axThread)
        let session = context.axApp
        let restore = context.enhancedUIRestore
        try await worker.runInLoop(timeout: .seconds(failureBound)) { _ in
            session.value = app.makeSession(restore: restore)
        }
        let held = sendFrame(for: app, to: context, animatedOn: display)
        await fulfillment(of: [held], timeout: failureBound)
        XCTAssertEqual(app.writes, [false])

        let writing = expectation(description: "Restore write started")
        let resume = DispatchSemaphore(value: 0)
        defer { resume.signal() }
        app.respond(applying: false, returning: .cannotComplete)
        app.interruptNextWrite {
            writing.fulfill()
            resume.wait()
        }
        context.endAnimation(on: display)
        guard await XCTWaiter.fulfillment(of: [writing], timeout: failureBound) == .completed else {
            XCTFail("The link-end restore did not start")
            return
        }
        XCTAssertTrue(context.restoreEnhancedUIIfIdle())
        app.respond(applying: true, returning: .success)
        resume.signal()
        let restored = try await worker.runInLoop(timeout: .seconds(failureBound)) { _ in app.isEnabled }
        XCTAssertTrue(restored)
        XCTAssertEqual(app.writes, [false, true, true])
        XCTAssertFalse(context.restoreEnhancedUIIfIdle())
    }

    func testActivationRetriesAFailedLinkEndRestoreWithoutAnotherFrame() {
        let app = SimulatedApp(pid: 410_344, isEnabled: true)
        withContext(for: app) { context in
            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)
            XCTAssertFalse(context.restoreEnhancedUIIfIdle())
            finishQueuedWork()
            XCTAssertEqual(app.writes, [false])

            app.respond(applying: false, returning: .cannotComplete)
            context.endAnimation(on: display)
            finishQueuedWork()
            XCTAssertFalse(app.isEnabled)
            XCTAssertEqual(app.writes, [false, true])

            app.respond(applying: true, returning: .success)
            XCTAssertTrue(context.restoreEnhancedUIIfIdle())
            context.restoreEnhancedUIIfIdle()
            finishQueuedWork()
            XCTAssertTrue(app.isEnabled)
            XCTAssertEqual(app.writes, [false, true, true])
            XCTAssertFalse(context.restoreEnhancedUIIfIdle())
            finishQueuedWork()
        }
    }

    func testQueuedRestoreDoesNotInterruptANewHoldOnAnotherDisplay() {
        let app = SimulatedApp(pid: 410_345, isEnabled: true)
        withContext(for: app) { context in
            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)
            context.endAnimation(on: display)
            context.restoreEnhancedUIIfIdle()
            let next = sendFrame(for: app, to: context, animatedOn: otherDisplay)
            wait(for: [next], timeout: failureBound)
            XCTAssertEqual(app.writes, [false])

            context.endAnimation(on: otherDisplay)
            finishQueuedWork()
            XCTAssertEqual(app.writes, [false, true])
        }
    }

    func testFramePendingWhenTheLinkEndsDoesNotHold() {
        let app = SimulatedApp(pid: 410_334, isEnabled: true)
        withContext(for: app) { context in
            let inFlight = sendFrame(for: app, to: context, animatedOn: display)
            let pending = sendFrame(for: app, windowId: otherWindowId, to: context, animatedOn: display)
            context.endAnimation(on: display)
            wait(for: [inFlight, pending], timeout: failureBound)
            finishQueuedWork()

            XCTAssertTrue(app.isEnabled)
            XCTAssertEqual(app.writes, [false, true, false, true])
        }
    }

    func testParkingDuringAHoldRestoresEnhancedUI() {
        let app = SimulatedApp(pid: 410_335, isEnabled: true)
        withContext(for: app) { context in
            let animated = sendFrame(for: app, to: context, animatedOn: display)
            let parked = expectation(description: "Park delivered")
            context.setParkFramesBatch([frameRequest(for: app, windowId: otherWindowId)]) { _ in parked.fulfill() }
            context.endAnimation(on: display)
            wait(for: [animated, parked], timeout: failureBound)
            finishQueuedWork()

            XCTAssertTrue(app.isEnabled)
            XCTAssertEqual(app.calls, [.read, .write(false), .write(true)])
        }
    }

    func testWindowHiddenAsItSettlesStillRestoresEnhancedUI() {
        let app = SimulatedApp(pid: 410_336, isEnabled: true)
        withContext(for: app) { context in
            wait(for: [sendFrame(for: app, to: context, animatedOn: display)], timeout: failureBound)
            XCTAssertFalse(app.isEnabled)

            let settled = sendFrame(for: app, to: context, animatedOn: nil)
            context.setWindowNativeSuppressed(true, for: managedWindowId)
            context.endAnimation(on: display)
            wait(for: [settled], timeout: failureBound)
            finishQueuedWork()

            XCTAssertTrue(app.isEnabled)
            XCTAssertEqual(app.calls, [.read, .write(false), .write(true)])
        }
    }

    func testStoppingTheWorkerRestoresAHeldApp() {
        let app = SimulatedApp(pid: 410_337, isEnabled: true)
        let stopped = expectation(description: "Worker stopped")
        Thread.detachNewThread {
            $appThreadToken.withValue(AppThreadToken(pid: app.pid)) {
                let session = ThreadGuardedValue(app.makeSession())
                _ = session.value.acquire(pid: app.pid, tracing: false)
                AppAXContextShutdown(
                    state: AppAXWindowOperationState(
                        windows: ThreadGuardedValue([:]),
                        windowBindingEpoch: LockedGenerationEpoch(),
                        axObserver: ThreadGuardedValue(nil),
                        subscribedWindows: ThreadGuardedValue([:]),
                        pendingNotificationRemovals: ThreadGuardedValue([])
                    ),
                    axApp: session,
                    focusedWindowObserver: ThreadGuardedValue(nil)
                ).perform()
            }
            stopped.fulfill()
        }
        wait(for: [stopped], timeout: failureBound)

        XCTAssertTrue(app.isEnabled)
        XCTAssertEqual(app.calls, [.read, .write(false), .write(true)])
    }
}

extension AppAXEnhancedUISessionTests {
    func testEveryWayADisplayLinkEndsReleasesItsHold() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "EnhancedUILinkEnd")
        let refresh = controller.layoutRefreshController
        let context = try await makeRegisteredContext(pid: 410_341)
        defer { context.destroy() }
        let endings: [(name: String, end: () -> Void)] = [
            ("idle", { refresh.stopDisplayLinkIfIdle(for: display) }),
            ("reset", { refresh.resetDisplayLinkAndAnimationState() }),
            ("disconnect", { refresh.cleanupForMonitorDisconnect(displayId: display, migrateAnimations: false) })
        ]

        for (step, ending) in endings.enumerated() {
            startLink(on: display, in: controller)
            startLink(on: otherDisplay, in: controller)
            applyFrame(step: step, to: context, isAnimationTick: true, on: display, controller: controller)
            refresh.stopDisplayLinkIfIdle(for: otherDisplay)
            XCTAssertNil(refresh.layoutState.displayLinksByDisplay[otherDisplay], ending.name)
            XCTAssertEqual(context.frameDelivery.animationDisplay, display, ending.name)

            ending.end()

            XCTAssertNil(refresh.layoutState.displayLinksByDisplay[display], ending.name)
            XCTAssertNil(context.frameDelivery.animationDisplay, ending.name)
        }
    }

    func testRelayoutHoldsEnhancedUIOnlyWhileTheSameViewportIsMoving() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "EnhancedUIRelayout")
        let context = try await makeRegisteredContext(pid: 410_343)
        defer { context.destroy() }
        let workspace = WorkspaceDescriptor.ID()
        let refresh = controller.layoutRefreshController
        let driver = controller.workspaceManager.animationDriver
        startLink(on: display, in: controller)
        _ = refresh.niriHandler.registerScrollAnimation(workspace, on: display)
        defer { refresh.stopScrollAnimation(for: display) }
        _ = driver.beginGesture(in: workspace, isTrackpad: true)

        applyFrame(step: 0, to: context, isAnimationTick: true, on: display, in: workspace, controller: controller)
        XCTAssertEqual(context.frameDelivery.animationDisplay, display)
        applyFrame(step: 1, to: context, isAnimationTick: false, on: display, in: workspace, controller: controller)
        XCTAssertEqual(context.frameDelivery.animationDisplay, display)

        let other = WorkspaceDescriptor.ID()
        _ = driver.beginGesture(in: other, isTrackpad: true)
        applyFrame(step: 2, to: context, isAnimationTick: false, on: display, in: other, controller: controller)
        XCTAssertNil(context.frameDelivery.animationDisplay)

        driver.removeMotions(for: [workspace, other])
        applyFrame(step: 3, to: context, isAnimationTick: false, on: display, in: workspace, controller: controller)
        XCTAssertNil(context.frameDelivery.animationDisplay)
    }

    func testForwardRelayoutSkipsReadbackOnlyDuringLiveUnsettledMotion() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "ForwardNavigation")
        let workspace = WorkspaceDescriptor.ID()
        let refresh = controller.layoutRefreshController
        let driver = controller.workspaceManager.animationDriver
        startLink(on: display, in: controller)
        _ = refresh.niriHandler.registerScrollAnimation(workspace, on: display)
        defer { refresh.stopScrollAnimation(for: display) }
        driver.reconcileViewportCommit(
            workspaceId: workspace, previous: ViewportState(), next: ViewportState(viewOffset: baseFrame.width),
            transition: OffsetTransition(kind: .navigationSpring(.niriHorizontalViewMovement)), at: 0
        )

        func verifiesWrite(
            pid: pid_t, forwardOnly: Bool, settling: Bool = false, livePosition: CGPoint? = nil
        ) async throws -> Bool {
            let context = try await makeRegisteredContext(pid: pid)
            defer { context.destroy() }
            let token = WindowToken(pid: pid, windowId: managedWindowId)
            controller.axManager.workspaceFrameSettlements = settling ? [AXFrameSettlement(tokens: [token])] : []
            controller.axManager.confirmFrameWrite(
                for: managedWindowId, frame: baseFrame.offsetBy(dx: -baseFrame.width, dy: 0)
            )
            if let livePosition {
                controller.axManager.recordSkyLightMove(windowId: managedWindowId, origin: livePosition)
            }
            let target = AXFrameApplicationTarget(
                pid: pid, window: window(managedWindowId, pid: pid), frame: baseFrame, components: .position
            )
            LayoutDiffExecutor.applyFrameUpdates(
                [target], isAnimationTick: false, onlyForwardNavigationSamples: forwardOnly,
                displayId: display, workspaceId: workspace, refreshController: refresh, controller: controller
            )
            return try XCTUnwrap(context.frameDelivery.inFlightFrameWrite(for: managedWindowId)).verify
        }

        let forward = try await verifiesWrite(pid: 410_344, forwardOnly: true)
        XCTAssertFalse(forward)
        let mixed = try await verifiesWrite(pid: 410_345, forwardOnly: false)
        XCTAssertTrue(mixed)
        let live = try await verifiesWrite(pid: 410_348, forwardOnly: true, livePosition: baseFrame.origin)
        XCTAssertTrue(live)
        let settling = try await verifiesWrite(pid: 410_346, forwardOnly: true, settling: true)
        XCTAssertTrue(settling)
        driver.removeMotions(for: [workspace])
        let stopped = try await verifiesWrite(pid: 410_347, forwardOnly: true)
        XCTAssertTrue(stopped)
    }

    func testSettlingWritesAndTicksWithoutALiveLinkReleaseTheHold() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "EnhancedUIHoldGate")
        let context = try await makeRegisteredContext(pid: 410_342)
        defer { context.destroy() }
        startLink(on: display, in: controller)
        let endings: [(name: String, isTick: Bool, isResize: Bool, display: CGDirectDisplayID?)] = [
            ("settling write", false, false, display),
            ("mouse resize", false, true, display),
            ("tick without a live link", true, false, otherDisplay),
            ("tick without a display", true, false, nil)
        ]

        for (index, ending) in endings.enumerated() {
            applyFrame(step: index * 2, to: context, isAnimationTick: true, on: display, controller: controller)
            XCTAssertEqual(context.frameDelivery.animationDisplay, display, ending.name)
            applyFrame(
                step: index * 2 + 1,
                to: context,
                isAnimationTick: ending.isTick,
                isInteractiveResize: ending.isResize,
                on: ending.display,
                controller: controller
            )
            XCTAssertNil(context.frameDelivery.animationDisplay, ending.name)
        }
        controller.layoutRefreshController.stopDisplayLinkIfIdle(for: display)
    }
}

extension AppAXEnhancedUISessionTests {
    @discardableResult
    private func write(
        to app: SimulatedApp,
        through session: AppAXEnhancedUISession,
        holding: Bool,
        skipping skip: Skip? = nil
    ) -> [AXFrameWriteFailureReason?] {
        let generations = LockedWindowGenerationMap()
        let suppression = LockedWindowIdSet()
        let request = AppAXFrameWriteRequest(
            requestId: 1,
            pid: app.pid,
            windowId: managedWindowId,
            expectedWindow: window(managedWindowId, pid: app.pid),
            frame: baseFrame,
            currentFrameHint: nil,
            generation: generations.nextGeneration(for: managedWindowId),
            verify: !holding
        )
        switch skip {
        case .stale?: generations.invalidateAndRemove(managedWindowId)
        case .suppressed?: suppression.insert(managedWindowId)
        case .cancelled?,
             nil: break
        }
        return AppAXFrameBatchWriter(
            generations: generations,
            suppression: suppression,
            hardSuppression: nil,
            trace: .init(
                context: .init(pid: app.pid, callbackGeneration: 0),
                bundleId: nil,
                lane: .ordinary,
                drainId: 0
            )
        ).execute(
            [AppAXFrameMailbox.Item(submissionId: 0, index: 0, request: request, enqueuedAt: nil)].span,
            axApp: session,
            holdEnhancedUI: holding,
            isCancelled: { skip == .cancelled }
        ).map(\.writeResult.failureReason)
    }

    private func withContext(for app: SimulatedApp, _ body: (AppAXContext) -> Void) {
        $appThreadToken.withValue(AppThreadToken(pid: app.pid)) {
            let session = ThreadGuardedValue(app.makeSession())
            let windows = ThreadGuardedValue<[Int: AXUIElement]>([:])
            let observer = ThreadGuardedValue<AXObserver?>(nil)
            let focusedObserver = ThreadGuardedValue<AXObserver?>(nil)
            let subscriptions = ThreadGuardedValue<[Int: AppAXWindowSubscription]>([:])
            let removals = ThreadGuardedValue<[AppAXPendingNotificationRemoval]>([])
            let context = AppAXContext(
                .current, pid: app.pid, session, enhancedUIRestore: session.value.restore,
                windows, observer, focusedObserver, subscriptions, removals,
                nil, nil, UInt64(app.pid), Thread.current
            )
            defer {
                context.prepareForStopRestoration()
                AXWriteMetrics.shared.retire(context.writeMetricsToken)
                session.destroy()
                windows.destroy()
                observer.destroy()
                focusedObserver.destroy()
                subscriptions.destroy()
                removals.destroy()
            }
            body(context)
        }
    }

    private func finishQueuedWork() {
        let finished = expectation(description: "Everything queued on the app's worker ran")
        Thread.current.runInLoopAsync { _ in finished.fulfill() }
        wait(for: [finished], timeout: failureBound)
    }

    private func sendFrame(
        for app: SimulatedApp,
        windowId: Int = managedWindowId,
        to context: AppAXContext,
        animatedOn display: CGDirectDisplayID?
    ) -> XCTestExpectation {
        let delivered = expectation(description: "Frame for window \(windowId) delivered")
        context.setFramesBatch([frameRequest(for: app, windowId: windowId)], animationDisplay: display) { _ in
            delivered.fulfill()
        }
        return delivered
    }

    private func enqueueFrame(
        for app: SimulatedApp,
        in delivery: AppAXFrameDelivery,
        animatedOn display: CGDirectDisplayID?
    ) {
        _ = delivery.enqueueFrames(
            [frameRequest(for: app)], animationDisplay: display, callbackGeneration: 0
        ) { _ in }
    }

    private func makeRegisteredContext(pid: pid_t) async throws -> AppAXContext {
        let context = try await AppAXContextRegistry.getOrCreate(.current, pid: pid)
        return try XCTUnwrap(context)
    }

    private func startLink(on display: CGDirectDisplayID, in controller: WMController) {
        controller.layoutRefreshController.layoutState.displayLinksByDisplay[display] = NSView().displayLink(
            target: DisplayLinkTarget(), selector: #selector(DisplayLinkTarget.tick(_:))
        )
    }

    private func applyFrame(
        step: Int,
        to context: AppAXContext,
        isAnimationTick: Bool,
        isInteractiveResize: Bool = false,
        on display: CGDirectDisplayID?,
        in workspace: WorkspaceDescriptor.ID? = nil,
        controller: WMController
    ) {
        LayoutDiffExecutor.applyFrameUpdates(
            [AXFrameApplicationTarget(
                pid: context.pid,
                window: window(managedWindowId, pid: context.pid),
                frame: baseFrame.offsetBy(dx: CGFloat(step) * baseFrame.width, dy: 0)
            )],
            isAnimationTick: isAnimationTick,
            isInteractiveResize: isInteractiveResize,
            displayId: display,
            workspaceId: workspace,
            refreshController: controller.layoutRefreshController,
            controller: controller
        )
    }

    private func frameRequest(for app: SimulatedApp, windowId: Int = managedWindowId) -> AXFrameApplicationRequest {
        AXFrameApplicationRequest(
            requestId: UInt64(windowId),
            pid: app.pid,
            windowId: windowId,
            expectedWindow: window(windowId, pid: app.pid),
            frame: baseFrame,
            currentFrameHint: nil
        )
    }

    private func window(_ windowId: Int, pid: pid_t) -> AXWindowRef {
        AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId)
    }
}

private enum Skip: CaseIterable {
    case stale
    case suppressed
    case cancelled

    var failureReason: AXFrameWriteFailureReason {
        self == .suppressed ? .suppressed : .cancelled
    }
}

private final class DisplayLinkTarget: NSObject {
    @objc func tick(_: CADisplayLink) {}
}

private final class CacheClock: Sendable {
    private let instant = Mutex(ContinuousClock.now)

    var now: ContinuousClock.Instant {
        instant.withLock { $0 }
    }

    func advance(by duration: Duration) {
        instant.withLock { $0 = $0.advanced(by: duration) }
    }
}

private final class SimulatedApp: Sendable {
    enum Call: Equatable, Sendable {
        case read
        case write(Bool)
    }

    private struct State: Sendable {
        var isEnabled: Bool
        var appliesWrites = true
        var writeResult = AXError.success
        var calls: [Call] = []
        var failsNextRead = false
        var readInterruption: (@Sendable () -> Void)?
        var writeInterruption: (@Sendable () -> Void)?
    }

    let pid: pid_t
    let clock: CacheClock
    let cache: LockedEnhancedUIStateMap
    private let state: Mutex<State>

    init(pid: pid_t, isEnabled: Bool) {
        let clock = CacheClock()
        self.pid = pid
        self.clock = clock
        cache = LockedEnhancedUIStateMap(clock: { clock.now })
        state = Mutex(State(isEnabled: isEnabled))
    }

    var isEnabled: Bool {
        state.withLock { $0.isEnabled }
    }

    var calls: [Call] {
        state.withLock { $0.calls }
    }

    var writes: [Bool] {
        calls.compactMap { call -> Bool? in
            guard case let .write(enabled) = call else { return nil }
            return enabled
        }
    }

    func makeSession(restore: AppAXEnhancedUIRestore = AppAXEnhancedUIRestore()) -> AppAXEnhancedUISession {
        AppAXEnhancedUISession(
            AXUIElementCreateApplication(pid),
            restore: restore,
            cache: cache,
            operations: .init(
                read: { [self] _, _ in read() },
                write: { [self] _, _, enabled in write(enabled) }
            )
        )
    }

    func respond(applying appliesWrites: Bool, returning result: AXError) {
        state.withLock {
            $0.appliesWrites = appliesWrites
            $0.writeResult = result
        }
    }

    func turnOn() {
        state.withLock { $0.isEnabled = true }
    }

    func activate() {
        turnOn()
        cache.invalidateDisabled(pid)
    }

    func interruptNextRead(_ interruption: @escaping @Sendable () -> Void) {
        state.withLock { $0.readInterruption = interruption }
    }

    func failNextRead() {
        state.withLock { $0.failsNextRead = true }
    }

    private func read() -> Bool? {
        let sample = state.withLock { state -> Bool? in
            state.calls.append(.read)
            if state.failsNextRead {
                state.failsNextRead = false
                return nil
            }
            return state.isEnabled
        }
        let interruption = state.withLock { $0.readInterruption.take() }
        interruption?()
        return sample
    }

    func interruptNextWrite(_ interruption: @escaping @Sendable () -> Void) {
        state.withLock { $0.writeInterruption = interruption }
    }

    private func write(_ enabled: Bool) -> AXError {
        let result = state.withLock { state -> AXError in
            state.calls.append(.write(enabled))
            if state.appliesWrites { state.isEnabled = enabled }
            return state.writeResult
        }
        let interruption = state.withLock { $0.writeInterruption.take() }
        interruption?()
        return result
    }
}
