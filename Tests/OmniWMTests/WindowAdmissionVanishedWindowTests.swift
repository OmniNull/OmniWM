// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class WindowAdmissionVanishedWindowTests: XCTestCase {
    @MainActor
    private final class WindowServerStub {
        var info: WindowServerInfo?
        var batches = 0

        init(info: WindowServerInfo?) {
            self.info = info
        }
    }

    private let pid: pid_t = 490_301

    func testExhaustedRetriesAreForgottenOnceTheServerDropsTheirWindow() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let sleeper = installRecheckSleeper(handler)
        let survivor: UInt32 = 490_303
        let vanished: UInt32 = 490_304
        seedExhausted(handler, windowId: survivor)
        seedFinalRetry(handler, windowId: vanished)
        handler.windowInfoBatchProvider = { [survivorInfo = self.info(survivor)] ids in
            ids.contains(survivor) ? [survivor: survivorInfo] : [:]
        }

        XCTAssertFalse(handler.scheduleAdmissionRetry(
            windowId: vanished,
            expectedToken: WindowToken(pid: pid, windowId: Int(vanished)),
            reason: .axWindowMissing,
            trigger: .create
        ))
        XCTAssertEqual(handler.admissionRetryStateByWindowId[vanished]?.exhausted, true)
        try await runPendingRecheck(handler, sleeper: sleeper)

        XCTAssertEqual(sleeper.requestedDurations, [AXEventHandler.exhaustedRetryRecheckDelay])
        XCTAssertEqual(Array(handler.admissionRetryStateByWindowId.keys), [survivor])
        XCTAssertEqual(handler.admissionRetryStateByWindowId[survivor]?.exhausted, true)
    }

    func testWindowThatVanishesAfterItsRetriesRanOutIsForgottenAfterItsDestroyEvent() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let sleeper = installRecheckSleeper(handler)
        let windowId: UInt32 = 490_402
        let server = WindowServerStub(info: info(windowId))
        handler.lifecycleQueries.query = { _ in server.info }
        handler.windowInfoBatchProvider = { _ in server.info.map { [windowId: $0] } ?? [:] }
        seedExhausted(handler, windowId: windowId)

        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        XCTAssertNotNil(handler.admissionRetryStateByWindowId[windowId])
        server.info = nil
        try await runPendingRecheck(handler, sleeper: sleeper)

        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
    }

    func testWindowThatOnlyLeftASpaceKeepsItsExhaustedRetry() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let sleeper = installRecheckSleeper(handler)
        let windowId: UInt32 = 490_502
        let server = WindowServerStub(info: info(windowId))
        handler.lifecycleQueries.query = { _ in server.info }
        handler.windowInfoBatchProvider = { _ in
            server.batches += 1
            return server.info.map { [windowId: $0] }
        }
        seedExhausted(handler, windowId: windowId)

        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        try await runPendingRecheck(handler, sleeper: sleeper)

        XCTAssertEqual(server.batches, 1)
        XCTAssertNil(handler.lifecycleQueries.exhaustedRetryRecheck)
        XCTAssertEqual(handler.admissionRetryStateByWindowId[windowId]?.exhausted, true)
    }

    func testDestroyDuringAPendingRecheckStillGetsItsFullDelay() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let sleeper = installRecheckSleeper(handler)
        let first: UInt32 = 490_702
        let second: UInt32 = 490_703
        let firstInfo = info(first)
        let server = WindowServerStub(info: info(second))
        handler.lifecycleQueries.query = { $0 == first ? firstInfo : server.info }
        handler.windowInfoBatchProvider = { _ in
            server.batches += 1
            var described = [first: firstInfo]
            if let secondInfo = server.info { described[second] = secondInfo }
            return described
        }
        seedExhausted(handler, windowId: first)
        seedExhausted(handler, windowId: second)

        handler.handleCGSEvent(.destroyed(windowId: first, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        handler.handleCGSEvent(.destroyed(windowId: second, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        try await runPendingRecheck(handler, sleeper: sleeper)
        XCTAssertEqual(server.batches, 1)
        XCTAssertNotNil(handler.admissionRetryStateByWindowId[second])

        server.info = nil
        try await runPendingRecheck(handler, sleeper: sleeper)

        XCTAssertNil(handler.admissionRetryStateByWindowId[second])
        XCTAssertEqual(handler.admissionRetryStateByWindowId[first]?.exhausted, true)
    }

    func testStaleSweepKeepsACreateWhoseLifecycleQueryIsStillRunning() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let windowId: UInt32 = 490_802
        seedExhausted(handler, windowId: windowId)

        let sweepRead = expectation(description: "sweep reads the window as absent")
        let (sweepGate, releaseSweep) = AsyncStream<Void>.makeStream()
        defer { releaseSweep.finish() }
        handler.windowInfoBatchProvider = { _ in
            sweepRead.fulfill()
            for await _ in sweepGate {}
            return [:]
        }
        handler.forgetExhaustedRetriesForVanishedWindows()
        await fulfillment(of: [sweepRead], timeout: failureBound)

        let queryStarted = expectation(description: "create query started")
        queryStarted.assertForOverFulfill = false
        let (queryGate, releaseQuery) = AsyncStream<Void>.makeStream()
        defer { releaseQuery.finish() }
        handler.lifecycleQueries.query = { [serverInfo = self.info(windowId)] _ in
            queryStarted.fulfill()
            for await _ in queryGate {}
            return serverInfo
        }
        handler.createdWindowIdentityProvider = { _ in .init(axRef: nil) }
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        await fulfillment(of: [queryStarted], timeout: failureBound)

        releaseSweep.finish()
        await handler.lifecycleQueries.exhaustedRetrySweep?.value

        XCTAssertEqual(handler.admissionRetryStateByWindowId[windowId]?.exhausted, true)
        releaseQuery.finish()
        await handler.lifecycleQueries.task?.value
    }

    func testSweepForgetsAVanishedWindowWhoseOrderOutQueryIsStillRunning() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let windowId: UInt32 = 490_902
        seedExhausted(handler, windowId: windowId)
        let queryStarted = expectation(description: "order-out query started")
        queryStarted.assertForOverFulfill = false
        let (queryGate, releaseQuery) = AsyncStream<Void>.makeStream()
        defer { releaseQuery.finish() }
        handler.lifecycleQueries.query = { _ in
            queryStarted.fulfill()
            for await _ in queryGate {}
            return nil
        }
        handler.windowInfoBatchProvider = { _ in [:] }
        handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: false))
        await fulfillment(of: [queryStarted], timeout: failureBound)

        handler.forgetExhaustedRetriesForVanishedWindows()
        await handler.lifecycleQueries.exhaustedRetrySweep?.value

        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
        releaseQuery.finish()
        await handler.lifecycleQueries.task?.value
    }

    func testSweepLeavesAVanishedWindowToItsRunningDestroyQuery() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let windowId: UInt32 = 491_002
        seedExhausted(handler, windowId: windowId)
        let queryStarted = expectation(description: "destroy query started")
        queryStarted.assertForOverFulfill = false
        let (queryGate, releaseQuery) = AsyncStream<Void>.makeStream()
        defer { releaseQuery.finish() }
        handler.lifecycleQueries.query = { _ in
            queryStarted.fulfill()
            for await _ in queryGate {}
            return nil
        }
        handler.windowInfoBatchProvider = { _ in [:] }
        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        await fulfillment(of: [queryStarted], timeout: failureBound)

        handler.forgetExhaustedRetriesForVanishedWindows()
        await handler.lifecycleQueries.exhaustedRetrySweep?.value
        XCTAssertEqual(handler.admissionRetryStateByWindowId[windowId]?.exhausted, true)
        releaseQuery.finish()
        await handler.lifecycleQueries.task?.value

        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
    }

    func testStaleSweepKeepsACreateLookupThatStartedAfterIt() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let handler = controller.axEventHandler
        defer { handler.cleanup() }
        let windowId: UInt32 = 490_602
        let token = WindowToken(pid: pid, windowId: Int(windowId))
        seedExhausted(handler, windowId: windowId)

        let sweepRead = expectation(description: "sweep reads the window as absent")
        let (sweepGate, releaseSweep) = AsyncStream<Void>.makeStream()
        defer { releaseSweep.finish() }
        handler.windowInfoBatchProvider = { _ in
            sweepRead.fulfill()
            for await _ in sweepGate {}
            return [:]
        }
        handler.forgetExhaustedRetriesForVanishedWindows()
        await fulfillment(of: [sweepRead], timeout: failureBound)

        let lookupStarted = expectation(description: "create lookup started")
        let (lookupGate, releaseLookup) = AsyncStream<Void>.makeStream()
        defer { releaseLookup.finish() }
        handler.lifecycleQueries.query = { [serverInfo = self.info(windowId)] _ in serverInfo }
        handler.createdWindowIdentityProvider = { _ in
            lookupStarted.fulfill()
            for await _ in lookupGate {}
            return .init(axRef: nil)
        }
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        await fulfillment(of: [lookupStarted], timeout: failureBound)
        let lookupTask = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId]?.task)

        releaseSweep.finish()
        await handler.lifecycleQueries.exhaustedRetrySweep?.value

        XCTAssertFalse(lookupTask.isCancelled)
        XCTAssertEqual(handler.admissionRetryStateByWindowId[windowId]?.expectedToken, token)
        releaseLookup.finish()
        await lookupTask.value
    }

    private func installRecheckSleeper(_ handler: AXEventHandler) -> ManualSleeper {
        let sleeper = ManualSleeper()
        handler.lifecycleQueries.exhaustedRetryRecheckSleeper = { try await sleeper.sleep(for: $0) }
        return sleeper
    }

    private func runPendingRecheck(_ handler: AXEventHandler, sleeper: ManualSleeper) async throws {
        let recheck = try XCTUnwrap(handler.lifecycleQueries.exhaustedRetryRecheck)
        sleeper.resumeNext()
        await recheck.value
        await handler.lifecycleQueries.exhaustedRetrySweep?.value
    }

    private func seedFinalRetry(_ handler: AXEventHandler, windowId: UInt32) {
        handler.admissionRetryStateByWindowId[windowId] = AdmissionRetryState(
            expectedToken: WindowToken(pid: pid, windowId: Int(windowId)), axRef: nil,
            reason: .axWindowMissing, attempt: AXEventHandler.createdWindowRetryLimit,
            generation: UInt64(windowId), trigger: .create, exhausted: false, task: nil
        )
    }

    private func seedExhausted(_ handler: AXEventHandler, windowId: UInt32) {
        handler.admissionRetryStateByWindowId[windowId] = AdmissionRetryState(
            expectedToken: WindowToken(pid: pid, windowId: Int(windowId)), axRef: nil,
            reason: .axWindowMissing, attempt: AXEventHandler.createdWindowRetryLimit,
            generation: UInt64(windowId), trigger: .create, exhausted: true, task: nil
        )
    }

    private func info(_ windowId: UInt32) -> WindowServerInfo {
        WindowServerInfo(id: windowId, pid: pid, level: 0, frame: CGRect(x: 10, y: 10, width: 800, height: 600))
    }
}
