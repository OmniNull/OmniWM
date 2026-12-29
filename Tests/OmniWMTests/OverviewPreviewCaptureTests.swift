// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import IOSurface
@testable import OmniWM
import Synchronization
import XCTest

final class OverviewPreviewCaptureTests: XCTestCase {
    func testFrameReservesSurfaceUntilItsLastOwnerReleasesIt() throws {
        let surface = try makeOverviewPreviewSurface()
        let initialUseCount = IOSurfaceGetUseCount(surface)
        var frame: OverviewPreviewFrame? = OverviewPreviewFrame(surface: surface)
        weak let lifetime = frame
        XCTAssertEqual(IOSurfaceGetUseCount(surface), initialUseCount + 1)
        XCTAssertTrue(IOSurfaceIsInUse(surface))

        var cached = frame
        frame = nil
        XCTAssertNotNil(lifetime)
        XCTAssertEqual(IOSurfaceGetUseCount(surface), initialUseCount + 1)
        withExtendedLifetime(cached) {}
        cached = nil
        XCTAssertNil(lifetime)
        XCTAssertEqual(IOSurfaceGetUseCount(surface), initialUseCount)
    }

    func testMailboxKeepsOnlyLatestFrameAndSchedulesOneDrain() throws {
        let callbacks = Mutex(0)
        let output = OverviewPreviewStream(onReady: { callbacks.withLock { $0 += 1 } }, onFailure: {})
        let first = try makeOverviewPreviewFrame()
        let last = try makeOverviewPreviewFrame()
        output.offer(first)
        output.offer(last)
        XCTAssertEqual(callbacks.withLock { $0 }, 1)
        XCTAssertTrue(output.take() === last)
        XCTAssertNil(output.take())
        output.offer(first)
        XCTAssertEqual(callbacks.withLock { $0 }, 2)
        output.invalidate()
        XCTAssertNil(output.take())
        output.offer(last)
        XCTAssertNil(output.take())
        XCTAssertEqual(callbacks.withLock { $0 }, 2)
    }

    func testAFrameKnowsWhereItsWindowIsInThePicture() throws {
        let surface = try makeOverviewPreviewSurface(width: 200, height: 100)
        let pixels = CGSize(width: surface.width, height: surface.height)
        let window = CGRect(x: 50, y: 10, width: 100, height: 60)
        let pixelsPerPoint: CGFloat = 2
        let size = CGSize(width: window.width / pixelsPerPoint, height: window.height / pixelsPerPoint)
        let frame = try XCTUnwrap(OverviewPreviewFrame(surface: surface, windowSize: size, windowRect: window))
        XCTAssertEqual(frame.contentsRect, CGRect(
            x: window.minX / pixels.width, y: window.minY / pixels.height,
            width: window.width / pixels.width, height: window.height / pixels.height
        ))
        XCTAssertEqual(frame.layerContentsRect.minY, 1 - window.maxY / pixels.height)
        let bounds = CGRect(origin: CGPoint(x: 5, y: 7), size: size)
        XCTAssertEqual(frame.frame(placingWindowAtTopLeftOf: bounds), CGRect(
            x: bounds.minX - window.minX / pixelsPerPoint,
            y: bounds.maxY + window.minY / pixelsPerPoint - pixels.height / pixelsPerPoint,
            width: pixels.width / pixelsPerPoint, height: pixels.height / pixelsPerPoint
        ))
        XCTAssertNil(OverviewPreviewFrame(surface: surface, windowSize: .zero, windowRect: window))
        XCTAssertNil(OverviewPreviewFrame(surface: surface, windowSize: size, windowRect: .zero))
    }

