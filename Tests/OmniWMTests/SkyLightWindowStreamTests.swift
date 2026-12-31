// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import IOSurface
@testable import OmniWM
import Synchronization
import XCTest

final class SkyLightWindowStreamTests: XCTestCase {
    private struct Calls {
        var creates: [UInt32] = []
        var starts = 0
        var stops = 0
        var handlers: [UInt32: SkyLightSurfaceFunctions.WindowStreamHandler] = [:]
        var startResult = CGError.success.rawValue
        var stopResult = CGError.success.rawValue
        var isDenied = false
        var refusesCreation = false
        var stuckWindow: UInt32?
        var onStuck: (@Sendable () -> Void)?
        var capturedShape: CGSize?
        var sizeRequests = 0
        var isProtected = false
        var releasedBetweenFrames: [Bool] = []
    }

    private final class Received: Sendable {
        let sizes = Mutex<[CGSize]>([])
        let ends = Mutex(0)
        let onEnd = Mutex<(@Sendable () -> Void)?>(nil)
    }

    private final class NativeStream {
        deinit {
            let onFrameQueue = DispatchQueue.getSpecific(key: SkyLightWindowStreamTests.frameQueueKey) == true
            SkyLightWindowStreamTests.calls.withLock { $0.releasedBetweenFrames.append(onFrameQueue) }
        }
    }

    private static let calls = Mutex(Calls())
    private static let unstick = DispatchSemaphore(value: 0)
    private static let frameQueueKey = DispatchSpecificKey<Bool>()
    private static let windowSize = CGSize(width: 320, height: 170)
    private static let hiddenStatus: Int32 = 4

    private let token = WindowToken(pid: 123, windowId: 77)

    override func setUp() {
        super.setUp()
        Self.calls.withLock { $0 = Calls() }
        SkyLightWindowStream.frameQueue.setSpecific(key: Self.frameQueueKey, value: true)
    }

    override func tearDown() {
        SkyLightWindowStream.frameQueue.setSpecific(key: Self.frameQueueKey, value: nil)
        super.tearDown()
    }

    private func makeStream(
        _ received: Received = Received(), windowId: Int? = nil, ownsWindow: Bool = true,
        pace: SkyLightWindowStream.Pace = .preview
    ) -> SkyLightWindowStream {
        SkyLightWindowStream(
            token: WindowToken(pid: token.pid, windowId: windowId ?? token.windowId),
            pixelSize: Self.windowSize,
            pace: pace,
            functions: SkyLightWindowStream.Functions(
                create: { windowId, _, _, _, handler in
                    let onStuck = SkyLightWindowStreamTests.calls.withLock { calls in
                        calls.creates.append(windowId)
                        calls.handlers[windowId] = handler
                        return calls.stuckWindow == windowId ? calls.onStuck : nil
                    }
                    if let onStuck {
                        onStuck()
                        SkyLightWindowStreamTests.unstick.wait()
                    }
                    let refused = SkyLightWindowStreamTests.calls.withLock { $0.refusesCreation }
                    return refused ? nil : Unmanaged.passRetained(NativeStream())
                },
                start: { _ in
                    SkyLightWindowStreamTests.calls.withLock { calls in
                        calls.starts += 1
                        return calls.startResult
                    }
                },
                stop: { _ in
                    SkyLightWindowStreamTests.calls.withLock { calls in
                        calls.stops += 1
                        return calls.stopResult
                    }
                },
                capturedShape: { _ in SkyLightWindowStreamTests.calls.withLock { $0.capturedShape } },
                windowBounds: { _, _, bounds in
                    SkyLightWindowStreamTests.calls.withLock { $0.sizeRequests += 1 }
                    bounds.pointee = CGRect(origin: .zero, size: SkyLightWindowStreamTests.windowSize)
                    return .success
                },
                ownsWindow: { _, _, _ in ownsWindow },
                isProtected: { _, _ in SkyLightWindowStreamTests.calls.withLock { $0.isProtected } },
                isDenied: { SkyLightWindowStreamTests.calls.withLock { $0.isDenied } }
            ),
            connection: SkyLight.WindowInfoConnection(
                mainConnectionId: 1, create: { (.success, 2) }, release: { _ in }
            ),
            onFrame: { _, size in received.sizes.withLock { $0.append(size) } },
            onStop: {
                received.ends.withLock { $0 += 1 }
                received.onEnd.withLock { $0 }?()
            }
        )
    }

    private func deliver(_ status: Int32, _ surface: IOSurface? = nil, windowId: Int? = nil) throws {
        let windowId = UInt32(windowId ?? token.windowId)
        let handler = try XCTUnwrap(Self.calls.withLock { $0.handlers[windowId] })
        SkyLightWindowStream.frameQueue.sync { handler(status, 0, surface, nil) }
    }

