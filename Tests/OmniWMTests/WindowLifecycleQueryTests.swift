// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class LifecycleQueryGate {
    var continuation: CheckedContinuation<WindowServerInfo?, Never>?

    func wait() async -> WindowServerInfo? {
        await withCheckedContinuation { continuation = $0 }
    }

    func resume(_ info: WindowServerInfo? = nil) {
        continuation?.resume(returning: info)
        continuation = nil
    }
}

private final class LifecycleProbeTimeouts: @unchecked Sendable {
    enum Event: Equatable {
        case configured
        case reset
        case read
    }

    private let lock = NSLock()
    private var timeout: Float = 0
    private var reads: [Float] = []
    private var log: [Event] = []

    func set(_ timeout: Float) {
        lock.withLock {
            self.timeout = timeout
            log.append(timeout == 0 ? .reset : .configured)
        }
    }

    func read() -> Int {
        lock.withLock {
            reads.append(timeout)
            log.append(.read)
            return reads.count
        }
    }

    var observed: [Float] {
        lock.withLock { reads }
    }

    var events: [Event] {
        lock.withLock { log }
    }
}

@MainActor
final class WindowLifecycleQueryTests: XCTestCase {
    private let token = WindowToken(pid: 490_501, windowId: 490_502)

    private func info(for token: WindowToken, orderedIn: Bool? = nil) -> WindowServerInfo {
        WindowServerInfo(
            id: UInt32(token.windowId), pid: token.pid, level: 0,
            frame: CGRect(x: 10, y: 10, width: 800, height: 600), isOrderedIn: orderedIn
        )
    }

    private func cleanup(_ controller: WMController) {
        controller.axEventHandler.cleanup()
        controller.layoutRefreshController.resetState()
    }

    private func track(_ token: WindowToken, controller: WMController) throws -> WorkspaceDescriptor.ID {
        let workspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
        controller.layoutRefreshController.resetState()
        return workspace
    }

    private func nativeProbeWorker() -> Thread {
        let worker = Thread {
            let port = NSMachPort()
            RunLoop.current.add(port, forMode: .default)
            CFRunLoopRun()
        }
        worker.name = "OmniWM-LifecycleProbeTests"
        worker.start()
        return worker
    }

