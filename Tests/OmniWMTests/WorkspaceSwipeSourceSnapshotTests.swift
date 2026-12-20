// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceSwipeSourceSnapshotTests: XCTestCase {
    func testSourceSnapshotReadyBeforeBeginCoversSourceWorkspace() async throws {
        let image = try makeSnapshotImage()
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let source = [item(1)]
        let destination = [item(2)]

        preview.captureSource(monitor: monitor)
        let snapshot = try XCTUnwrap(preview.sourceSnapshotTask)
        preview.warm(source: source, destination: destination, monitor: monitor)
        try await driver.waitForStarts(destination.count)
        let stream = driver.streams[0]
        XCTAssertTrue(stream.request.handle === destination[0].handle)
        stream.completeStart()
        try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        try await driver.waitForStops(destination.count)
        try await gate.deliver(image, finishing: snapshot)

        XCTAssertTrue(preview.begin(source: source, destination: destination, monitor: monitor))
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === image)
        XCTAssertNil(capture.preview(for: source[0].handle))
        XCTAssertEqual(driver.streams.map(\.request.token), destination.map(\.token))
        XCTAssertEqual(gate.frames, [monitor.visibleFrame])
    }

    func testLateSourceSnapshotReplacesSourceWorkspaceDuringSwipe() async throws {
        let image = try makeSnapshotImage()
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let source = [item(1)]
        let destination = [item(2)]
        let visibleCount = source.count + destination.count
        preview.warm(source: source, destination: destination, monitor: monitor)
        try await driver.waitForStarts(visibleCount)
        driver.completeAllStarts()
        for stream in driver.streams {
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        }
        try await driver.waitForStops(visibleCount)

        preview.captureSource(monitor: monitor)
        let snapshot = try XCTUnwrap(preview.sourceSnapshotTask)
        XCTAssertTrue(preview.begin(source: source, destination: destination, monitor: monitor))
        XCTAssertNil(preview.presentedSourceSnapshot)
        preview.prepare(source: source, destination: destination, monitor: monitor)
        try await driver.waitForStarts(visibleCount * 2)
        let live = driver.streams.dropFirst(visibleCount)
        let sourceStream = try XCTUnwrap(live.first { $0.request.handle === source[0].handle })
        let destinationStream = try XCTUnwrap(live.first { $0.request.handle === destination[0].handle })
        driver.completeAllStarts()
        try await gate.deliver(image, finishing: snapshot)
        try await driver.waitForStops(visibleCount + source.count)

        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === image)
        XCTAssertEqual(sourceStream.stopCount, 1)
        XCTAssertEqual(destinationStream.stopCount, 0)
    }

    func testPreviousGesturesSourceFrameIsNotShownWhileWaitingForTheNewSnapshot() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let source = [item(1)]
        let destination = [item(2)]
        preview.warm(source: source, destination: destination, monitor: monitor)
        try await driver.waitForStarts(source.count + destination.count)
        driver.completeAllStarts()
        for stream in driver.streams {
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        }
        try await driver.waitForStops(source.count + destination.count)

        preview.captureSource(monitor: monitor)
        let snapshot = try XCTUnwrap(preview.sourceSnapshotTask)
        preview.warm(source: source, destination: destination, monitor: monitor)
        XCTAssertTrue(preview.begin(source: source, destination: destination, monitor: monitor))
        XCTAssertFalse(preview.isVisible)
        let image = try makeSnapshotImage()
        try await gate.deliver(image, finishing: snapshot)
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === image)
    }

    func testReleaseRevealsThePreviewWhileTheSourceSnapshotIsStillPending() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let source = [item(1)]
        let destination = [item(2)]
        preview.warm(source: source, destination: destination, monitor: monitor)
        try await driver.waitForStarts(source.count + destination.count)
        driver.completeAllStarts()
        for stream in driver.streams {
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        }
        try await driver.waitForStops(source.count + destination.count)

        preview.captureSource(monitor: monitor)
        let snapshot = try XCTUnwrap(preview.sourceSnapshotTask)
        preview.warm(source: source, destination: destination, monitor: monitor)
        XCTAssertTrue(preview.begin(source: source, destination: destination, monitor: monitor))
        XCTAssertFalse(preview.isVisible)
        preview.revealPendingSource()
        XCTAssertTrue(preview.isVisible)
        let image = try makeSnapshotImage()
        try await gate.deliver(image, finishing: snapshot)
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === image)
    }

    func testFailedDisplayCaptureKeepsTheDesktopVisibleUntilEverySourceWindowRefreshes() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let source = [item(1), item(2)]
        preview.warm(source: source, destination: [], monitor: monitor)
        try await driver.waitForStarts(source.count)
        driver.completeAllStarts()
        for stream in driver.streams {
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        }
        try await driver.waitForStops(source.count)
        preview.captureSource(monitor: monitor)
        let snapshot = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(nil, finishing: snapshot)

        XCTAssertTrue(preview.begin(source: source, destination: [], monitor: monitor))
        XCTAssertFalse(preview.isVisible)
        let warmStreams = driver.streams.count
        preview.startPresentationCaptures()
        try await driver.waitForStarts(warmStreams + source.count)
        driver.completeAllStarts()
        for (refreshed, stream) in driver.streams[warmStreams...].enumerated() {
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
            XCTAssertEqual(preview.isVisible, refreshed == source.count - 1)
        }
    }

    func testStandardResolutionSnapshotCannotCoverARetinaSource() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }

        let image = try makeImage(size: monitor.visibleFrame.size)
        preview.captureSource(monitor: monitor)
        let snapshot = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(image, finishing: snapshot)

        XCTAssertFalse(preview.begin(source: [item(1)], destination: [], monitor: monitor))
        XCTAssertFalse(preview.isVisible)
    }

    func testCapturedSourceIsIgnoredWhenTheWorkingFrameChanges() async throws {
        let gate = SnapshotGate()
        let preview = try makeSnapshotPreview(gate)
        defer {
            preview.stop()
            gate.finish()
        }
        let image = try makeSnapshotImage()
        preview.captureSource(monitor: monitor)
        let snapshot = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(image, finishing: snapshot)

        let inset = monitor.visibleFrame.minY - monitor.frame.minY
        let frame = monitor.visibleFrame.offsetBy(dx: 0, dy: -inset)
        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor, workingFrame: frame))
        XCTAssertNil(preview.presentedSourceSnapshot)
    }

    func testSourceSnapshotArrivingAfterStopOrFreezeIsDropped() async throws {
        let image = try makeSnapshotImage()
        let gate = SnapshotGate()
        let preview = try makeSnapshotPreview(gate)
        defer {
            preview.stop()
            gate.finish()
        }

        preview.captureSource(monitor: monitor)
        let stoppedCapture = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.waitForCapture()
        preview.stop()
        try await gate.deliver(image, finishing: stoppedCapture)
        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))
        XCTAssertNil(preview.presentedSourceSnapshot)
        preview.stop()

        preview.captureSource(monitor: monitor)
        let frozenCapture = try XCTUnwrap(preview.sourceSnapshotTask)
        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))
        try await gate.waitForCapture()
        preview.freezeSource()
        try await gate.deliver(image, finishing: frozenCapture)
        XCTAssertNil(preview.presentedSourceSnapshot)
    }

    func testOriginalSourceSnapshotLandingAfterAChainedReplaceIsDropped() async throws {
        let image = try makeSnapshotImage()
        let gate = SnapshotGate()
        let preview = try makeSnapshotPreview(gate)
        defer {
            preview.stop()
            gate.finish()
        }

        preview.captureSource(monitor: monitor)
        let originalCapture = try XCTUnwrap(preview.sourceSnapshotTask)
        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))
        try await gate.waitForCapture()
        XCTAssertTrue(preview.replace(source: [], destination: [], monitor: monitor))
        try await gate.deliver(image, finishing: originalCapture)
        XCTAssertNil(preview.presentedSourceSnapshot)
    }

    func testSourceSnapshotNeedsCaptureAccess() {
        let gate = SnapshotGate()
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            hasCaptureAccess: { false },
            captureDisplay: { _, frame in await gate.capture(frame) }
        )
        preview.captureSource(monitor: monitor)
        XCTAssertNil(preview.sourceSnapshotTask)
        XCTAssertTrue(gate.frames.isEmpty)
    }

    private func makeSnapshotPreview(
        _ gate: SnapshotGate, capture: OverviewThumbnailCapture? = nil
    ) throws -> WorkspaceSwipePreview {
        try WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: makeBackdrop(),
            hasCaptureAccess: { true },
            captureDisplay: { _, frame in await gate.capture(frame) }
        )
    }

    private func makeBackdrop() throws -> WorkspaceSwipeBackdrop {
        let cache = OverviewWallpaperCache()
        cache.desktopImageURL = { _ in nil }
        let image = try makeImage(size: monitor.frame.size)
        cache.captureWallpaper = { _ in image }
        return WorkspaceSwipeBackdrop(wallpaperCache: cache)
    }

    private func makeSnapshotImage() throws -> CGImage {
        let frame = monitor.visibleFrame
        let scale = monitor.backingScale
        return try makeImage(size: CGSize(width: frame.width * scale, height: frame.height * scale))
    }

    private func makeImage(size: CGSize) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(ceil(size.width)), height: Int(ceil(size.height)), bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }

    private var monitor: Monitor {
        Monitor(
            id: .init(displayId: 999), displayId: 999,
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            visibleFrame: CGRect(x: 0, y: 30, width: 1200, height: 750),
            hasNotch: false, backingScale: 2, name: "Preview test"
        )
    }

    private func item(_ id: Int) -> WorkspaceSwipePreview.Item {
        .init(
            handle: WindowHandle(id: WindowToken(pid: 123, windowId: id)),
            frame: CGRect(x: 50, y: 50, width: 400, height: 300)
        )
    }

    @MainActor
    private final class SnapshotGate {
        var frames: [CGRect] = []
        private var pending: CheckedContinuation<CGImage?, Never>?
        private var captureEntered: XCTestExpectation?
        private var isFinished = false

        func capture(_ frame: CGRect) async -> CGImage? {
            guard !isFinished else { return nil }
            frames.append(frame)
            return await withCheckedContinuation { continuation in
                pending = continuation
                captureEntered?.fulfill()
                captureEntered = nil
            }
        }

        func finish() {
            isFinished = true
            pending?.resume(returning: nil)
            pending = nil
            captureEntered = nil
        }

        func waitForCapture() async throws {
            guard pending == nil else { return }
            let entered = XCTestExpectation(description: "Source snapshot capture entered")
            captureEntered = entered
            guard await XCTWaiter.fulfillment(of: [entered], timeout: failureBound) == .completed else {
                XCTFail("Source snapshot capture did not start")
                throw OverviewPreviewTestWaitError.publication
            }
        }

        func deliver(_ image: CGImage?, finishing capture: Task<Void, Never>) async throws {
            try await waitForCapture()
            let continuation = try XCTUnwrap(pending)
            pending = nil
            continuation.resume(returning: image)
            await capture.value
        }
    }
}
