// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptTimerRearmTests: XCTestCase {
    let minimum = Double(OMNI_CONFIG_TIMER_MINIMUM_SECONDS)

    func load(
        _ source: String, ignoresCancellation: Bool = false, loader: ConfigScriptLoader = ConfigScriptLoader()
    ) async throws -> ConfigScriptTimerRearmFixture {
        let evaluation = try await loader.evaluate(Data(source.utf8), hyperMask: 0)
        return try ConfigScriptTimerRearmFixture(evaluation, ignoresCancellation: ignoresCancellation)
    }

    func notices(_ messages: [String]) -> [ConfigScriptDispatch.Operation] {
        messages.map { .native(.showNotice($0)) }
    }

    func testLoadRearmUsesLastDelayWhenTheGenerationStarts() async throws {
        let first = minimum * 2
        let last = first + minimum
        let messages = ["First load-time firing", "Original interval"]
        let run = try await load("""
        local handle
        local first = true
        handle = omniwm.timer({ everySeconds = \(minimum) }, function()
            if first then
                first = false
                omniwm.notify("\(messages[0])")
            else
                handle.cancel()
                omniwm.notify("\(messages[1])")
            end
        end)
        assert(handle.rearm(\(first)))
        assert(handle.rearm(\(last)))
        """)
        defer { run.close() }

        run.clock.advance(.seconds(last))
        await run.start()
        for firing in messages.indices { try await run.elapse(firing) }
        await run.join()

        XCTAssertEqual(run.intervals, [.seconds(last), .seconds(minimum)])
        XCTAssertEqual(run.operations, notices(messages))
        XCTAssertTrue(run.errors.isEmpty)
    }

    func testLateSupersededWakeKeepsOnlyTheNewestDeadline() async throws {
        let initial = minimum * 2
        let last = initial + minimum
        let first = last + minimum
        let message = "Rescheduled timer fired"
        let run = try await load("""
        local handle = omniwm.timer({ afterSeconds = \(initial) }, function() omniwm.notify('\(message)') end)
        omniwm.command("First delay", function() assert(handle.rearm(\(first))) end)
        omniwm.command("Last delay", function() assert(handle.rearm(\(last))) end)
        """, ignoresCancellation: true)
        defer { run.close() }
        await run.start()
        let original = try await run.interval(0)
        XCTAssertEqual(original, .seconds(initial))

        run.clock.advance(.seconds(minimum))
        try await run.invoke("First delay")
        await run.waitForCancellation(0)
        run.clock.advance(.seconds(minimum))
        try await run.invoke("Last delay")
        XCTAssertEqual(run.pendingCount, 1)
        XCTAssertEqual(run.intervals, [original])

        let elapsedSinceLastRearm = minimum
        run.clock.advance(.seconds(elapsedSinceLastRearm))
        try run.wake(0)
        let remaining = try await run.interval(1)
        XCTAssertEqual(remaining, .seconds(last - elapsedSinceLastRearm))
        XCTAssertTrue(run.operations.isEmpty)

        try await run.elapse(1)
        await run.join()
        XCTAssertEqual(run.cancelled, [0])
        XCTAssertEqual(run.intervals, [original, remaining])
        XCTAssertEqual(run.operations, notices([message]))
        XCTAssertTrue(run.errors.isEmpty)
    }

    func testRearmDuringCaptureDiscardsTheEarlierSnapshot() async throws {
        let fixture = try ConfigScriptCallbackQueueTests.Fixture(test: self)
        let (earlier, latest) = try workspaceCaptures(in: fixture)
        let shifted = minimum * 2
        let command = "Reset during capture"
        let run = try await load("""
        local handle = omniwm.timer({ afterSeconds = \(minimum) }, function(ctx)
            assert(type(ctx.workspaces) == "table" and next(ctx.workspaces) ~= nil)
            omniwm.notify(ctx.workspace)
        end, { reads = { "workspaces" } })
        omniwm.command("\(command)", function() assert(handle.rearm(\(shifted))) end)
        """)
        defer { run.close() }
        let generation = run.generation
        let reset = try XCTUnwrap(run.evaluation.namedCommands.first { $0.name == command })
        let entered = AsyncStream<Void>.makeStream()
        let rearmed = DispatchSemaphore(value: 0)
        let edit = Task.detached {
            defer { rearmed.signal() }
            var arrivals = entered.stream.makeAsyncIterator()
            if await arrivals.next() != nil {
                _ = try await generation.invoke(function: reset.function, context: ConfigScriptContext())
            }
        }
        defer {
            entered.continuation.finish()
            edit.cancel()
        }
        var captures = 0
        await run.start(capture: { reads in
            XCTAssertEqual(reads, .workspaces)
            captures += 1
            if captures == 1 {
                entered.continuation.yield(())
                XCTAssertEqual(rearmed.wait(timeout: .now() + failureBound), .success)
                return earlier
            }
            return latest
        })

        try await run.elapse(0)
        let afterCapture = try await run.interval(1)
        entered.continuation.finish()
        try await edit.value
        XCTAssertEqual(afterCapture, .seconds(shifted))
        XCTAssertTrue(run.operations.isEmpty)

        try await run.elapse(1)
        await run.join()
        XCTAssertEqual(captures, 2)
        XCTAssertEqual(run.intervals, [.seconds(minimum), .seconds(shifted)])
        XCTAssertEqual(run.operations, notices([fixture.destination]))
        XCTAssertTrue(run.errors.isEmpty)
    }

    private func workspaceCaptures(
        in fixture: ConfigScriptCallbackQueueTests.Fixture
    ) throws -> (ConfigScriptCapture, ConfigScriptCapture) {
        let controller = fixture.controller
        var pool = ConfigScriptSnapshotPool()
        func captureWorkspace(_ name: String) throws -> ConfigScriptCapture {
            let target = controller.configScriptTarget()
            XCTAssertEqual(target.context.workspace, name)
            let snapshot = try XCTUnwrap(controller.configScriptSnapshot(
                reads: .workspaces,
                target: target,
                pool: &pool
            ))
            return ConfigScriptCapture(target: target, snapshot: snapshot)
        }
        let earlier = try captureWorkspace(fixture.origin)
        let monitor = try XCTUnwrap(controller.workspaceManager.monitors.first)
        let destination = try XCTUnwrap(controller.workspaceManager.workspaceId(named: fixture.destination))
        XCTAssertTrue(controller.workspaceManager.setActiveWorkspace(destination, on: monitor.id))
        return try (earlier, captureWorkspace(fixture.destination))
    }

    func testOneShotRearmsItselfOrDuringDeliveryAndRunsOnceAfterAnExpiredDeadline() async throws {
        for selfRearms in [true, false] {
            try await checkOneShotDelivery(selfRearms: selfRearms)
        }
    }

    private func checkOneShotDelivery(selfRearms: Bool) async throws {
        let delay = minimum * 2
        let ownRearm = selfRearms ? "assert(handle.rearm(\(delay)))" : ""
        let first = "First firing"
        let second = "Second firing"
        let command = "Reset during delivery"
        let run = try await load("""
        local handle
        local first = true
        handle = omniwm.timer({ afterSeconds = \(minimum) }, function()
            if first then
                first = false
                \(ownRearm)
                omniwm.notify("\(first)")
            else
                omniwm.notify("\(second)")
            end
        end)
        omniwm.command("\(command)", function() assert(handle.rearm(\(delay))) end)
        """)
        defer { run.close() }
        let delivering = expectation(description: "First firing reached delivery")
        let release = AsyncStream<Void>.makeStream()
        defer { release.continuation.finish() }
        let firstDelivery = notices([first])
        await run.start(onDelivery: { invocation in
            if invocation.commands.map(\.operation) == firstDelivery {
                delivering.fulfill()
                for await _ in release.stream {}
            }
        })

        try await run.elapse(0)
        let status = await XCTWaiter.fulfillment(of: [delivering], timeout: failureBound)
        XCTAssertEqual(status, .completed)
        guard status == .completed else { return }
        if !selfRearms { try await run.invoke(command) }
        run.clock.advance(.seconds(delay + minimum))
        XCTAssertEqual(run.operations, firstDelivery)
        XCTAssertEqual(run.intervals, [.seconds(minimum)])
        XCTAssertEqual(run.pendingCount, 0)
        release.continuation.finish()

        await run.join()
        XCTAssertEqual(run.intervals, [.seconds(minimum)])
        XCTAssertEqual(run.operations, notices([first, second]))
        XCTAssertTrue(run.errors.isEmpty)
    }

    func testRepeatingTimerRestoresItsOriginalCadenceAfterTheOverride() async throws {
        let period = minimum * 2
        let override = period + minimum
        let messages = ["Initial", "Overridden", "Original cadence"]
        let sourceMessages = messages.map(\.debugDescription).joined(separator: ", ")
        let run = try await load("""
        local handle
        local messages = { \(sourceMessages) }
        local firing = 0
        handle = omniwm.timer({ everySeconds = \(period) }, function()
            firing += 1
            if firing == 1 then
                assert(handle.rearm(\(override)))
            elseif firing == #messages then
                handle.cancel()
            end
            omniwm.notify(messages[firing])
        end)
        """)
        defer { run.close() }
        let second = notices([messages[1]])
        let deliveryTime = Duration.seconds(period + override)
        let clock = run.clock
        await run.start(onDelivery: { invocation in
            if invocation.commands.map(\.operation) == second { clock.advance(deliveryTime) }
        })

        for firing in messages.indices { try await run.elapse(firing) }
        await run.join()

        XCTAssertEqual(run.intervals, [.seconds(period), .seconds(override), .seconds(period)])
        XCTAssertEqual(run.operations, notices(messages))
        XCTAssertTrue(run.errors.isEmpty)
    }
}
