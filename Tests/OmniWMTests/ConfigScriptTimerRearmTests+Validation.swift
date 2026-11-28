// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

extension ConfigScriptTimerRearmTests {
    func testRearmStrictlyValidatesArityAndIntervalAtTheCallLine() async throws {
        let loader = ConfigScriptLoader()
        let declaration = "local handle = omniwm.timer({ afterSeconds = \(minimum) }, function() end)"
        let nanosecondsPerSecond = Int64((Duration.seconds(1) / .nanoseconds(1)).rounded())
        let longest = Int64.max / nanosecondsPerSecond
        let calls = [
            "handle.rearm()",
            "handle.rearm(\(minimum), \(minimum))",
            "handle.rearm(nil)",
            "handle.rearm('\(minimum)')",
            "handle.rearm({ afterSeconds = \(minimum) })",
            "handle.rearm(\(minimum / 2))",
            "handle.rearm(0 / 0)",
            "handle.rearm(math.huge)",
            "handle.rearm(\(longest + 1))"
        ]
        for call in calls {
            let lines = [declaration, call]
            do {
                _ = try await loader.evaluate(Data(lines.joined(separator: "\n").utf8), hyperMask: 0)
                XCTFail("Invalid rearm was accepted: \(call)")
            } catch let error as ConfigScriptError {
                XCTAssertEqual(error.line, lines.count, call)
                XCTAssertTrue(
                    error.message.contains("rearm") || error.message.contains("timer interval"),
                    error.message
                )
            }
        }

        let frozen = try await loader.evaluate(Data("""
        \(declaration)
        assert(not pcall(function() handle.rearm = nil end))
        assert(handle.rearm(\(minimum)))
        assert(handle.rearm(\(longest)))
        handle.cancel()
        assert(not handle.rearm(\(minimum)))
        """.utf8), hyperMask: 0)
        XCTAssertTrue(frozen.timers.isEmpty)
        XCTAssertNil(frozen.generation)
    }

    func testTimerCreatedAndRearmedInOneCallbackUsesOnlyTheNewDelay() async throws {
        let superseded = minimum * 2
        let replacement = superseded + minimum
        let message = "New timer fired"
        let command = "Create and rearm"
        let run = try await load("""
        omniwm.command("\(command)", function()
            local handle = omniwm.timer({ afterSeconds = \(minimum) }, function() omniwm.notify('\(message)') end)
            assert(handle.rearm(\(superseded)))
            assert(handle.rearm(\(replacement)))
        end)
        """)
        defer { run.close() }

        await run.start()
        try await run.invoke(command)
        try await run.elapse(0)
        await run.join()

        XCTAssertEqual(run.intervals, [.seconds(replacement)])
        XCTAssertEqual(run.operations, notices([message]))
        XCTAssertTrue(run.errors.isEmpty)
    }

    func testTerminalCancellationDiscardsRearmEvenWhenTheCallbackFails() async throws {
        let replacement = minimum * 2
        let command = "Rearm then cancel"
        let cancelAgain = "Cancel is terminal"
        let failure = "Cancelled before failing"
        let run = try await load("""
        local handle = omniwm.timer({ afterSeconds = \(minimum) }, function() error('cancelled timer fired') end)
        omniwm.command("\(command)", function()
            assert(handle.rearm(\(replacement)))
            handle.cancel()
            assert(not handle.rearm(\(replacement)))
            error("\(failure)")
        end)
        omniwm.command("\(cancelAgain)", function() assert(not handle.rearm(\(replacement))) end)
        """)
        defer { run.close() }
        await run.start()
        let original = try await run.interval(0)
        XCTAssertEqual(original, .seconds(minimum))

        do {
            try await run.invoke(command)
            XCTFail("The cancelling callback did not fail")
        } catch let error as ConfigScriptError {
            XCTAssertTrue(error.message.contains(failure), error.message)
        }
        await run.waitForCancellation(0)
        await run.join()
        try await run.invoke(cancelAgain)
        XCTAssertEqual(run.intervals, [original])
        XCTAssertTrue(run.operations.isEmpty)
        XCTAssertTrue(run.errors.isEmpty)
    }