    func testSourceStopReportsFailureOnceAndOnlyWhileItsOutputIsWanted() throws {
        let failures = Mutex(0)
        let interrupted = OverviewPreviewStream(onReady: {}, onFailure: { failures.withLock { $0 += 1 } })
        interrupted.offer(try makeOverviewPreviewFrame())
        interrupted.sourceStopped()
        interrupted.sourceStopped()
        XCTAssertEqual(failures.withLock { $0 }, 1)
        XCTAssertNil(interrupted.take())

        let retired = OverviewPreviewStream(onReady: {}, onFailure: { failures.withLock { $0 += 1 } })
        retired.invalidate()
        retired.sourceStopped()
        XCTAssertEqual(failures.withLock { $0 }, 1)
    }

    func testMailboxReleasesOverwrittenAndInvalidatedFrames() throws {
        let output = OverviewPreviewStream(onReady: {}, onFailure: {})
        var first: OverviewPreviewFrame? = try makeOverviewPreviewFrame()
        weak let firstLifetime = first
        output.offer(try XCTUnwrap(first))
        first = nil
        XCTAssertNotNil(firstLifetime)
        var second: OverviewPreviewFrame? = try makeOverviewPreviewFrame()
        weak let secondLifetime = second
        output.offer(try XCTUnwrap(second))
        second = nil
        XCTAssertNil(firstLifetime)
        XCTAssertNotNil(secondLifetime)
        output.invalidate()
        XCTAssertNil(secondLifetime)
    }