    private func reportEnd(to received: Received, windowId: Int? = nil) async throws {
        let ended = expectation(description: "the stream handled the report of its end")
        received.onEnd.withLock { $0 = { ended.fulfill() } }
        try deliver(CGDisplayStreamFrameStatus.stopped.rawValue, windowId: windowId)
        await fulfillment(of: [ended], timeout: failureBound)
    }

    private var releases: [Bool] {
        Self.calls.withLock { $0.releasedBetweenFrames }
    }

    func testStartsOnceStopsOnceAndReleasesOnlyAfterItsEndIsReported() async throws {
        let received = Received()
        var stream: SkyLightWindowStream? = makeStream(received)
        try await stream?.start()
        try await stream?.start()
        XCTAssertEqual(Self.calls.withLock { $0.creates }, [UInt32(token.windowId)])
        XCTAssertEqual(Self.calls.withLock { $0.starts }, 1)
        await stream?.stop()
        await stream?.stop()
        stream = nil
        XCTAssertEqual(Self.calls.withLock { $0.stops }, 1)
        XCTAssertEqual(releases, [])
        try await reportEnd(to: received)
        XCTAssertEqual(releases, [true])
    }

    func testRefusedStopReleasesWithoutWaitingForAnEndReport() async throws {
        Self.calls.withLock { $0.stopResult = CGError.failure.rawValue }
        let received = Received()
        let stream = makeStream(received)
        try await stream.start()
        await stream.stop()
        XCTAssertEqual(releases, [true])
        try await reportEnd(to: received)
        XCTAssertEqual(releases, [true])
    }

    func testStreamThatEndsByItselfIsReleasedOnceAndNeedsNoStop() async throws {
        let received = Received()
        let stream = makeStream(received)
        try await stream.start()
        try await reportEnd(to: received)
        XCTAssertEqual(received.ends.withLock { $0 }, 1)
        XCTAssertEqual(releases, [true])
        await stream.stop()
        XCTAssertEqual(Self.calls.withLock { $0.stops }, 0)
        XCTAssertEqual(releases, [true])
    }

    func testOnlyCompletePicturesBecomeFramesAndHidingIsNotAFailure() async throws {
        let received = Received()
        let stream = makeStream(received)
        try await stream.start()
        let surface = try makeOverviewPreviewSurface()
        let complete = CGDisplayStreamFrameStatus.frameComplete.rawValue
        try deliver(complete, surface)
        try deliver(Self.hiddenStatus, surface)
        try deliver(CGDisplayStreamFrameStatus.frameIdle.rawValue, surface)
        try deliver(complete, nil)
        XCTAssertEqual(received.sizes.withLock { $0 }, [Self.windowSize])
        XCTAssertEqual(received.ends.withLock { $0 }, 0)
        try deliver(complete, surface)
        XCTAssertEqual(received.sizes.withLock { $0 }, [Self.windowSize, Self.windowSize])
        try await reportEnd(to: received)
        XCTAssertEqual(received.ends.withLock { $0 }, 1)
    }

    func testCapturedShapeOverridesTheCurrentSizeOnlyAfterAResize() async throws {
        let received = Received()
        let stream = makeStream(received)
        try await stream.start()
        let surface = try makeOverviewPreviewSurface()
        let scale = CGFloat(surface.width) / Self.windowSize.width
        let exact = CGSize(width: Self.windowSize.width * scale, height: Self.windowSize.height * scale)
        let roundedUp = CGSize(width: exact.width.rounded(.up), height: exact.height.rounded(.up))
        XCTAssertNotEqual(roundedUp, exact)
        let beforeTheResize = CGSize(width: roundedUp.height, height: roundedUp.width)
        for shape in [roundedUp, beforeTheResize] {
            Self.calls.withLock { $0.capturedShape = shape }
            try deliver(CGDisplayStreamFrameStatus.frameComplete.rawValue, surface)
        }
        XCTAssertEqual(received.sizes.withLock { $0 }, [Self.windowSize, beforeTheResize])
        await stream.stop()
        try await reportEnd(to: received)
    }

