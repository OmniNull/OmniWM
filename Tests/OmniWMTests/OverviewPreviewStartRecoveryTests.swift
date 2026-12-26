// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class OverviewPreviewStartRecoveryTests: XCTestCase {
    private func handle(_ id: Int) -> WindowHandle {
        WindowHandle(id: WindowToken(pid: 123, windowId: id))
    }

    func testUnansweredStartsReleaseTheirSlotsAndAreRequestedAgain() async throws {
        let sleeper = OverviewPreviewManualSleeper()
        let driver = OverviewPreviewTestDriver()
        defer {
            driver.finish()
            sleeper.resumeAll()
        }
        let capture = driver.makeCapture(sleep: { try await sleeper.sleep(for: $0) })
        let handles = (1 ... 5).map(handle)
        let requests = handles.map { OverviewPreviewRequest(handle: $0, pixelWidth: 80, pixelHeight: 60) }
        capture.reconcile(represented: Set(handles), visible: requests)

        let slots = handles.count - 1
        try await driver.waitForStarts(slots)
        for _ in 0 ..< slots { sleeper.resumeNext() }
        try await driver.waitForStarts(handles.count)

        sleeper.resumeNext()
        try await driver.waitForStops(handles.count)
        XCTAssertFalse(capture.hasPendingFirstFrames)

        driver.completeAllStarts()
        try await driver.waitForStops(handles.count * 2)
        XCTAssertTrue(driver.streams.allSatisfy { $0.stopCount == 2 })

        capture.reconcile(represented: Set(handles), visible: requests)
        try await driver.waitForStarts(handles.count + 1)
        let replacement = driver.streams[handles.count]
        let frame = try makeOverviewPreviewFrame()
        let published = expectation(description: "replacement preview published")
        capture.onPreview = { handle, delivered in
            if handle === replacement.request.handle, delivered === frame { published.fulfill() }
        }
        replacement.completeStart()
        replacement.output.offer(frame)
        await fulfillment(of: [published], timeout: failureBound)
        XCTAssertTrue(capture.preview(for: replacement.request.handle) === frame)
        try await driver.waitForStarts(handles.count * 2)
    }

    func testLostPermissionKeepsQueuedWindowsFromStarting() async throws {
        for reopens in [false, true] {
            let driver = OverviewPreviewTestDriver()
            defer { driver.finish() }
            let monitor = ScreenCapturePermissionMonitor(
                preflight: { true }, notificationCenter: NotificationCenter()
            )
            let capture = driver.makeCapture(hasCaptureAccess: { monitor.isGranted })
            let slots = OverviewThumbnailCapture.concurrentStartsLimit
            let handles = (1 ... slots * 2).map(handle)
            let requests = handles.map { OverviewPreviewRequest(handle: $0, pixelWidth: 80, pixelHeight: 60) }
            capture.reconcile(represented: Set(handles), visible: requests)
            try await driver.waitForStarts(slots)
            if reopens {
                capture.clear()
                capture.reconcile(represented: Set(handles), visible: requests)
            }
            let settled = expectation(description: "the owner learns that no picture is coming")
            settled.assertForOverFulfill = false
            capture.onReadinessChange = { [weak capture] in
                if capture?.hasPendingFirstFrames == false { settled.fulfill() }
            }
            monitor.noteCaptureFailure(SkyLightWindowStream.StartFailure.denied)
            for stream in driver.streams { stream.completeStart(error: CancellationError()) }
            await fulfillment(of: [settled], timeout: failureBound)
            XCTAssertEqual(driver.streams.count, slots)
        }
    }
}
