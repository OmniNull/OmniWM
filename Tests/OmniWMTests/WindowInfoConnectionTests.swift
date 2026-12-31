// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import Synchronization
import XCTest

private final class WindowInfoConnectionProbe: Sendable {
    private let events = Mutex<[String]>([])

    func record(_ event: String) {
        events.withLock { $0.append(event) }
    }

    var recorded: [String] {
        events.withLock { $0 }
    }
}

extension FallbackFiringRecorder {
    func firings(of key: String) -> Int {
        let entry = "  \(key)="
        return dump().split(separator: "\n").first { $0.hasPrefix(entry) }
            .flatMap { Int($0.dropFirst(entry.count)) } ?? 0
    }
}

@MainActor
final class WindowInfoConnectionTests: XCTestCase {
    func testConnectionIsCreatedLazilyReusedAndReleasedOffMain() async throws {
        let probe = WindowInfoConnectionProbe()
        let released = expectation(description: "owned connection released")
        var connection: SkyLight.WindowInfoConnection? = SkyLight.WindowInfoConnection(
            mainConnectionId: 1,
            create: {
                XCTAssertFalse(Thread.isMainThread)
                probe.record("create")
                return (.success, 42)
            },
            release: {
                XCTAssertFalse(Thread.isMainThread)
                probe.record("release \($0)")
                released.fulfill()
            }
        )
        XCTAssertTrue(probe.recorded.isEmpty)
        for _ in 0 ..< 2 {
            let result = try await connection?.perform { cid in
                XCTAssertFalse(Thread.isMainThread)
                probe.record("read \(cid)")
                return [77: WindowServerInfo(id: 77, pid: 1234, level: 8, frame: .zero)]
            }
            XCTAssertEqual(result?[77]?.level, 8)
        }
        connection = nil
        await fulfillment(of: [released], timeout: failureBound)
        XCTAssertEqual(probe.recorded, ["create", "read 42", "read 42", "release 42"])
    }

    func testAHeldPictureLeavesWindowQueriesRunning() async throws {
        let pictures = SkyLight.WindowInfoConnection(
            mainConnectionId: 1, queue: DispatchQueue(label: name), create: { (.success, 42) }, release: { _ in }
        )
        let gate = DispatchSemaphore(value: 0)
        let held = expectation(description: "picture held")
        let picture = Task {
            try await pictures.perform { cid in
                held.fulfill()
                gate.wait()
                return cid
            }
        }
        await fulfillment(of: [held], timeout: failureBound)
        let answered = expectation(description: "window query answered")
        let query = Task {
            defer { answered.fulfill() }
            return try await SkyLight.performWindowInfoQuery { [UInt32: WindowServerInfo]() }
        }
        await fulfillment(of: [answered], timeout: failureBound)
        gate.signal()
        let windows = try await query.value
        XCTAssertEqual(windows?.isEmpty, true)
        let connectionId = try await picture.value
        XCTAssertEqual(connectionId, 42)
    }

    func testFailedOrInvalidCreationCannotReadOrReleaseMainConnection() async throws {
        for (error, cid): (CGError, Int32) in [(.failure, 42), (.success, 0), (.success, 1)] {
            let probe = WindowInfoConnectionProbe()
            var connection: SkyLight.WindowInfoConnection? = SkyLight.WindowInfoConnection(
                mainConnectionId: 1,
                create: {
                    probe.record("create")
                    return (error, cid)
                },
                release: { probe.record("release \($0)") }
            )
            let result = try await connection?.perform { cid in
                probe.record("read \(cid)")
                return [UInt32: WindowServerInfo]()
            }
            XCTAssertNil(result)
            connection = nil
            _ = try await SkyLight.performWindowInfoQuery { [UInt32: WindowServerInfo]() }
            XCTAssertEqual(probe.recorded, ["create"])
        }
    }