    func testASlideTakesTheSizeFromTheFrameAndAsksOnlyWithoutOne() async throws {
        let received = Received()
        let stream = makeStream(received, pace: .slide)
        try await stream.start()
        let surface = try makeOverviewPreviewSurface()
        let resized = CGSize(width: Self.windowSize.width / 2, height: Self.windowSize.height)
        for shape in [Self.windowSize, resized] {
            Self.calls.withLock { $0.capturedShape = shape }
            try deliver(CGDisplayStreamFrameStatus.frameComplete.rawValue, surface)
        }
        XCTAssertEqual(received.sizes.withLock { $0 }, [Self.windowSize, resized])
        XCTAssertEqual(Self.calls.withLock { $0.sizeRequests }, 0)
        Self.calls.withLock { $0.capturedShape = nil }
        try deliver(CGDisplayStreamFrameStatus.frameComplete.rawValue, surface)
        XCTAssertEqual(received.sizes.withLock { $0.last }, Self.windowSize)
        XCTAssertEqual(Self.calls.withLock { $0.sizeRequests }, 1)
        await stream.stop()
        try await reportEnd(to: received)
    }

    func testUnavailableWindowIsNeverCaptured() async throws {
        await assertStart(of: makeStream(ownsWindow: false), fails: .windowUnavailable)
        XCTAssertTrue(Self.calls.withLock { $0.creates }.isEmpty)
    }

    func testAProtectedWindowIsNeverCapturedForASlide() async throws {
        Self.calls.withLock { $0.isProtected = true }
        await assertStart(of: makeStream(pace: .slide), fails: .windowUnavailable)
        XCTAssertEqual(Self.calls.withLock { $0.creates }, [])
        let received = Received()
        let preview = makeStream(received)
        try await preview.start()
        XCTAssertEqual(Self.calls.withLock { $0.creates }, [UInt32(token.windowId)])
        await preview.stop()
        try await reportEnd(to: received)
    }

    func testRefusedCreationAndRefusedStartFailWithoutAStreamToStop() async throws {
        for refusesCreation in [true, false] {
            Self.calls.withLock { calls in
                calls = Calls()
                calls.refusesCreation = refusesCreation
                calls.startResult = CGError.failure.rawValue
            }
            let stream = makeStream()
            await assertStart(of: stream, fails: .refused)
            await stream.stop()
            XCTAssertEqual(Self.calls.withLock { $0.stops }, 0)
            XCTAssertEqual(releases.count, refusesCreation ? 0 : 1)
        }
    }

    func testRefusalNamesDeniedPermissionOnlyWhenItIsDenied() async {
        Self.calls.withLock { $0.refusesCreation = true }
        await assertStart(of: makeStream(), fails: .refused)
        Self.calls.withLock { $0.isDenied = true }
        await assertStart(of: makeStream(), fails: .denied)
    }

    private func assertStart(
        of stream: SkyLightWindowStream, fails expected: SkyLightWindowStream.StartFailure, line: UInt = #line
    ) async {
        do {
            try await stream.start()
            XCTFail("The failure must be reported", line: line)
        } catch {
            XCTAssertEqual(error as? SkyLightWindowStream.StartFailure, expected, line: line)
        }
    }

    func testCancelledStartNeverReachesWindowServer() async throws {
        let stream = makeStream()
        let start = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await stream.start()
        }
        let result = await start.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(Self.calls.withLock { $0.creates }.isEmpty)
    }

    func testStreamCancelledWhileItIsCreatedIsNeverStarted() async throws {
        let entered = expectation(description: "creation is under way")
        Self.calls.withLock { calls in
            calls.stuckWindow = UInt32(token.windowId)
            calls.onStuck = { entered.fulfill() }
        }
        let stream = makeStream()
        let start = Task { try await stream.start() }
        await fulfillment(of: [entered], timeout: failureBound)
        start.cancel()
        Self.unstick.signal()
        let result = await start.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(Self.calls.withLock { $0.starts }, 0)
        XCTAssertEqual(releases.count, 1)
    }

    func testStuckStartHoldsUpNeitherOtherStreamsNorTheirStops() async throws {
        let entered = expectation(description: "one creation is stuck")
        Self.calls.withLock { calls in
            calls.stuckWindow = UInt32(token.windowId)
            calls.onStuck = { entered.fulfill() }
        }
        let stuckEnd = Received(), otherEnd = Received()
        let stuck = makeStream(stuckEnd)
        let stuckStart = Task { try await stuck.start() }
        await fulfillment(of: [entered], timeout: failureBound)

        let otherWindow = token.windowId + 1
        let other = makeStream(otherEnd, windowId: otherWindow)
        let finished = expectation(description: "the other stream started and stopped")
        let otherRun = Task {
            try await other.start()
            await other.stop()
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: failureBound)
        XCTAssertEqual(Self.calls.withLock { $0.stops }, 1)

        Self.unstick.signal()
        try await stuckStart.value
        try await otherRun.value
        await stuck.stop()
        XCTAssertEqual(Self.calls.withLock { $0.stops }, 2)
        try await reportEnd(to: stuckEnd)
        try await reportEnd(to: otherEnd, windowId: otherWindow)
        XCTAssertEqual(releases, [true, true])
    }
}
