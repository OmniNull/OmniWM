// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Darwin
@testable import OmniWM
import XCTest

@MainActor
final class HostedWindowFocusFactTests: XCTestCase {
    func testFrameWritesReachTheAppWhileItsFocusedWindowReadIsBlocked() async throws {
        let pid: pid_t = 831_011
        let context = try await AppAXContextRegistry.getOrCreate(.current, pid: pid)
        let worker = try XCTUnwrap(context)
        defer { worker.destroy() }
        let window = AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: 831_111)
        let bound = expectation(description: "Window bound on the app AX thread")
        worker.bindWindows([window.windowId: window]) { _ in bound.fulfill() }
        await fulfillment(of: [bound], timeout: failureBound)

        let started = expectation(description: "Focused window read started")
        let release = DispatchSemaphore(value: 0)
        let resolver = FactResolver { _ in
            started.fulfill()
            guard !Thread.isMainThread else {
                XCTFail("An external focus read ran on the main thread")
                return nil
            }
            release.wait()
            return nil
        }
        defer {
            resolver.stop()
            release.signal()
        }
        XCTAssertTrue(resolver.resolveActivationFacts(
            pid: pid, source: .workspaceDidActivateApplication, origin: .external, observationGeneration: 1
        ))
        await fulfillment(of: [started], timeout: failureBound)

        let applied = expectation(description: "Frame write attempted before the focus read returns")
        let frame = AXFrameApplicationRequest(
            requestId: AXFrameRequestId(1), pid: pid, windowId: window.windowId,
            expectedWindow: window, frame: CGRect(x: 20, y: 10, width: 640, height: 480), currentFrameHint: nil
        )
        worker.setFramesBatch([frame]) { results in
            XCTAssertTrue(results.first?.didAttemptWrite == true)
            applied.fulfill()
        }
        await fulfillment(of: [applied], timeout: failureBound)
    }

    func testOurOwnProcessIsReadBeforeTheCallReturnsAndOtherAppsResolveAsynchronously() {
        let resolver = FactResolver()
        defer { resolver.stop() }
        func resolve(_ pid: pid_t) -> Bool {
            resolver.resolveActivationFacts(
                pid: pid, source: .workspaceDidActivateApplication, origin: .external, observationGeneration: 1
            )
        }

        XCTAssertTrue(resolve(getpid()))
        XCTAssertEqual(resolver.activationRequestsInFlight, 0)

        let otherApp = getppid()
        XCTAssertNotEqual(otherApp, getpid())
        XCTAssertTrue(resolve(otherApp))
        XCTAssertEqual(resolver.activationRequestsInFlight, 1)
    }
}