    func testOnScreenWindowsNeedAConnection() {
        for (error, cid): (CGError, Int32) in [(.failure, 42), (.success, 0), (.success, 1)] {
            let connection = SkyLight.WindowInfoConnection(
                mainConnectionId: 1, queries: SkyLight.shared.queries, create: { (error, cid) }, release: { _ in }
            )
            XCTAssertFalse(connection.visitOnScreenWindows { _ in
                XCTFail("A refused connection has no windows to visit")
                return true
            })
        }
    }

    func testOnScreenWindowsWithoutTheirQueryOpenNoConnection() {
        let probe = WindowInfoConnectionProbe()
        let connection = SkyLight.WindowInfoConnection(
            mainConnectionId: 1,
            create: {
                probe.record("create")
                return (.success, 42)
            },
            release: { probe.record("release \($0)") }
        )
        XCTAssertFalse(connection.visitOnScreenWindows { _ in true })
        XCTAssertTrue(probe.recorded.isEmpty)
    }

    func testTheWindowListTakingOverIsRecorded() {
        let recorded = FallbackFiringRecorder.shared.firings(of: "onScreenWindowQueryFailed")
        XCTAssertEqual(
            SkyLight.visitOnScreenWindows(on: nil) { _ in true },
            OnScreenWindow.visitWindowList { _ in true }
        )
        XCTAssertEqual(FallbackFiringRecorder.shared.firings(of: "onScreenWindowQueryFailed"), recorded + 1)
    }

    func testUnusedConnectionDoesNotCreateOrRelease() async throws {
        let probe = WindowInfoConnectionProbe()
        var connection: SkyLight.WindowInfoConnection? = SkyLight.WindowInfoConnection(
            mainConnectionId: 1,
            create: {
                probe.record("create")
                return (.success, 42)
            },
            release: { probe.record("release \($0)") }
        )
        XCTAssertNotNil(connection)
        connection = nil
        _ = try await SkyLight.performWindowInfoQuery { [UInt32: WindowServerInfo]() }
        XCTAssertTrue(probe.recorded.isEmpty)
    }