    func testLuaAndStoreFailuresKeepTheOriginalWait() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("timer-rearm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let store = ConfigScriptStore(fileURL: directory.appendingPathComponent("script-store.json"))
        let saved = Data(#"{"ready":false}"#.utf8)
        try saved.write(to: store.fileURL)
        try FileManager.default.setAttributes([.posixPermissions: Int(S_IRUSR | S_IXUSR)], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: Int(S_IRWXU)], ofItemAtPath: directory.path)
        }
        let attempts = [
            (statement: "error('failed rearm')", message: "failed rearm"),
            (statement: "omniwm.store.set('ready', true)", message: ConfigScriptStoreError.unwritable("").message)
        ]
        for attempt in attempts {
            try await assertRejectedRearm(
                before: attempt.statement, message: attempt.message, loader: ConfigScriptLoader(store: store)
            )
        }
        XCTAssertEqual(try Data(contentsOf: store.fileURL), saved)
    }

    private func assertRejectedRearm(before failure: String, message: String, loader: ConfigScriptLoader) async throws {
        let replacement = minimum * 2
        let command = "Rejected rearm"
        let original = "Original timer fired"
        let rejected = "    \(failure)"
        let lines = [
            "local handle = omniwm.timer({ afterSeconds = \(minimum) }, function() omniwm.notify('\(original)') end)",
            "omniwm.command('\(command)', function()",
            "    assert(handle.rearm(\(replacement)))",
            rejected, "end)"
        ]
        let run = try await load(lines.joined(separator: "\n"), loader: loader)
        defer { run.close() }
        await run.start()
        let initial = try await run.interval(0)
        XCTAssertEqual(initial, .seconds(minimum))

        do {
            try await run.invoke(command)
            XCTFail("The callback did not fail")
        } catch let error as ConfigScriptError {
            XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: rejected)) + 1)
            XCTAssertTrue(error.message.contains(message), error.message)
        }

        try await run.elapse(0)
        await run.join()
        XCTAssertEqual(run.intervals, [initial])
        XCTAssertTrue(run.cancelled.isEmpty)
        XCTAssertEqual(run.operations, notices([original]))
        XCTAssertTrue(run.errors.isEmpty)
    }

    func testRetirementDropsRearmAfterAnUncooperativeSleepEventuallyWakes() async throws {
        let replacement = minimum * 2
        let command = "Reset timer"
        let run = try await load("""
        local handle = omniwm.timer({ afterSeconds = \(minimum) }, function() error("retired timer fired") end)
        omniwm.command("\(command)", function() assert(handle.rearm(\(replacement))) end)
        """, ignoresCancellation: true)
        defer { run.close() }
        await run.start()
        let original = try await run.interval(0)
        XCTAssertEqual(original, .seconds(minimum))

        try await run.invoke(command)
        await run.waitForCancellation(0)
        await run.generation.stopTimers()
        run.clock.advance(.seconds(replacement))
        try run.wake(0)
        await run.join()
        XCTAssertEqual(run.intervals, [original])
        XCTAssertTrue(run.operations.isEmpty)
        XCTAssertTrue(run.errors.isEmpty)
    }

    func testRearmSharesTheCallbackCommandBudget() async throws {
        let limit = Int(OMNI_CONFIG_COMMAND_LIMIT)
        let command = "Refused rearm"
        let original = "Original timer fired"
        let refused = "    handle.rearm(\(minimum * 2))"
        let lines = [
            "local handle = omniwm.timer({ afterSeconds = \(minimum) }, function() omniwm.notify('\(original)') end)",
            "omniwm.command('\(command)', function()",
            "    for i = 1, \(limit) do omniwm.notify('discarded effect') end",
            refused, "end)"
        ]
        let run = try await load(lines.joined(separator: "\n"))
        defer { run.close() }
        await run.start()
        let initial = try await run.interval(0)
        XCTAssertEqual(initial, .seconds(minimum))

        do {
            try await run.invoke(command)
            XCTFail("The rearm did not count against the command budget")
        } catch let error as ConfigScriptError {
            XCTAssertEqual(error.line, try XCTUnwrap(lines.firstIndex(of: refused)) + 1)
            XCTAssertTrue(error.message.contains("callback command limit exceeded"), error.message)
        }

        try await run.elapse(0)
        await run.join()
        XCTAssertEqual(run.intervals, [initial])
        XCTAssertEqual(run.operations, notices([original]))
        XCTAssertTrue(run.errors.isEmpty)
    }
}
