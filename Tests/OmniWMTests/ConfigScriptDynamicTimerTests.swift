// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptDynamicTimerTests: XCTestCase {
    @MainActor private final class TimerRun {
        let evaluation: ConfigScriptEvaluation
        let generation: ConfigScriptGeneration
        let sleeper = ManualSleeper()
        private(set) var operations: [ConfigScriptDispatch.Operation] = []
        private(set) var errors: [ConfigScriptError] = []

        init(_ evaluation: ConfigScriptEvaluation) throws {
            self.evaluation = evaluation
            generation = try XCTUnwrap(evaluation.generation)
        }

        func start(
            onWaiting: @escaping @MainActor @Sendable () -> Void = {},
            onDelivery: @escaping @MainActor @Sendable (ConfigScriptInvocation) async -> Void = { _ in }
        ) async {
            let sleeper = sleeper
            await generation.startTimers(
                evaluation.timers, sleep: { try await sleeper.sleep(for: $0, onWaiting: onWaiting) },
                capture: { _ in
                    XCTFail("An undeclared read reached the snapshot builder")
                    return nil
                },
                deliver: { [weak self] result, _ in
                    guard let self else { return }
                    switch result {
                    case let .success(invocation):
                        operations.append(contentsOf: invocation.commands.map(\.operation))
                        await onDelivery(invocation)
                    case let .failure(error): errors.append(error)
                    }
                }
            )
        }

        func complete(wakes: Int) async {
            for _ in 0 ..< wakes { sleeper.resumeNext() }
            await generation.waitForTimers()
        }
    }

    var minimum: Double {
        Double(OMNI_CONFIG_TIMER_MINIMUM_SECONDS)
    }

    var reminder: Double {
        minimum * 2
    }

    private var limit: Int {
        Int(OMNI_CONFIG_TIMER_LIMIT)
    }

    private func load(_ lines: [String], loader: ConfigScriptLoader = ConfigScriptLoader()) async throws -> TimerRun {
        let evaluation = try await loader.evaluate(Data(lines.joined(separator: "\n").utf8), hyperMask: 0)
        return try TimerRun(evaluation)
    }

    func storeLocation() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("dynamic-timer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("script-store.json")
    }

    func testTimerOnlyGenerationRunsItsChildAfterTheStoreCommit() async throws {
        let location = try storeLocation()
        let message = "Child fired"
        let key = "parent.finished"
        let before = omni_config_live_vm_count()
        let run = try await load([
            "omniwm.timer({afterSeconds = \(minimum)}, function()",
            "    omniwm.timer({afterSeconds = \(reminder)}, function()",
            "        assert(omniwm.store.get('\(key)') == true)",
            "        omniwm.notify('\(message)')",
            "    end)",
            "    omniwm.store.set('\(key)', true)",
            "end)"
        ], loader: ConfigScriptLoader(store: ConfigScriptStore(fileURL: location)))

        await run.start()
        await run.complete(wakes: run.evaluation.timers.count + 1)

        XCTAssertTrue(run.errors.isEmpty)
        XCTAssertEqual(run.operations, [.native(.showNotice(message))])
        XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum), .seconds(reminder)])
        XCTAssertEqual(run.sleeper.pendingCount, 0)
        XCTAssertEqual(omni_config_live_vm_count(), before)
        let values = try JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: location))
        XCTAssertEqual(values, [key: true])
    }

    func testPublishedTimerCancellationSurvivesCallbackFailure() async throws {
        let start = "Start timer"
        let cancel = "Cancel timer"
        let refusal = "    error('cancelled before failure')"
        let lines = [
            "local published",
            "omniwm.command('\(start)', function()",
            "    published = omniwm.timer({afterSeconds = \(minimum)}, function() error('cancelled timer fired') end)",
            "end)",
            "omniwm.command('\(cancel)', function()",
            "    published.cancel()",
            refusal, "end)"
        ]
        let run = try await load(lines)
        let commands = run.evaluation.namedCommands
        let creator = try XCTUnwrap(commands.first { $0.name == start })
        let canceller = try XCTUnwrap(commands.first { $0.name == cancel })
        let sleeping = expectation(description: "Published timer is waiting")
        await run.start(onWaiting: { sleeping.fulfill() })
        _ = try await run.generation.invoke(function: creator.function, context: ConfigScriptContext())
        guard await expectCompletion(sleeping) else {
            await run.generation.stopTimers()
            await run.generation.waitForTimers()
            return
        }

        do {
            _ = try await run.generation.invoke(function: canceller.function, context: ConfigScriptContext())
            XCTFail("The cancelling callback should fail")
        } catch {
            XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: refusal)) + 1)
            XCTAssertTrue(error.message.contains("cancelled before failure"), error.message)
        }
        await joinCancelledTimers(run.generation, sleeper: run.sleeper)
        XCTAssertTrue(run.errors.isEmpty)
        XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
    }

    func testCancellingATimerInItsCreatingCallbackNeverSchedulesIt() async throws {
        let message = "Parent completed"
        let run = try await load([
            "omniwm.timer({afterSeconds = \(minimum)}, function()",
            "    local child = omniwm.timer({afterSeconds = \(reminder)}, function() error('cancelled child fired') end)",
            "    child.cancel()",
            "    child.cancel()",
            "    omniwm.notify('\(message)')",
            "end)"
        ])

        await run.start()
        await run.complete(wakes: run.evaluation.timers.count + 1)

        XCTAssertTrue(run.errors.isEmpty)
        XCTAssertEqual(run.operations, [.native(.showNotice(message))])
        XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
    }

    func testLuaFailureAndCPUBudgetRollBackNewTimerAndStoreChange() async throws {
        let failures = [("error('Parent failed')", "Parent failed"), ("while true do end", "CPU budget")]
        for (statement, message) in failures {
            let location = try storeLocation()
            let refusal = "    \(statement)"
            let lines = [
                "omniwm.timer({afterSeconds = \(minimum)}, function()",
                "    omniwm.timer({afterSeconds = \(reminder)}, function() error('discarded child fired') end)",
                "    omniwm.store.set('parent.finished', true)",
                "    omniwm.notify('discarded effect')",
                refusal, "end)"
            ]
            let run = try await load(lines, loader: ConfigScriptLoader(store: ConfigScriptStore(fileURL: location)))

            await run.start()
            await run.complete(wakes: run.evaluation.timers.count + 1)

            let error = try XCTUnwrap(run.errors.first)
            XCTAssertEqual(run.errors.count, 1)
            XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: refusal)) + 1)
            XCTAssertTrue(error.message.contains(message), error.message)
            XCTAssertTrue(run.operations.isEmpty)
            XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
            XCTAssertFalse(FileManager.default.fileExists(atPath: location.path))
        }
    }

    func testStoreFailureRollsBackNewTimer() async throws {
        let location = try storeLocation()
        let folder = location.deletingLastPathComponent()
        let existing = Data(#"{"same":false}"#.utf8)
        try existing.write(to: location)
        try FileManager.default.setAttributes([.posixPermissions: Int(S_IRUSR | S_IXUSR)], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: Int(S_IRWXU)], ofItemAtPath: folder.path) }
        let change = "    omniwm.store.set('same', true)"
        let lines = [
            "omniwm.timer({afterSeconds = \(minimum)}, function()",
            "    omniwm.timer({afterSeconds = \(reminder)}, function() error('discarded child fired') end)",
            change, "end)"
        ]
        let run = try await load(lines, loader: ConfigScriptLoader(store: ConfigScriptStore(fileURL: location)))

        await run.start()
        await run.complete(wakes: run.evaluation.timers.count + 1)

        let error = try XCTUnwrap(run.errors.first)
        XCTAssertEqual(run.errors.count, 1)
        XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: change)) + 1)
        XCTAssertTrue(error.message.hasPrefix(ConfigScriptStoreError.unwritable("").message), error.message)
        XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
        XCTAssertEqual(try Data(contentsOf: location), existing)
    }

    func testTimerCapacityIncludesTheFiringTimerAndPendingCreations() async throws {
        let child = "omniwm.timer({afterSeconds = \(reminder)}, function() end)"
        let overflow = "    \(child)"
        let lines = [
            "omniwm.timer({afterSeconds = \(minimum)}, function()",
            "    for i = 1, \(limit - 1) do \(child) end",
            overflow, "end)"
        ]
        let run = try await load(lines)

        await run.start()
        await run.complete(wakes: run.evaluation.timers.count + limit)

        let error = try XCTUnwrap(run.errors.first)
        XCTAssertEqual(run.errors.count, 1)
        XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: overflow)) + 1)
        XCTAssertTrue(error.message.contains("timer limit exceeded"), error.message)
        XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
    }

    func testFiringTimerKeepsItsSlotUntilDeliveryCompletes() async throws {
        let parent = "Parent is delivering"
        let overflow = "    omniwm.timer({afterSeconds = \(reminder)}, function() end)"
        let lines = [
            "omniwm.timer({afterSeconds = \(minimum)}, function() omniwm.notify('\(parent)') end)",
            "omniwm.command('Fill timer capacity', function()",
            "    for i = 1, \(limit - 1) do \(overflow) end",
            overflow, "end)"
        ]
        let run = try await load(lines)
        let command = try XCTUnwrap(run.evaluation.namedCommands.first)
        let delivered = expectation(description: "Parent timer began delivering")
        let release = AsyncStream<Void>.makeStream()
        defer { release.continuation.finish() }
        await run.start(onDelivery: { invocation in
            guard invocation.commands.map(\.operation) == [.native(.showNotice(parent))] else { return }
            delivered.fulfill()
            for await _ in release.stream {}
        })
        run.sleeper.resumeNext()
        guard await expectCompletion(delivered) else {
            release.continuation.finish()
            await run.generation.stopTimers()
            await run.generation.waitForTimers()
            return
        }

        do {
            _ = try await run.generation.invoke(function: command.function, context: ConfigScriptContext())
            XCTFail("The delivering timer's slot was reused")
        } catch {
            XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: overflow)) + 1)
            XCTAssertTrue(error.message.contains("timer limit exceeded"), error.message)
        }

        release.continuation.finish()
        await run.complete(wakes: limit)
        XCTAssertTrue(run.errors.isEmpty)
        XCTAssertEqual(run.operations, [.native(.showNotice(parent))])
        XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
    }

    func testTimersAndEffectsShareTheCallbackActionLimitInEitherOrder() async throws {
        let commandLimit = Int(OMNI_CONFIG_COMMAND_LIMIT)
        let notice = "omniwm.notify('staged effect')"
        let timer = "omniwm.timer({afterSeconds = \(reminder)}, function() error('discarded child fired') end)"
        let attempts = [
            ["    for i = 1, \(commandLimit) do \(notice) end", "    \(timer)"],
            ["    for i = 1, \(commandLimit - 1) do \(notice) end", "    \(timer)", "    \(notice)"]
        ]
        for attempt in attempts {
            let refusal = try XCTUnwrap(attempt.last)
            let lines = ["omniwm.timer({afterSeconds = \(minimum)}, function()"] + attempt + ["end)"]
            let run = try await load(lines)

            await run.start()
            await run.complete(wakes: run.evaluation.timers.count + 1)

            let error = try XCTUnwrap(run.errors.first)
            XCTAssertEqual(run.errors.count, 1)
            XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: refusal)) + 1)
            XCTAssertTrue(error.message.contains("callback command limit exceeded"), error.message)
            XCTAssertTrue(run.operations.isEmpty)
            XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
        }
    }

    func testExpiredHandleCannotCancelItsReplacementWhenAllSlotsAreReused() async throws {
        let message = "New timer fired"
        let run = try await load([
            "local cancelled",
            "local expired = omniwm.timer({afterSeconds = \(minimum)}, function()",
            "    cancelled = omniwm.timer({afterSeconds = \(reminder)}, function() error('cancelled child fired') end)",
            "    cancelled.cancel()",
            "end)",
            "omniwm.command('Fill timer capacity', function()",
            "    for i = 1, \(limit) do",
            "        omniwm.timer({afterSeconds = \(reminder)}, function() omniwm.notify('\(message)') end)",
            "    end",
            "    assert(not expired.rearm(\(reminder)))",
            "    assert(not cancelled.rearm(\(reminder)))",
            "    expired.cancel()",
            "    cancelled.cancel()",
            "end)"
        ])
        let command = try XCTUnwrap(run.evaluation.namedCommands.first)
        await run.start()
        await run.complete(wakes: run.evaluation.timers.count + 1)
        XCTAssertEqual(run.sleeper.requestedDurations, [.seconds(minimum)])
        _ = try await run.generation.invoke(function: command.function, context: ConfigScriptContext())
        await run.complete(wakes: limit)

        XCTAssertTrue(run.errors.isEmpty)
        XCTAssertEqual(run.operations, Array(repeating: .native(.showNotice(message)), count: limit))
        XCTAssertEqual(
            run.sleeper.requestedDurations,
            [.seconds(minimum)] + Array(repeating: .seconds(reminder), count: limit)
        )
        XCTAssertEqual(run.sleeper.pendingCount, 0)
    }
}
