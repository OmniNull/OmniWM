// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
final class ConfigScriptTimerRearmFixture {
    final class Clock: Sendable {
        private let start = ContinuousClock.now
        private let elapsed = Mutex(Duration.zero)

        func now() -> ContinuousClock.Instant {
            start.advanced(by: elapsed.withLock { $0 })
        }

        func advance(_ interval: Duration) {
            elapsed.withLock { $0 += interval }
        }
    }

    let clock = Clock()
    let evaluation: ConfigScriptEvaluation
    let generation: ConfigScriptGeneration
    private let ignoresCancellation: Bool
    private var observers: [Int: XCTestExpectation] = [:]
    private var cancellationObservers: [Int: XCTestExpectation] = [:]
    private var waits: [Int: CheckedContinuation<Void, Error>] = [:]
    private var isClosed = false
    private(set) var intervals: [Duration] = []
    private(set) var cancelled: [Int] = []
    private(set) var operations: [ConfigScriptDispatch.Operation] = []
    private(set) var errors: [ConfigScriptError] = []

    var pendingCount: Int {
        waits.count
    }

    init(_ evaluation: ConfigScriptEvaluation, ignoresCancellation: Bool = false) throws {
        self.evaluation = evaluation
        self.ignoresCancellation = ignoresCancellation
        generation = try XCTUnwrap(evaluation.generation)
    }

    func start(
        capture: @escaping ConfigScriptTimerCapture = { _ in
            XCTFail("A timer without reads requested a snapshot")
            return nil
        },
        onDelivery: @escaping @MainActor @Sendable (ConfigScriptInvocation) async -> Void = { _ in }
    ) async {
        let clock = clock
        await generation.startTimers(
            evaluation.timers,
            sleep: { [weak self] interval in
                guard let self else { throw CancellationError() }
                try await sleep(interval)
            },
            now: { clock.now() },
            capture: capture,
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

    private func sleep(_ interval: Duration) async throws {
        guard !isClosed else { throw CancellationError() }
        try Task.checkCancellation()
        let index = intervals.count
        intervals.append(interval)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waits[index] = continuation
                observers[index]?.fulfill()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self else { return }
                cancelled.append(index)
                cancellationObservers[index]?.fulfill()
                if !ignoresCancellation { waits.removeValue(forKey: index)?.resume(throwing: CancellationError()) }
            }
        }
    }

    func interval(_ index: Int, file: StaticString = #filePath, line: UInt = #line) async throws -> Duration {
        if intervals.count <= index {
            let arrived = XCTestExpectation(description: "Timer wait \(index) started")
            observers[index] = arrived
            defer { observers[index] = nil }
            let result = await XCTWaiter.fulfillment(of: [arrived], timeout: failureBound)
            XCTAssertEqual(result, .completed, file: file, line: line)
        }
        return try XCTUnwrap(intervals.indices.contains(index) ? intervals[index] : nil, file: file, line: line)
    }

    func waitForCancellation(_ index: Int, file: StaticString = #filePath, line: UInt = #line) async {
        guard !cancelled.contains(index) else { return }
        let cancellation = XCTestExpectation(description: "Timer wait \(index) was asked to cancel")
        cancellationObservers[index] = cancellation
        defer { cancellationObservers[index] = nil }
        let result = await XCTWaiter.fulfillment(of: [cancellation], timeout: failureBound)
        XCTAssertEqual(result, .completed, file: file, line: line)
    }

    func wake(_ index: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        try XCTUnwrap(waits.removeValue(forKey: index), file: file, line: line).resume()
    }

    func elapse(_ index: Int) async throws {
        let interval = try await interval(index)
        clock.advance(interval)
        try wake(index)
    }

    func invoke(_ name: String) async throws {
        let command = try XCTUnwrap(evaluation.namedCommands.first { $0.name == name })
        _ = try await generation.invoke(function: command.function, context: ConfigScriptContext())
    }

    func join(file: StaticString = #filePath, line: UInt = #line) async {
        let returned = XCTestExpectation(description: "All timer jobs exited")
        let joining = Task {
            await generation.waitForTimers()
            returned.fulfill()
        }
        let result = await XCTWaiter.fulfillment(of: [returned], timeout: failureBound)
        XCTAssertEqual(result, .completed, file: file, line: line)
        if result != .completed { close() }
        await joining.value
        XCTAssertEqual(pendingCount, 0, file: file, line: line)
    }

    func close() {
        generation.retireTimers()
        isClosed = true
        let waiting = waits.values
        waits.removeAll()
        for waiter in waiting { waiter.resume(throwing: CancellationError()) }
    }
}