    func testCancelledEnteredReadRetainsConnectionUntilItReturns() async throws {
        let probe = WindowInfoConnectionProbe()
        let entered = expectation(description: "read entered")
        let released = expectation(description: "release after read")
        let gate = DispatchSemaphore(value: 0)
        var connection: SkyLight.WindowInfoConnection? = SkyLight.WindowInfoConnection(
            mainConnectionId: 1,
            create: {
                probe.record("create")
                return (.success, 42)
            },
            release: {
                XCTAssertFalse(Thread.isMainThread)
                probe.record("release \($0)")
                released.fulfill()
            }
        )
        let task = Task { [owner = try XCTUnwrap(connection)] in
            try await owner.perform { cid in
                probe.record("read \(cid)")
                entered.fulfill()
                XCTAssertEqual(gate.wait(timeout: .now() + 2), .success)
                probe.record("read finished")
                return [77: WindowServerInfo(id: 77, pid: 1234, level: 8, frame: .zero)]
            }
        }
        await fulfillment(of: [entered], timeout: failureBound)
        connection = nil
        task.cancel()
        XCTAssertEqual(probe.recorded, ["create", "read 42"])
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled evidence must not be published")
        } catch is CancellationError {
        }
        await fulfillment(of: [released], timeout: failureBound)
        XCTAssertEqual(probe.recorded, ["create", "read 42", "read finished", "release 42"])
    }

    func testCancellationWhileQueueBlockedSkipsConnectionCreationAndRead() async throws {
        let entered = expectation(description: "queue occupied")
        let gate = DispatchSemaphore(value: 0)
        let blocker = Task {
            try await SkyLight.performWindowInfoQuery {
                entered.fulfill()
                XCTAssertEqual(gate.wait(timeout: .now() + 2), .success)
                return [UInt32: WindowServerInfo]()
            }
        }
        await fulfillment(of: [entered], timeout: failureBound)
        let probe = WindowInfoConnectionProbe()
        let connection = SkyLight.WindowInfoConnection(
            mainConnectionId: 1,
            create: {
                probe.record("create")
                return (.success, 42)
            },
            release: { probe.record("release \($0)") }
        )
        let scheduled = expectation(description: "read scheduled")
        let task = Task {
            scheduled.fulfill()
            return try await connection.perform { cid in
                probe.record("read \(cid)")
                return [UInt32: WindowServerInfo]()
            }
        }
        await fulfillment(of: [scheduled], timeout: failureBound)
        task.cancel()
        gate.signal()
        _ = try await blocker.value
        do {
            _ = try await task.value
            XCTFail("Cancelled queued query must not run")
        } catch is CancellationError {
        }
        XCTAssertTrue(probe.recorded.isEmpty)
    }

    #if OMNIWM_LIVE_CHECKS
        func testLiveDedicatedConnectionReadsForeignWindowMetadata() async throws {
            let sky = SkyLight.shared
            defer { sky.stopWindowInfoQueries() }
            let windows = sky.queryAllVisibleWindows().filter {
                $0.pid != getpid() && $0.pid > 0 && $0.level == 0 && $0.frame.width > 0 && $0.frame.height > 0
            }.prefix(8)
            let ids = Set(windows.map(\.id))
            guard !ids.isEmpty else { throw MissingTestPrerequisite("No visible foreign application windows") }
            let expected = try XCTUnwrap(sky.queryWindowInfo(windowIds: ids))
            let result = try await sky.queryWindowInfoDeferred(windowIds: ids)
            let actual = try XCTUnwrap(result)
            XCTAssertEqual(Set(actual.keys), ids)
            for id in ids {
                XCTAssertEqual(actual[id]?.pid, expected[id]?.pid)
                XCTAssertEqual(actual[id]?.level, expected[id]?.level)
                let immediate = sky.queryWindowInfoOffMainConnection(id)
                XCTAssertEqual(immediate?.pid, expected[id]?.pid)
                XCTAssertEqual(immediate?.level, expected[id]?.level)
            }
            XCTAssertNil(sky.queryWindowInfoOffMainConnection(UInt32.max))
        }
    #endif

    func testConnectionReturnsCornerValuesParsedOffMain() async throws {
        let connection = SkyLight.WindowInfoConnection(
            mainConnectionId: 1, create: { (.success, 42) }, release: { _ in }
        )
        let result = try await connection.perform { _ in
            XCTAssertFalse(Thread.isMainThread)
            let resolved = [NSNumber(value: 0)] as CFArray
            let raw = [NSNumber(value: 11.5)] as CFArray
            return SkyLight.cornerSample(resolved: resolved, raw: raw, observedSize: CGSize(width: 200, height: 150))
        }
        XCTAssertEqual(result, WindowCornerSample(
            radii: WindowCornerRadii(uniform: 11.5), observedSize: CGSize(width: 200, height: 150), source: .raw
        ))
    }

    #if OMNIWM_LIVE_CHECKS
        func testLiveDedicatedConnectionReadsCornersAcrossProcesses() async throws {
            let sky = SkyLight.shared
            defer { sky.stopWindowInfoQueries() }
            let windows = sky.queryAllVisibleWindows().filter {
                $0.pid != getpid() && $0.pid > 0 && $0.level == 0 && $0.frame.width > 0 && $0.frame.height > 0
            }.prefix(8)
            var comparisons = 0
            for window in windows {
                let token = WindowToken(pid: window.pid, windowId: Int(window.id))
                guard let expected = sky.cornerSample(forWindowId: token.windowId) else { continue }
                let actual = try await sky.cornerSampleDeferred(for: token)
                XCTAssertEqual(actual, expected)
                let mismatchedPidToken = WindowToken(pid: -1, windowId: token.windowId)
                let mismatchedPidSample = try await sky.cornerSampleDeferred(for: mismatchedPidToken)
                XCTAssertEqual(mismatchedPidSample, expected)
                comparisons += 1
            }
            XCTAssertGreaterThan(comparisons, 0)
            let missing = try await sky.cornerSampleDeferred(for: WindowToken(pid: -1, windowId: Int(UInt32.max)))
            XCTAssertNil(missing)
        }
    #endif
}