    func testSpaceDestructionRetiresRetryStartedByEarlierQueuedCreate() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "create query started")
        let windowId = UInt32(token.windowId)
        var queries = 0
        handler.windowInfoProvider = { _ in nil }
        handler.lifecycleQueries.query = { _ in
            queries += 1
            guard queries == 1 else { return nil }
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        gate.resume()
        await task.value
        XCTAssertEqual(queries, 2)
        XCTAssertNil(controller.workspaceManager.entry(for: token))
        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
        XCTAssertNil(handler.pendingCreatePlacementContext(for: Int(windowId)))
    }

    func testSpaceDestructionRetiresRetryWhenCreateReplyArrivesBeforeEvent() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let windowId = UInt32(token.windowId)
        handler.windowInfoProvider = { _ in nil }
        handler.lifecycleQueries.query = { _ in nil }
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        XCTAssertNotNil(handler.admissionRetryStateByWindowId[windowId])
        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
        XCTAssertNil(handler.pendingCreatePlacementContext(for: Int(windowId)))
    }

    func testSpaceDestructionRetiresSameLookupRetryWhilePendingOrActive() async throws {
        for (destructionIsActive, hasAXRef) in [(false, false), (true, false), (false, true), (true, true)] {
            let controller = WindowAdmissionTestSupport.controller()
            defer { cleanup(controller) }
            let handler = controller.axEventHandler
            let lookupGate = LifecycleQueryGate()
            let queryGate = LifecycleQueryGate()
            defer {
                lookupGate.resume()
                queryGate.resume()
            }
            let lookupStarted = expectation(description: "AX identity lookup started")
            let queryStarted = expectation(description: "Lifecycle query suspended")
            let windowId = UInt32(token.windowId)
            let windowInfo = info(for: token)
            var queries = 0
            handler.windowInfoProvider = { _ in nil }
            handler.createdWindowAXRefProvider = { _ in
                lookupStarted.fulfill()
                _ = await lookupGate.wait()
                return hasAXRef ? WindowAdmissionTestSupport.axRef(for: self.token) : nil
            }
            handler.lifecycleQueries.query = { _ in
                queries += 1
                if queries == 1 { return windowInfo }
                if queries == 2 {
                    queryStarted.fulfill()
                    return await queryGate.wait()
                }
                if hasAXRef, queries == 3 { return windowInfo }
                return nil
            }
            handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
            await handler.lifecycleQueries.task?.value
            await fulfillment(of: [lookupStarted], timeout: failureBound)
            let lookupTask = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId]?.task)
            let generation = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId]?.generation)
            if destructionIsActive {
                handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
            } else {
                handler.handleCGSEvent(.orderChanged(windowId: windowId + 1))
            }
            let lifecycleTask = try XCTUnwrap(handler.lifecycleQueries.task)
            await fulfillment(of: [queryStarted], timeout: failureBound)
            if !destructionIsActive {
                handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
            }
            lookupGate.resume()
            await lookupTask.value
            let retry = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId])
            XCTAssertNotEqual(retry.generation, generation)
            retry.task?.cancel()
            queryGate.resume()
            await lifecycleTask.value
            XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
            XCTAssertNil(handler.pendingCreatePlacementContext(for: Int(windowId)))
        }
    }

    func testQueuedCreateDestructionPairsRetireEachPredecessorRetry() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "first create query started")
        let windowId = UInt32(token.windowId)
        var queries = 0
        handler.windowInfoProvider = { _ in nil }
        handler.lifecycleQueries.query = { _ in
            queries += 1
            guard queries == 1 else { return nil }
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        gate.resume()
        await task.value
        XCTAssertEqual(queries, 4)
        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
        XCTAssertNil(handler.pendingCreatePlacementContext(for: Int(windowId)))
    }

    func testSpaceDestructionPreservesRetryReplacedDuringItsQuery() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let createGate = LifecycleQueryGate()
        let destroyGate = LifecycleQueryGate()
        defer {
            createGate.resume()
            destroyGate.resume()
        }
        let createStarted = expectation(description: "create query started")
        let destroyStarted = expectation(description: "destroy query started")
        let windowId = UInt32(token.windowId)
        var queries = 0
        handler.windowInfoProvider = { _ in nil }
        handler.lifecycleQueries.query = { _ in
            queries += 1
            if queries == 1 {
                createStarted.fulfill()
                return await createGate.wait()
            }
            destroyStarted.fulfill()
            return await destroyGate.wait()
        }
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [createStarted], timeout: failureBound)
        handler.handleCGSEvent(.destroyed(windowId: windowId, spaceId: 0))
        createGate.resume()
        await fulfillment(of: [destroyStarted], timeout: failureBound)
        let predecessor = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId]?.generation)
        handler.cancelCreatedWindowRetry(windowId: windowId)
        XCTAssertTrue(handler.scheduleAdmissionRetry(
            windowId: windowId, expectedToken: nil, reason: .windowInfoMissing, trigger: .create
        ))
        var replacement = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId])
        replacement.task?.cancel()
        replacement.task = nil
        handler.admissionRetryStateByWindowId[windowId] = replacement
        XCTAssertNotEqual(predecessor, replacement.generation)
        destroyGate.resume()
        await task.value
        XCTAssertEqual(handler.admissionRetryStateByWindowId[windowId]?.generation, replacement.generation)
        XCTAssertNotNil(handler.pendingCreatePlacementContext(for: Int(windowId)))
    }

    func testCreateReturnsBeforeQueryAndCloseInvalidatesItsReply() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "native query started")
        var queries = 0
        var axLookups = 0
        handler.windowInfoProvider = { _ in XCTFail("Synchronous query")
            return nil
        }
        handler.createdWindowAXRefProvider = { _ in axLookups += 1
            return nil
        }
        handler.lifecycleQueries.query = { _ in
            queries += 1
            guard queries == 1 else { return nil }
            started.fulfill()
            return await gate.wait()
        }
        let windowId = UInt32(token.windowId)
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        XCTAssertEqual(queries, 0)
        await fulfillment(of: [started], timeout: failureBound)
        for _ in 0 ..< 20 { handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0)) }
        XCTAssertTrue(handler.lifecycleQueries.pending.isEmpty)
        handler.handleCGSEvent(.closed(windowId: windowId))
        gate.resume(info(for: token))
        await task.value
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(axLookups, 0)
        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
        XCTAssertNil(controller.workspaceManager.entry(for: token))
    }

    func testDestructionReusesOneResolvedResultIncludingMissingInfo() async throws {
        for closed in [false, true] {
            let controller = WindowAdmissionTestSupport.controller()
            defer { cleanup(controller) }
            _ = try track(token, controller: controller)
            let handler = controller.axEventHandler
            var queries = 0
            handler.windowInfoProvider = { _ in XCTFail("Repeated synchronous query")
                return nil
            }
            handler.lifecycleQueries.query = { _ in queries += 1
                return nil
            }
            let windowId = UInt32(token.windowId)
            handler.handleCGSEvent(closed ? .closed(windowId: windowId) : .destroyed(windowId: windowId, spaceId: 0))
            XCTAssertNotNil(controller.workspaceManager.entry(for: token))
            await handler.lifecycleQueries.task?.value
            XCTAssertEqual(queries, 1)
            XCTAssertNil(controller.workspaceManager.entry(for: token))
        }
    }

    func testQueuedCloseCannotRetireAnIncarnationAdmittedBeforeItsQueryStarts() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let workspace = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "unrelated query started")
        handler.lifecycleQueries.query = { windowId in
            guard windowId == 490_999 else { return nil }
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.orderChanged(windowId: 490_999))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        handler.handleCGSEvent(.closed(windowId: UInt32(token.windowId)))
        _ = controller.workspaceManager.removeWindow(pid: token.pid, windowId: token.windowId)
        _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
        let replacement = try XCTUnwrap(controller.workspaceManager.handle(for: token))
        gate.resume()
        await task.value
        XCTAssertTrue(controller.workspaceManager.handle(for: token) === replacement)
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
    }

    func testCloseCannotRetireIdentityChangedWhileQueryWasRunning() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let workspace = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "close query started")
        handler.lifecycleQueries.query = { _ in started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.closed(windowId: UInt32(token.windowId)))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        _ = controller.workspaceManager.removeWindow(pid: token.pid, windowId: token.windowId)
        let replacement = WindowToken(pid: token.pid + 1, windowId: token.windowId)
        _ = WindowAdmissionTestSupport.track(replacement, in: workspace, controller: controller)
        gate.resume()
        await task.value
        XCTAssertNotNil(controller.workspaceManager.entry(for: replacement))
    }

    func testCloseThenCreatePreservesOrderAndCreationPlacement() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let nextWorkspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "2", createIfMissing: true))
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "close query started")
        let lookup = expectation(description: "later creation reaches AX lookup")
        let lookupGate = LifecycleQueryGate()
        defer { lookupGate.resume() }
        var queries = 0
        let windowInfo = info(for: token)
        let windowId = UInt32(token.windowId)
        handler.lifecycleQueries.query = { _ in
            queries += 1
            guard queries == 1 else { return windowInfo }
            started.fulfill()
            return await gate.wait()
        }
        handler.createdWindowAXRefProvider = { [weak controller, weak handler] _ in
            XCTAssertNil(controller?.workspaceManager.entry(for: self.token))
            XCTAssertEqual(
                handler?.pendingCreatePlacementContext(for: Int(windowId))?.interactionWorkspaceId,
                nextWorkspace
            )
            lookup.fulfill()
            _ = await lookupGate.wait()
            return nil
        }
        handler.handleCGSEvent(.closed(windowId: windowId))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        _ = controller.workspaceManager.focusWorkspace(named: "2")
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        let context = try XCTUnwrap(handler.pendingCreatePlacementContext(for: Int(windowId)))
        XCTAssertEqual(context.interactionWorkspaceId, nextWorkspace)
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        gate.resume()
        await task.value
        await fulfillment(of: [lookup], timeout: failureBound)
        let lookupTask = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId]?.task)
        lookupGate.resume()
        await lookupTask.value
        XCTAssertEqual(queries, 2)
    }

    func testCleanupInvalidatesOutstandingQueryAndQueuedEvents() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "query started")
        var queries = 0
        handler.lifecycleQueries.query = { _ in queries += 1
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.closed(windowId: UInt32(token.windowId)))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        handler.handleCGSEvent(.created(windowId: 490_999, spaceId: 0))
        handler.cleanup()
        gate.resume()
        await task.value
        XCTAssertEqual(queries, 1)
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
        XCTAssertTrue(handler.lifecycleQueries.pending.isEmpty)
        XCTAssertNil(handler.lifecycleQueries.task)
    }

    func testOrderBurstKeepsOnlyOneFollowupQuery() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "order query started")
        var queries = 0
        let windowInfo = info(for: token)
        handler.windowInfoProvider = { _ in XCTFail("Synchronous order query")
            return nil
        }
        handler.lifecycleQueries.query = { _ in
            queries += 1
            guard queries == 1 else { return windowInfo }
            started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.orderChanged(windowId: UInt32(token.windowId)))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        for _ in 0 ..< 100 { handler.handleCGSEvent(.orderChanged(windowId: UInt32(token.windowId))) }
        XCTAssertEqual(handler.lifecycleQueries.pending.count, 1)
        gate.resume(windowInfo)
        await task.value
        XCTAssertEqual(queries, 2)
    }

    func testFailedCloseQueryDoesNotTurnFailureIntoWindowAbsence() async throws {
        enum QueryFailure: Error { case failed }
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let handler = controller.axEventHandler
        handler.lifecycleQueries.query = { _ in throw QueryFailure.failed }
        handler.handleCGSEvent(.closed(windowId: UInt32(token.windowId)))
        await handler.lifecycleQueries.task?.value
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
    }

    func testSpaceDepartureCannotRetireWindowRevealedDuringQuery() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        controller.workspaceManager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .layoutTransient(.left)),
            for: token
        )
        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let started = expectation(description: "space departure query started")
        handler.lifecycleQueries.query = { _ in started.fulfill()
            return await gate.wait()
        }
        handler.handleCGSEvent(.destroyed(windowId: UInt32(token.windowId), spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        controller.workspaceManager.setHiddenState(nil, for: token)
        gate.resume()
        await task.value
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
        XCTAssertNil(controller.workspaceManager.hiddenState(for: token))
    }

    func testSpaceDestructionRetiresOrderedOutWindowOnlyWhenAXElementIsGone() async throws {
        struct Case {
            let orderedIn: Bool?
            let axInvalid: Bool
            let retired: Bool
            let probed: Bool
        }
        let cases = [
            Case(orderedIn: false, axInvalid: true, retired: true, probed: true),
            Case(orderedIn: false, axInvalid: false, retired: false, probed: true),
            Case(orderedIn: true, axInvalid: true, retired: false, probed: false),
            Case(orderedIn: nil, axInvalid: true, retired: false, probed: false)
        ]
        for testCase in cases {
            let controller = WindowAdmissionTestSupport.controller()
            defer { cleanup(controller) }
            _ = try track(token, controller: controller)
            let handler = controller.axEventHandler
            let retained = WindowServerInfo(
                id: UInt32(token.windowId), pid: token.pid, level: 0,
                frame: CGRect(x: 10, y: 10, width: 800, height: 600), isOrderedIn: testCase.orderedIn
            )
            var probed = false
            handler.lifecycleQueries.query = { _ in retained }
            handler.lifecycleQueries.probe = { _, _ in
                probed = true
                return testCase.axInvalid
            }
            handler.handleCGSEvent(.destroyed(windowId: UInt32(token.windowId), spaceId: 0))
            await handler.lifecycleQueries.task?.value
            XCTAssertEqual(probed, testCase.probed, "\(testCase)")
            XCTAssertEqual(controller.workspaceManager.entry(for: token) == nil, testCase.retired, "\(testCase)")
        }
    }

    func testCancelledNativeProbeCannotResetTheNextProbesTimeout() async throws {
        let worker = nativeProbeWorker()
        let releaseFirstRead = DispatchSemaphore(value: 0)
        defer {
            releaseFirstRead.signal()
            worker.runInLoopAsync { _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
        }
        let timeouts = LifecycleProbeTimeouts()
        let firstReading = expectation(description: "First native probe suspended")
        let secondQueued = expectation(description: "Second native probe queued behind the first")
        let setTimeout: @Sendable (AXWindowRef, Float) -> AXError = { _, timeout in
            timeouts.set(timeout)
            return .success
        }
        let readRole: @Sendable (AXWindowRef) -> AXError = { _ in
            if timeouts.read() == 1 {
                firstReading.fulfill()
                XCTAssertEqual(releaseFirstRead.wait(timeout: .now() + failureBound), .success)
                return .success
            }
            return .invalidUIElement
        }
        let axRef = WindowAdmissionTestSupport.axRef(for: token)
        let first = Task {
            await AXEventHandler.LifecycleQueries.probeAXElement(
                axRef, on: worker, setTimeout: setTimeout, readRole: readRole
            )
        }
        await fulfillment(of: [firstReading], timeout: failureBound)
        first.cancel()
        let firstResult = await first.value
        let second = Task {
            secondQueued.fulfill()
            return await AXEventHandler.LifecycleQueries.probeAXElement(
                axRef, on: worker, setTimeout: setTimeout, readRole: readRole
            )
        }
        await fulfillment(of: [secondQueued], timeout: failureBound)
        releaseFirstRead.signal()
        let secondResult = await second.value
        XCTAssertFalse(firstResult)
        XCTAssertTrue(secondResult)
        XCTAssertEqual(timeouts.events, [.configured, .read, .reset, .configured, .read, .reset])
        XCTAssertEqual(timeouts.observed, Array(repeating: Float(AXManager.perAppTimeout), count: 2))
    }

    func testTimedOutNativeProbeDoesNotReadWhenItsWorkerBecomesAvailable() async {
        let worker = nativeProbeWorker()
        let releaseWorker = DispatchSemaphore(value: 0)
        defer {
            releaseWorker.signal()
            worker.runInLoopAsync { _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
        }
        let started = expectation(description: "AX worker busy")
        worker.runInLoopAsync { _ in
            started.fulfill()
            XCTAssertEqual(releaseWorker.wait(timeout: .now() + failureBound), .success)
        }
        await fulfillment(of: [started], timeout: failureBound)
        let timeouts = LifecycleProbeTimeouts()
        let result = await AXEventHandler.LifecycleQueries.probeAXElement(
            WindowAdmissionTestSupport.axRef(for: token), on: worker,
            setTimeout: { _, timeout in
                timeouts.set(timeout)
                return .success
            },
            readRole: { _ in
                _ = timeouts.read()
                return .invalidUIElement
            }
        )
        XCTAssertFalse(result)
        releaseWorker.signal()
        let drained = expectation(description: "AX worker drained")
        worker.runInLoopAsync { _ in drained.fulfill() }
        await fulfillment(of: [drained], timeout: failureBound)
        XCTAssertTrue(timeouts.observed.isEmpty)
    }

    private func startGatedProbe(
        _ handler: AXEventHandler, gate: LifecycleQueryGate, invalid: Bool
    ) async throws -> Task<Void, Never> {
        let started = expectation(description: "AX probe suspended")
        handler.lifecycleQueries.probe = { _, _ in
            started.fulfill()
            _ = await gate.wait()
            return invalid
        }
        handler.handleCGSEvent(.destroyed(windowId: UInt32(token.windowId), spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [started], timeout: failureBound)
        return task
    }

    func testStalledAXProbeHoldsOnlyItsOwnWindowUntilValidationCompletes() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let other = WindowToken(pid: token.pid + 1, windowId: token.windowId + 1)
        _ = try track(other, controller: controller)
        let handler = controller.axEventHandler
        let retained = info(for: token, orderedIn: false)
        let otherId = UInt32(other.windowId)
        let markerId = otherId + 1
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let afterClose = expectation(description: "Lifecycle queue advanced past the other close")
        var queries: [UInt32] = []
        handler.lifecycleQueries.query = { windowId in
            queries.append(windowId)
            if windowId == markerId { afterClose.fulfill() }
            return queries.count == 1 ? retained : nil
        }
        let task = try await startGatedProbe(handler, gate: gate, invalid: false)
        handler.handleCGSEvent(.orderChanged(windowId: retained.id))
        handler.handleCGSEvent(.orderChanged(windowId: retained.id))
        handler.handleCGSEvent(.closed(windowId: retained.id))
        handler.handleCGSEvent(.closed(windowId: otherId))
        handler.handleCGSEvent(.orderChanged(windowId: markerId))
        await fulfillment(of: [afterClose], timeout: failureBound)

        XCTAssertEqual(queries, [retained.id, otherId, markerId])
        XCTAssertNil(controller.workspaceManager.entry(for: other))
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
        gate.resume()
        await task.value
        XCTAssertEqual(queries, [retained.id, otherId, markerId, retained.id, retained.id])
        XCTAssertNil(controller.workspaceManager.entry(for: token))
    }

    func testDestructionProbesWaitForTheirOwnAppWorkerWithoutBlockingOtherEvents() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let sibling = WindowToken(pid: token.pid, windowId: token.windowId + 1)
        let otherApp = WindowToken(pid: token.pid + 1, windowId: token.windowId + 2)
        let closing = WindowToken(pid: token.pid, windowId: token.windowId + 3)
        let retained = [token, sibling, otherApp].map { info(for: $0, orderedIn: false) }
        for window in [token, sibling, otherApp, closing] { _ = try track(window, controller: controller) }

        let handler = controller.axEventHandler
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let otherStarted = expectation(description: "The other app's AX worker accepted its probe")
        var queries: [Int] = []
        var probes: [Int] = []
        handler.lifecycleQueries.query = { windowId in
            queries.append(Int(windowId))
            return retained.first { $0.id == windowId }
        }
        let task = try await startGatedProbe(handler, gate: gate, invalid: false)
        handler.lifecycleQueries.probe = { axRef, _ in
            probes.append(axRef.windowId)
            if axRef.windowId == otherApp.windowId { otherStarted.fulfill() }
            return true
        }
        handler.handleCGSEvent(.destroyed(windowId: UInt32(sibling.windowId), spaceId: 0))
        handler.handleCGSEvent(.orderChanged(windowId: UInt32(sibling.windowId)))
        handler.handleCGSEvent(.closed(windowId: UInt32(closing.windowId)))
        handler.handleCGSEvent(.destroyed(windowId: UInt32(otherApp.windowId), spaceId: 0))
        await fulfillment(of: [otherStarted], timeout: failureBound)

        XCTAssertEqual(queries, [token.windowId, closing.windowId, otherApp.windowId])
        XCTAssertEqual(probes, [otherApp.windowId])
        XCTAssertNil(controller.workspaceManager.entry(for: closing))
        XCTAssertNotNil(controller.workspaceManager.entry(for: sibling))
        gate.resume()
        await task.value
        XCTAssertEqual(probes, [otherApp.windowId, sibling.windowId])
        XCTAssertEqual(queries, [
            token.windowId, closing.windowId, otherApp.windowId, sibling.windowId, sibling.windowId
        ])
        XCTAssertNil(controller.workspaceManager.entry(for: sibling))
        XCTAssertNil(controller.workspaceManager.entry(for: otherApp))
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
    }

    func testExpiredCloseIntentWaitsForTheAXProbeAfterAnotherQueryFinishes() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let retained = info(for: token, orderedIn: false)
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        let drained = expectation(description: "Another window's query finished")
        handler.lifecycleQueries.query = { windowId in
            if windowId == retained.id + 2 { drained.fulfill() }
            return windowId == retained.id ? retained : nil
        }
        let task = try await startGatedProbe(handler, gate: gate, invalid: false)
        let intent = controller.intentLedger.registerSameAppCloseProbe(.init(
            focusedToken: token, observedToken: WindowToken(pid: token.pid, windowId: token.windowId + 3),
            source: .focusedWindowChanged, observationGeneration: 1
        ))
        handler.handleIntentExpired(intent.id)
        handler.handleCGSEvent(.orderChanged(windowId: retained.id + 1))
        handler.handleCGSEvent(.orderChanged(windowId: retained.id + 2))
        await fulfillment(of: [drained], timeout: failureBound)
        XCTAssertEqual(handler.lifecycleQueries.deferredCloseProbeExpiration, intent.id)
        XCTAssertNotNil(controller.intentLedger.openIntent(id: intent.id))
        gate.resume()
        await task.value
        XCTAssertNil(handler.lifecycleQueries.deferredCloseProbeExpiration)
        XCTAssertNil(controller.intentLedger.openIntent(id: intent.id))
    }

    func testAXProbeCannotRetireAReplacementWithTheSameToken() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        let workspace = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let retained = info(for: token, orderedIn: false)
        let gate = LifecycleQueryGate()
        defer { gate.resume() }
        handler.lifecycleQueries.query = { _ in retained }
        let task = try await startGatedProbe(handler, gate: gate, invalid: true)
        XCTAssertTrue(handler.hasQueuedCreateOrDestroy(windowId: retained.id))
        XCTAssertTrue(handler.hasPendingLifecycleDestruction(token))
        _ = controller.workspaceManager.removeWindow(pid: token.pid, windowId: token.windowId)
        _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
        let replacement = try XCTUnwrap(controller.workspaceManager.handle(for: token))
        XCTAssertFalse(handler.hasPendingLifecycleDestruction(token))
        gate.resume()
        await task.value
        XCTAssertTrue(controller.workspaceManager.handle(for: token) === replacement)
        XCTAssertFalse(handler.hasQueuedCreateOrDestroy(windowId: retained.id))
    }

    func testTimedOutAXProbeCannotApplyItsLateReply() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let retained = info(for: token, orderedIn: false)
        let stall = StalledProbe(worker: nativeProbeWorker(), reading: expectation(description: "AX probe suspended"))
        defer { stall.finish() }
        handler.lifecycleQueries.query = { _ in retained }
        handler.lifecycleQueries.probe = stall.probe
        handler.handleCGSEvent(.destroyed(windowId: retained.id, spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [stall.reading], timeout: failureBound)
        await task.value
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
        await stall.release()
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
    }

    func testCleanupReleasesLifecycleTaskBeforeTheAXProbeReplies() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let stall = StalledProbe(worker: nativeProbeWorker(), reading: expectation(description: "AX probe suspended"))
        defer { stall.finish() }
        let finished = expectation(description: "Cancelled lifecycle task finished")
        handler.lifecycleQueries.query = { _ in
            WindowServerInfo(
                id: UInt32(self.token.windowId), pid: self.token.pid, level: 0,
                frame: CGRect(x: 10, y: 10, width: 800, height: 600), isOrderedIn: false
            )
        }
        handler.lifecycleQueries.probe = stall.probe
        handler.handleCGSEvent(.destroyed(windowId: UInt32(token.windowId), spaceId: 0))
        let task = try XCTUnwrap(handler.lifecycleQueries.task)
        await fulfillment(of: [stall.reading], timeout: failureBound)
        handler.cleanup()
        let completion = Task {
            await task.value
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: failureBound)
        await stall.release()
        await completion.value
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
    }

    func testCleanupDiscardsLateProbeWithoutDisturbingANewProbeForTheSameWindow() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        defer { cleanup(controller) }
        _ = try track(token, controller: controller)
        let handler = controller.axEventHandler
        let retained = info(for: token, orderedIn: false)
        let oldGate = LifecycleQueryGate()
        let newGate = LifecycleQueryGate()
        defer {
            oldGate.resume()
            newGate.resume()
        }
        handler.lifecycleQueries.query = { _ in retained }
        let oldDrain = try await startGatedProbe(handler, gate: oldGate, invalid: true)
        let oldProbe = try XCTUnwrap(handler.lifecycleQueries.destructionProbes[retained.id]?.task)
        handler.handleCGSEvent(.closed(windowId: retained.id))
        handler.cleanup()
        XCTAssertTrue(oldProbe.isCancelled)
        XCTAssertTrue(handler.lifecycleQueries.pending.isEmpty)
        XCTAssertFalse(handler.hasPendingLifecycleDestruction(token))

        let newDrain = try await startGatedProbe(handler, gate: newGate, invalid: false)
        oldGate.resume()
        await oldProbe.value
        await oldDrain.value
        XCTAssertTrue(handler.hasPendingLifecycleDestruction(token))
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
        newGate.resume()
        await newDrain.value
        XCTAssertNotNil(controller.workspaceManager.entry(for: token))
        XCTAssertFalse(handler.hasPendingLifecycleDestruction(token))
    }
}

@MainActor
private struct StalledProbe {
    let worker: Thread
    let reading: XCTestExpectation
    let gate = DispatchSemaphore(value: 0)

    var probe: @MainActor (AXWindowRef, Thread?) async -> Bool {
        { [worker, reading, gate] axRef, _ in
            await AXEventHandler.LifecycleQueries.probeAXElement(
                axRef, on: worker, setTimeout: { _, _ in .success },
                readRole: { _ in
                    reading.fulfill()
                    XCTAssertEqual(gate.wait(timeout: .now() + failureBound), .success)
                    return .invalidUIElement
                }
            )
        }
    }

    func release() async {
        gate.signal()
        await withCheckedContinuation { continuation in
            worker.runInLoopAsync { _ in continuation.resume() }
        }
    }

    func finish() {
        gate.signal()
        worker.runInLoopAsync { _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
    }
}
