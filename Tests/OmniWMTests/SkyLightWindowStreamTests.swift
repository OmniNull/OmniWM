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
        var outline: WindowOutline? = SkyLightWindowStreamTests.inactive
        var questions = 0
        var options: UInt32 = 0
        var requestedPixels: CGSize?
        var isProtected = false
        var releasedBetweenFrames: [Bool] = []
    }

    private final class Received: Sendable {
        let sizes = Mutex<[CGSize]>([])
        let rects = Mutex<[CGRect]>([])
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
    private static let naturalScale: CGFloat = 2
    private static let sizeTolerance: CGFloat = 1
    private static let inactive = WindowOutline(
        size: windowSize, margins: WindowShadowMargins(left: 23, top: 16, right: 23, bottom: 30)
    )
    private static let active = WindowOutline(size: windowSize, margins: .activeWindow)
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
        pace: SkyLightWindowStream.Pace = .preview, exactAt displayScale: CGFloat? = nil
    ) -> SkyLightWindowStream {
        SkyLightWindowStream(
            token: WindowToken(pid: token.pid, windowId: windowId ?? token.windowId),
            size: displayScale.map { .exact(Self.windowSize, tolerance: Self.sizeTolerance, displayScale: $0) }
                ?? .fitting(Self.windowSize),
            pace: pace,
            functions: SkyLightWindowStream.Functions(
                create: { windowId, options, properties, _, handler in
                    let requested = (properties as? [String: Any])?["CGDisplayStreamRequestedSize"]
                        .flatMap { CGSize(dictionaryRepresentation: $0 as! CFDictionary) }
                    let onStuck = SkyLightWindowStreamTests.calls.withLock { calls in
                        calls.creates.append(windowId)
                        calls.options = options
                        calls.requestedPixels = requested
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
                outline: { _, _ in { _ in
                    SkyLightWindowStreamTests.calls.withLock { calls in
                        calls.questions += 1
                        return ownsWindow ? calls.outline : nil
                    }
                } },
                naturalScale: { _, _ in SkyLightWindowStreamTests.naturalScale },
                isProtected: { _, _ in SkyLightWindowStreamTests.calls.withLock { $0.isProtected } },
                isDenied: { SkyLightWindowStreamTests.calls.withLock { $0.isDenied } }
            ),
            connection: SkyLight.WindowInfoConnection(
                mainConnectionId: 1, create: { (.success, 2) }, release: { _ in }
            ),
            onFrame: { _, size, rect in
                received.sizes.withLock { $0.append(size) }
                received.rects.withLock { $0.append(rect) }
            },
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

    func testASlideNeedsTheExactSizeOfThePicturedWindow() async throws {
        let received = Received()
        let stream = makeStream(received, exactAt: 1)
        try await stream.start()
        let surface = try makeOverviewPreviewSurface()
        let rounded = CGSize(width: Self.windowSize.width + 1, height: Self.windowSize.height)
        let enlarged = CGSize(width: Self.windowSize.width * 2, height: Self.windowSize.height * 2)
        for shape in [nil, rounded, enlarged] {
            Self.calls.withLock { $0.capturedShape = shape }
            try deliver(CGDisplayStreamFrameStatus.frameComplete.rawValue, surface)
        }
        XCTAssertEqual(received.sizes.withLock { $0 }, [Self.windowSize, Self.windowSize, enlarged])
        await stream.stop()
        try await reportEnd(to: received)
    }

    func testThePictureCarriesTheShadowAndRoomForTheOneOfAnActiveWindow() async throws {
        let shadow = SkyLightSurfaceFunctions.withShadow
        let whole = Self.active.margins.whole(around: Self.windowSize)
        for displayScale in [nil, 1, Self.naturalScale, Self.naturalScale * 2] {
            let received = Received()
            let stream = makeStream(received, exactAt: displayScale)
            let scale = displayScale.map { min($0, Self.naturalScale) } ?? 1
            try await stream.start()
            XCTAssertEqual(
                Self.calls.withLock { $0.options },
                SkyLightSurfaceFunctions.fullBackingCaptureOptions | shadow
            )
            XCTAssertEqual(
                Self.calls.withLock { $0.requestedPixels },
                CGSize(width: whole.width * scale, height: whole.height * scale)
            )
            await stream.stop()
            try await reportEnd(to: received)
        }
    }

    func testThePictureDecidesWhichShadowItCarriesWhileTheFocusChanges() async throws {
        let received = Received()
        let stream = makeStream(received, exactAt: Self.naturalScale)
        try await stream.start()
        let placement = WindowPicturePlacement(of: Self.inactive, naturalScale: Self.naturalScale)
        let before = placement.rect(of: Self.inactive), after = placement.rect(of: Self.active)
        XCTAssertNotEqual(before, after)
        Self.calls.withLock { $0.outline = Self.active }
        for shown in [before, before, after, before] {
            try deliver(
                CGDisplayStreamFrameStatus.frameComplete.rawValue, try picture(of: shown, in: placement.requestedPixels)
            )
        }
        XCTAssertEqual(received.rects.withLock { $0 }, [before, before, after, after])
        await stream.stop()
        try await reportEnd(to: received)
    }

    func testASlideAsksForNoMoreThanItPlanned() async throws {
        for (growth, fits) in [
            (-Self.sizeTolerance, true), (Self.sizeTolerance, true), (Self.sizeTolerance * 2, false)
        ] {
            Self.calls.withLock { calls in
                calls = Calls()
                calls.outline = WindowOutline(
                    size: CGSize(width: Self.windowSize.width + growth, height: Self.windowSize.height),
                    margins: .activeWindow
                )
            }
            let received = Received()
            let stream = makeStream(received, exactAt: 1)
            guard fits else {
                await assertStart(of: stream, fails: .windowUnavailable)
                XCTAssertTrue(Self.calls.withLock { $0.creates }.isEmpty)
                continue
            }
            try await stream.start()
            let planned = WindowShadowMargins.activeWindow.whole(around: CGSize(
                width: Self.windowSize.width + Self.sizeTolerance, height: Self.windowSize.height
            ))
            XCTAssertLessThanOrEqual(try XCTUnwrap(Self.calls.withLock { $0.requestedPixels }).width, planned.width)
            await stream.stop()
            try await reportEnd(to: received)
        }
    }

    func testAnUnansweredQuestionKeepsThePicture() async throws {
        let received = Received()
        let stream = makeStream(received)
        try await stream.start()
        Self.calls.withLock { $0.outline = nil }
        try deliver(CGDisplayStreamFrameStatus.frameComplete.rawValue, try makeOverviewPreviewSurface())
        let placement = WindowPicturePlacement(of: Self.inactive, fitting: Self.windowSize)
        XCTAssertEqual(received.rects.withLock { $0 }, [placement.rect(of: Self.inactive)])
        await stream.stop()
        try await reportEnd(to: received)
    }

    private func picture(of window: CGRect, in pixels: CGSize) throws -> IOSurface {
        let surface = try makeOverviewPreviewSurface(width: Int(pixels.width), height: Int(pixels.height))
        XCTAssertEqual(surface.lock(options: [], seed: nil), KERN_SUCCESS)
        defer { surface.unlock(options: [], seed: nil) }
        for row in 0 ..< surface.height {
            let line = (surface.baseAddress + row * surface.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for column in 0 ..< surface.width {
                line[column] = window.contains(CGPoint(x: column, y: row)) ? .max : 0
            }
        }
        return surface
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
