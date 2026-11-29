// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
final class LauncherCaptureTests: XCTestCase {
    func testLiteralArgumentsAndNonzeroExitKeepSeparateRawStreams() async throws {
        let code: Int32 = 7
        let byte = UInt8.max
        let literal = ["has spaces", "$HOME", "*.txt; false", "雪", "line\nbreak"]
        let command = try LauncherCaptureTestSupport.command(["literal", String(code), String(byte)] + literal)
        let result = try await CaptureRun(command).result()
        XCTAssertEqual(result.status, .exited)
        XCTAssertEqual(result.code, code)
        XCTAssertNil(result.signal)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.stdout, Data(literal.flatMap { Array($0.utf8) + [0] }))
        XCTAssertEqual(result.stderr, Data([byte]))
        XCTAssertFalse(result.stdoutTruncated)
        XCTAssertFalse(result.stderrTruncated)
    }

    func testStreamsDrainIndependentlyAfterTheirCaps() async throws {
        let limit = LauncherProcess.captureStreamLimit
        let bytes = [UInt8(ascii: "o"), UInt8(ascii: "e")]
        for counts in [[limit * 2, limit], [limit, limit * 2]] {
            let lengthsAndBytes = zip(counts, bytes).flatMap { [String($0.0), String($0.1)] }
            let command = try LauncherCaptureTestSupport.command(["sized"] + lengthsAndBytes)
            let result = try await CaptureRun(command).result()
            XCTAssertEqual(result.status, .exited)
            XCTAssertEqual(result.code, EXIT_SUCCESS)
            XCTAssertEqual(result.stdout, Data(repeating: bytes[0], count: min(counts[0], limit)))
            XCTAssertEqual(result.stderr, Data(repeating: bytes[1], count: min(counts[1], limit)))
            XCTAssertEqual(result.stdoutTruncated, counts[0] > limit)
            XCTAssertEqual(result.stderrTruncated, counts[1] > limit)
        }
    }

    func testSignalAndLaunchFailureHaveDistinctResults() async throws {
        let signal = SIGKILL
        let signalCommand = try LauncherCaptureTestSupport.command(["signal", String(signal)])
        let stopped = try await CaptureRun(signalCommand).result()
        XCTAssertEqual(stopped.status, .signaled)
        XCTAssertEqual(stopped.signal, signal)
        XCTAssertNil(stopped.code)
        XCTAssertNil(stopped.error)

        let missing = try LauncherCaptureTestSupport.executable.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString)
        let failed = try await CaptureRun([missing.path]).result()
        XCTAssertEqual(failed.status, .launchFailed)
        XCTAssertNil(failed.code)
        XCTAssertNil(failed.signal)
        XCTAssertNotNil(failed.error)
    }

    func testExitClosesInheritedStreamsWithTheirAvailableBytes() async throws {
        let control = try LauncherCaptureControl()
        let stdout = "direct child output"
        let stderr = "direct child error"
        let capture = CaptureRun(try control.inheritCommand(stdout: stdout, stderr: stderr))
        defer { capture.task.cancel() }
        let descendant = try await control.waitForChild()
        let exited = XCTestExpectation(description: "The held descendant exited after release")
        let source = DispatchSource.makeProcessSource(identifier: descendant, eventMask: .exit, queue: .global())
        source.setEventHandler { @Sendable in exited.fulfill() }
        source.resume()
        defer { source.cancel() }
        let result = try await capture.result()
        XCTAssertEqual(result.status, .exited)
        XCTAssertEqual(result.stdout, Data(stdout.utf8))
        XCTAssertEqual(result.stderr, Data(stderr.utf8))
        XCTAssertTrue(result.stdoutTruncated)
        XCTAssertTrue(result.stderrTruncated)
        XCTAssertEqual(kill(descendant, 0), 0)
        try control.release()
        let outcome = await XCTWaiter.fulfillment(of: [exited], timeout: failureBound)
        XCTAssertEqual(outcome, .completed)
    }

    func testControlledDeadlineReportsOneResultAndReapsDirectChild() async throws {
        let control = try LauncherCaptureControl()
        let expiry = LauncherExpiry()
        let capture = CaptureRun(try control.holdCommand(), expiry: expiry)
        defer { capture.task.cancel() }
        let child = try await control.waitForChild()
        expiry.fire()
        expiry.fire()
        let result = try await capture.result()
        XCTAssertEqual(result.status, .timedOut)
        XCTAssertNil(result.code)
        XCTAssertNil(result.signal)
        XCTAssertNotNil(result.error)
        LauncherCaptureTestSupport.assertReaped(child)
    }

    func testCancellationSuppressesResultAndReapsDirectChild() async throws {
        let control = try LauncherCaptureControl()
        let capture = CaptureRun(try control.holdCommand())
        defer { capture.task.cancel() }
        let child = try await control.waitForChild()
        capture.task.cancel()
        let (submitted, results) = try await capture.settled()
        XCTAssertFalse(submitted)
        XCTAssertTrue(results.isEmpty)
        LauncherCaptureTestSupport.assertReaped(child)
    }
}

@MainActor
struct CaptureRun {
    private final class Results: Sendable {
        let values = Mutex<[LauncherCaptureResult]>([])
    }

    let task: Task<Bool, Never>
    private let completion: XCTestExpectation
    private let results: Results

    init(_ command: [String], expiry: LauncherExpiry? = nil) {
        let completion = XCTestExpectation(description: "The capture operation released the direct child")
        let results = Results()
        task = Task {
            let submitted = await LauncherProcess.capture(command, expiry: expiry) { result in
                results.values.withLock { $0.append(result) }
            }
            completion.fulfill()
            return submitted
        }
        self.completion = completion
        self.results = results
    }

    func result(file: StaticString = #filePath, line: UInt = #line) async throws -> LauncherCaptureResult {
        let (submitted, values) = try await settled(file: file, line: line)
        XCTAssertTrue(submitted, file: file, line: line)
        XCTAssertEqual(values.count, 1, file: file, line: line)
        return try XCTUnwrap(values.first, file: file, line: line)
    }

    func settled(
        file: StaticString = #filePath, line: UInt = #line
    ) async throws -> (Bool, [LauncherCaptureResult]) {
        let outcome = await XCTWaiter.fulfillment(of: [completion], timeout: failureBound)
        XCTAssertEqual(outcome, .completed, file: file, line: line)
        guard outcome == .completed else {
            task.cancel()
            throw CancellationError()
        }
        return (await task.value, results.values.withLock { $0 })
    }
}