    @MainActor
    func testFirstPreviewPublishesBeforeOtherSourcesStartOrProduceFrames() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let first = WindowHandle(id: WindowToken(pid: 123, windowId: 1))
        let second = WindowHandle(id: WindowToken(pid: 123, windowId: 2))
        capture.reconcile(represented: [first, second], visible: [
            OverviewPreviewRequest(handle: first, pixelWidth: 80, pixelHeight: 60),
            OverviewPreviewRequest(handle: second, pixelWidth: 80, pixelHeight: 60)
        ])
        try await driver.waitForStarts(2)
        driver.streams[0].completeStart()
        let frame = try makeOverviewPreviewFrame()
        let published = expectation(description: "first source publishes independently")
        capture.onPreview = { handle, preview in
            if handle === first, preview != nil { published.fulfill() }
        }
        driver.streams[0].output.offer(frame)
        guard await XCTWaiter.fulfillment(of: [published], timeout: failureBound) == .completed else {
            XCTFail("Expected preview publication")
            throw OverviewPreviewTestWaitError.publication
        }
        XCTAssertTrue(capture.preview(for: first) === frame)
        XCTAssertNil(capture.preview(for: second))
        capture.clear()
        driver.completeAllStarts()
        try await driver.waitForStops(2)
    }

    @MainActor
    func testCaptureDeduplicatesPanelsAndPreservesRunningDimensions() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let handle = WindowHandle(id: WindowToken(pid: 123, windowId: 456))
        capture.reconcile(represented: [handle], visible: [
            OverviewPreviewRequest(handle: handle, pixelWidth: 100, pixelHeight: 60),
            OverviewPreviewRequest(handle: handle, pixelWidth: 200, pixelHeight: 80)
        ])
        try await driver.waitForStarts(1)
        XCTAssertEqual(driver.streams.count, 1)
        XCTAssertEqual(driver.streams[0].request.pixelWidth, 200)
        XCTAssertEqual(driver.streams[0].request.pixelHeight, 80)
        let running = expectation(description: "preview stream is running")
        capture.onReadinessChange = { running.fulfill() }
        driver.completeAllStarts()
        guard await XCTWaiter.fulfillment(of: [running], timeout: failureBound) == .completed else {
            XCTFail("Expected the preview stream to finish starting")
            throw OverviewPreviewTestWaitError.publication
        }
        capture.onReadinessChange = {}
        XCTAssertEqual(driver.streams[0].stopCount, 0)
        XCTAssertTrue(capture.hasPendingFirstFrames)
        capture.reconcile(represented: [handle], visible: [
            OverviewPreviewRequest(handle: handle, pixelWidth: 400, pixelHeight: 200)
        ])
        XCTAssertEqual(driver.streams.count, 1)
        XCTAssertEqual(driver.streams[0].request.pixelWidth, 200)
        XCTAssertEqual(driver.streams[0].request.pixelHeight, 80)
        XCTAssertEqual(driver.streams[0].stopCount, 0)
        XCTAssertTrue(capture.hasPendingFirstFrames)
        capture.clear()
    }

    @MainActor
    func testCaptureLimitsStartsAndRetiresLateStart() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let handles = (1 ... 6).map { WindowHandle(id: WindowToken(pid: 123, windowId: $0)) }
        let requests = handles.map { OverviewPreviewRequest(handle: $0, pixelWidth: 80, pixelHeight: 60) }
        capture.reconcile(represented: Set(handles), visible: requests)
        try await driver.waitForStarts(4)
        XCTAssertEqual(driver.streams.count, 4)
        driver.streams[0].completeStart()
        try await driver.waitForStarts(5)
        XCTAssertEqual(driver.streams.count, 5)
        capture.clear()
        driver.completeAllStarts()
        let laterHandle = WindowHandle(id: WindowToken(pid: 123, windowId: 99))
        capture.reconcile(represented: [laterHandle], visible: [
            OverviewPreviewRequest(handle: laterHandle, pixelWidth: 80, pixelHeight: 60)
        ])
        try await driver.waitForStarts(6)
        try await driver.waitForStops(5)
        XCTAssertEqual(driver.streams.filter { $0.stopCount == 1 }.count, 5)
        XCTAssertEqual(capture.cachedByteCount, 0)
        driver.completeAllStarts()
        capture.clear()
    }

    @MainActor
    func testInvisiblePreviewKeepsLastFrameButRemovalRetiresIt() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let handle = WindowHandle(id: WindowToken(pid: 123, windowId: 456))
        capture.reconcile(represented: [handle], visible: [
            OverviewPreviewRequest(handle: handle, pixelWidth: 80, pixelHeight: 60)
        ])
        try await driver.waitForStarts(1)
        let frame = try makeOverviewPreviewFrame()
        let published = expectation(description: "first complete frame")
        capture.onPreview = { _, image in if image != nil { published.fulfill() } }
        driver.streams[0].output.offer(frame)
        guard await XCTWaiter.fulfillment(of: [published], timeout: failureBound) == .completed else {
            XCTFail("Expected preview publication")
            throw OverviewPreviewTestWaitError.publication
        }
        driver.completeAllStarts()
        capture.reconcile(represented: [handle], visible: [])
        XCTAssertTrue(capture.preview(for: handle) === frame)
        capture.reconcile(represented: [], visible: [])
        XCTAssertNil(capture.preview(for: handle))
    }

    @MainActor
    func testClearRetainsFramesUntilReconcilePrunesOrPressureReleasesThem() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let handle = WindowHandle(id: WindowToken(pid: 123, windowId: 456))
        let request = OverviewPreviewRequest(handle: handle, pixelWidth: 80, pixelHeight: 60)
        capture.reconcile(represented: [handle], visible: [request])
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let frame = try makeOverviewPreviewFrame()
        let published = expectation(description: "frame published")
        var clearedHandles: [WindowHandle] = []
        capture.onPreview = { handle, preview in
            if preview === frame { published.fulfill() }
            if preview == nil { clearedHandles.append(handle) }
        }
        driver.streams[0].output.offer(frame)
        guard await XCTWaiter.fulfillment(of: [published], timeout: failureBound) == .completed else {
            XCTFail("Expected preview publication")
            throw OverviewPreviewTestWaitError.publication
        }

        capture.releaseCache()
        XCTAssertTrue(capture.preview(for: handle) === frame, "Pressure must not blank a card with a live source")
        capture.clear()
        try await driver.waitForStops(1)
        XCTAssertTrue(capture.preview(for: handle) === frame)
        XCTAssertTrue(clearedHandles.isEmpty)

        capture.reconcile(represented: [handle], visible: [request])
        try await driver.waitForStarts(2)
        XCTAssertTrue(capture.preview(for: handle) === frame)
        capture.clear()
        capture.reconcile(represented: [], visible: [])
        XCTAssertNil(capture.preview(for: handle))
        XCTAssertEqual(clearedHandles.map(\.id), [handle.id])

        capture.reconcile(represented: [handle], visible: [request])
        try await driver.waitForStarts(3)
        driver.completeAllStarts()
        let second = try makeOverviewPreviewFrame()
        let republished = expectation(description: "second frame published")
        capture.onPreview = { _, preview in
            if preview === second { republished.fulfill() }
            if preview == nil { clearedHandles.append(handle) }
        }
        try XCTUnwrap(driver.streams.last).output.offer(second)
        await fulfillment(of: [republished], timeout: failureBound)
        capture.clear()
        capture.releaseCache()
        XCTAssertEqual(capture.cachedByteCount, 0)
        XCTAssertEqual(clearedHandles.count, 2)
    }

    @MainActor
    func testTraceRecordsRequestStartAndFirstFrameOnce() async throws {
        let trace = OverviewFrameTrace.shared
        trace.beginCapture()
        defer {
            trace.endCapture()
            trace.releaseStorage()
        }
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let handles = (1 ... 5).map { WindowHandle(id: WindowToken(pid: 123, windowId: $0)) }
        capture.reconcile(represented: Set(handles), visible: handles.map {
            OverviewPreviewRequest(handle: $0, pixelWidth: 80, pixelHeight: 60)
        })
        try await driver.waitForStarts(4)
        driver.streams[0].completeStart()
        try await driver.waitForStarts(5)
        for frame in [try makeOverviewPreviewFrame(), try makeOverviewPreviewFrame()] {
            let published = expectation(description: "frame published")
            capture.onPreview = { _, preview in if preview === frame { published.fulfill() } }
            driver.streams[0].output.offer(frame)
            guard await XCTWaiter.fulfillment(of: [published], timeout: failureBound) == .completed else {
                XCTFail("Expected preview publication")
                throw OverviewPreviewTestWaitError.publication
            }
        }

        let lines = trace.dump().split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.filter { $0.hasPrefix("event=previewRequested ") }.count, 5)
        XCTAssertEqual(lines.filter { $0.hasPrefix("event=previewStarted ") }.count, 1)
        let arrived = lines.filter { $0.hasPrefix("event=previewArrived ") }
        XCTAssertEqual(arrived.count, 1)
        XCTAssertTrue(arrived.first?.contains(" gen=1 seq=1 ") == true, arrived.first ?? "missing")
        capture.clear()
        driver.completeAllStarts()
    }

    @MainActor
    func testReusedWindowNumberDoesNotReceiveRetiredFrames() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let token = WindowToken(pid: 123, windowId: 456)
        let first = WindowHandle(id: token)
        let second = WindowHandle(id: token)
        capture.reconcile(represented: [first], visible: [
            OverviewPreviewRequest(handle: first, pixelWidth: 80, pixelHeight: 60)
        ])
        try await driver.waitForStarts(1)
        let frame = try makeOverviewPreviewFrame()
        driver.streams[0].output.offer(frame)
        capture.reconcile(represented: [second], visible: [
            OverviewPreviewRequest(handle: second, pixelWidth: 80, pixelHeight: 60)
        ])
        driver.completeAllStarts()
        try await driver.waitForStarts(2)
        try await driver.waitForStops(1)
        XCTAssertEqual(capture.cachedByteCount, 0)
        XCTAssertEqual(driver.streams[0].stopCount, 1)
        driver.streams[0].output.offer(frame)
        XCTAssertNil(driver.streams[0].output.take())
        driver.completeAllStarts()
        capture.clear()
    }
}
