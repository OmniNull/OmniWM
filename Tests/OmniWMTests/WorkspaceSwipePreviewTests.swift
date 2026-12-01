// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceSwipePreviewTests: XCTestCase {
    func testCaptureRequestsUseNativeResolutionOnStandardAndRetinaDisplays() {
        let item = item()
        let standard = item.captureRequest(backingScale: 1)
        let retina = item.captureRequest(backingScale: 2)

        XCTAssertEqual(standard.pixelWidth, 400)
        XCTAssertEqual(standard.pixelHeight, 300)
        XCTAssertEqual(retina.pixelWidth, 800)
        XCTAssertEqual(retina.pixelHeight, 600)
    }

    func testWarmupKeepsSwipeAvailableWhenRetinaPreviewsExceedTheBudget() async throws {
        let retinaFrame = try makeOverviewPreviewFrame(width: 800, height: 600)
        let budget = retinaFrame.surface.allocationSize * 2 - 1
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, adoptsProvisionalPreviews: false, maximumRetainedBytes: budget
        )
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: try makeBackdrop(), hasCaptureAccess: { true }
        )
        defer {
            preview.stop()
            driver.finish()
        }
        let source = [item(windowId: 101)]
        let destination = [item(windowId: 102)]
        let retina = makeMonitor(backingScale: 2)

        preview.warm(source: source, destination: destination, monitor: retina)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        try await publishRequestedFrames(driver.streams[...], into: capture)
        try await driver.waitForStops(2)

        XCTAssertLessThanOrEqual(capture.cachedByteCount, budget)
        XCTAssertTrue(preview.begin(source: source, destination: destination, monitor: retina))
        XCTAssertTrue(driver.streams.allSatisfy { $0.request.pixelWidth == 400 && $0.request.pixelHeight == 300 })
    }

    func testWarmupAccountsForOverviewPreviewsAndKeepsItsScaleWhenPreparingASwipe() async throws {
        let overviewFrame = try makeOverviewPreviewFrame(width: 800, height: 600)
        let budget = overviewFrame.surface.allocationSize * 7 / 2
        let driver = OverviewPreviewTestDriver()
        let overview = driver.makeCapture(maximumRetainedBytes: budget)
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, adoptsProvisionalPreviews: false, maximumRetainedBytes: budget
        )
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: try makeBackdrop(), hasCaptureAccess: { true }
        )
        defer {
            preview.stop()
            overview.clear()
            driver.finish()
        }
        let overviewItem = item(windowId: 100)
        overview.reconcile(
            represented: [overviewItem.handle], visible: [overviewItem.captureRequest(backingScale: 2)]
        )
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publish(overviewFrame, through: driver.streams[0], into: overview)
        overview.clear()
        try await driver.waitForStops(1)

        let source = [item(windowId: 101)]
        let destination = item(windowId: 102)
        let neighbor = item(windowId: 103)
        let retina = makeMonitor(backingScale: 2)
        preview.warm(source: source, destination: [destination, neighbor], monitor: retina)
        try await driver.waitForStarts(4)
        driver.completeAllStarts()
        try await publishRequestedFrames(driver.streams.dropFirst(), into: capture)
        try await driver.waitForStops(4)

        XCTAssertTrue(overview.preview(for: overviewItem.handle) === overviewFrame)
        XCTAssertNotNil(capture.preview(for: neighbor.handle))
        preview.prepare(source: source, destination: [destination], monitor: retina)
        XCTAssertTrue(preview.begin(source: source, destination: [destination], monitor: retina))
        try await driver.waitForStarts(6)
        XCTAssertTrue(driver.streams.dropFirst().allSatisfy {
            $0.request.pixelWidth == 400 && $0.request.pixelHeight == 300
        })
    }

    func testWarmupReplacesCachedAndLivePreviewsAfterBackingScaleChanges() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: try makeBackdrop(), hasCaptureAccess: { true }
        )
        defer {
            preview.stop()
            driver.finish()
        }
        let items = [item()]
        preview.prepare(source: items, destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let first = try makeOverviewPreviewFrame(width: 400, height: 300)
        try await publish(first, through: driver.streams[0], into: capture)
        XCTAssertTrue(capture.preview(for: items[0].handle) === first)

        let retina = makeMonitor(backingScale: 2)
        preview.warm(source: items, destination: [], monitor: retina)
        XCTAssertNil(capture.preview(for: items[0].handle))
        XCTAssertTrue(preview.isWarming, "Expected a new warmup after the scale change")
        try await driver.waitForStops(1)
        try await driver.waitForStarts(2)
        XCTAssertEqual(driver.streams[1].request.pixelWidth, 800)
        XCTAssertEqual(driver.streams[1].request.pixelHeight, 600)
        driver.streams[0].output.offer(first)
        XCTAssertNil(driver.streams[0].output.take())
        XCTAssertFalse(preview.begin(source: items, destination: [], monitor: retina))

        driver.completeAllStarts()
        let retinaFrame = try makeOverviewPreviewFrame(width: 800, height: 600)
        try await publish(retinaFrame, through: driver.streams[1], into: capture)
        try await driver.waitForStops(2)
        XCTAssertTrue(preview.begin(source: items, destination: [], monitor: retina))
    }

    func testPresentationRejectsCachedPreviewAfterBackingScaleChanges() async throws {
        for replacing in [false, true] {
            let driver = OverviewPreviewTestDriver()
            let capture = driver.makeCapture()
            let preview = WorkspaceSwipePreview(
                ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
                backdrop: try makeBackdrop(), hasCaptureAccess: { true }
            )
            defer {
                preview.stop()
                driver.finish()
            }
            let items = [item()]
            preview.warm(source: items, destination: [], monitor: monitor)
            try await driver.waitForStarts(1)
            driver.completeAllStarts()
            let first = try makeOverviewPreviewFrame(width: 400, height: 300)
            try await publish(first, through: driver.streams[0], into: capture)
            try await driver.waitForStops(1)

            let retina = makeMonitor(backingScale: 2)
            if replacing {
                XCTAssertTrue(preview.begin(source: items, destination: [], monitor: monitor))
                XCTAssertFalse(preview.replace(source: items, destination: [], monitor: retina))
            } else {
                XCTAssertFalse(preview.begin(source: items, destination: [], monitor: retina))
            }
        }
    }

    func testPreviewDrawsWindowServerStackBackToFront() {
        let tiled = item(windowId: 101)
        let floating = item(windowId: 102)
        let items = [tiled, floating]

        let ordered = orderedTokens(in: items, ranks: [101: 0, 102: 1])

        XCTAssertEqual(ordered, [floating.token, tiled.token])
    }

    func testPreviewKeepsUnlistedWindowSlotsAndFallsBackWithoutRanks() {
        let items = (101 ... 105).map { item(windowId: $0) }
        let ordered = orderedTokens(in: items, ranks: [101: 1, 103: 3, 105: 2])
        XCTAssertEqual(ordered.map(\.windowId), [103, 102, 105, 104, 101])
        XCTAssertEqual(orderedTokens(in: items, ranks: [:]), items.map(\.token))
    }

    func testMissingPreviewDoesNotShowPanelWhenLateFrameArrives() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            previewCapture: capture,
            backdrop: try makeBackdrop(),
            hasCaptureAccess: { true }
        )
        defer { preview.stop() }
        let item = item()
        preview.prepare(source: [item], destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        XCTAssertFalse(preview.begin(source: [item], destination: [], monitor: monitor))
        let frame = try makeOverviewPreviewFrame()
        try await publish(frame, through: driver.streams[0], into: capture)
        XCTAssertFalse(preview.isVisible)
        XCTAssertTrue(capture.preview(for: item.handle) === frame)
        preview.stop()
        try await driver.waitForStops(1)
    }

    func testStopRetainsCacheAndRetiresCaptureUntilNextPreparation() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            previewCapture: capture,
            backdrop: try makeBackdrop(),
            hasCaptureAccess: { true }
        )
        defer { preview.stop() }
        let item = item()
        preview.prepare(source: [item], destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let frame = try makeOverviewPreviewFrame()
        try await publish(frame, through: driver.streams[0], into: capture)
        preview.stop()
        try await driver.waitForStops(1)
        XCTAssertTrue(capture.preview(for: item.handle) === frame)
        driver.streams[0].output.offer(try makeOverviewPreviewFrame())
        XCTAssertNil(driver.streams[0].output.take())
        XCTAssertEqual(driver.streams.count, 1)

        preview.prepare(source: [item], destination: [], monitor: monitor)
        try await driver.waitForStarts(2)
        XCTAssertTrue(capture.preview(for: item.handle) === frame)
        driver.completeAllStarts()
        preview.stop()
        try await driver.waitForStops(2)
    }

    func testRekeyedParticipantCannotUseOldPreview() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture()
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            previewCapture: capture,
            backdrop: try makeBackdrop(),
            hasCaptureAccess: { true }
        )
        defer { preview.stop() }
        let item = item()
        preview.prepare(source: [item], destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publish(try makeOverviewPreviewFrame(), through: driver.streams[0], into: capture)
        preview.stop()
        try await driver.waitForStops(1)

        item.handle.id = WindowToken(pid: 123, windowId: 457)
        preview.prepare(source: [item], destination: [], monitor: monitor)
        try await driver.waitForStarts(2)
        XCTAssertNil(capture.preview(for: item.handle))
        XCTAssertFalse(preview.begin(source: [item], destination: [], monitor: monitor))
        driver.completeAllStarts()
        preview.stop()
        try await driver.waitForStops(2)
    }

    func testCapturePermissionDenialKeepsOverlayHidden() {
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            hasCaptureAccess: { false }
        )
        XCTAssertFalse(preview.begin(source: [], destination: [], monitor: monitor))
        XCTAssertFalse(preview.isVisible)
    }

    func testIdleStopsReuseWallpaperButVisiblePreviewStopRefreshesIt() throws {
        let image = try makeWallpaperImage()
        var captures = 0
        let cache = OverviewWallpaperCache()
        cache.desktopImageURL = { _ in nil }
        cache.captureWallpaper = { _ in
            captures += 1
            return image
        }
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: WorkspaceSwipeBackdrop(wallpaperCache: cache),
            hasCaptureAccess: { true }
        )
        defer { preview.stop() }
        preview.prepare(source: [], destination: [], monitor: monitor)
        preview.stop()
        preview.prepare(source: [], destination: [], monitor: monitor)
        XCTAssertEqual(captures, 1, "Ordinary trackpad touch cleanup must not trigger another wallpaper capture")

        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))
        preview.stop()
        preview.prepare(source: [], destination: [], monitor: monitor)
        XCTAssertEqual(captures, 2, "A new visible swipe must refresh the wallpaper")
    }

    func testFailedWallpaperCaptureRecoversOnNextSwipeWithoutRecapturingIdleTouches() throws {
        let image = try makeWallpaperImage()
        var wallpaper: CGImage?
        var captures = 0
        let cache = OverviewWallpaperCache()
        cache.desktopImageURL = { _ in nil }
        cache.captureWallpaper = { _ in
            captures += 1
            return wallpaper
        }
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: WorkspaceSwipeBackdrop(wallpaperCache: cache),
            hasCaptureAccess: { true }
        )
        defer { preview.stop() }

        preview.warm(source: [], destination: [], monitor: monitor)
        preview.stop()
        preview.warm(source: [], destination: [], monitor: monitor)
        XCTAssertEqual(captures, 1)
        XCTAssertFalse(preview.begin(source: [], destination: [], monitor: monitor))
        XCTAssertFalse(preview.isVisible)
        preview.stop()

        wallpaper = image
        preview.warm(source: [], destination: [], monitor: monitor)
        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(captures, 2)
    }

    func testCachedBackdropSkipsCaptureAccessCheckUntilItIsCleared() throws {
        let image = try makeWallpaperImage()
        var captures = 0
        var accessChecks = 0
        let cache = OverviewWallpaperCache()
        cache.desktopImageURL = { _ in nil }
        cache.captureWallpaper = { _ in
            captures += 1
            return image
        }
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: WorkspaceSwipeBackdrop(wallpaperCache: cache),
            hasCaptureAccess: {
                accessChecks += 1
                return true
            }
        )
        defer { preview.stop() }

        for _ in 0 ..< 3 {
            preview.warm(source: [], destination: [], monitor: monitor)
        }
        XCTAssertEqual(accessChecks, 1)
        XCTAssertEqual(captures, 1)

        XCTAssertTrue(preview.begin(source: [], destination: [], monitor: monitor))
        XCTAssertEqual(accessChecks, 2)
        preview.stop()
        preview.warm(source: [], destination: [], monitor: monitor)
        XCTAssertEqual(accessChecks, 3)
        XCTAssertEqual(captures, 2)
    }

    func testDeniedCaptureAccessIsCheckedOnEveryWarmAndNeverCaptures() {
        var captures = 0
        var accessChecks = 0
        let cache = OverviewWallpaperCache()
        cache.desktopImageURL = { _ in nil }
        cache.captureWallpaper = { _ in
            captures += 1
            return nil
        }
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: WorkspaceSwipeBackdrop(wallpaperCache: cache),
            hasCaptureAccess: {
                accessChecks += 1
                return false
            }
        )
        defer { preview.stop() }

        for _ in 0 ..< 3 {
            preview.warm(source: [], destination: [], monitor: monitor)
        }
        XCTAssertEqual(accessChecks, 3)
        XCTAssertEqual(captures, 0)
    }

    func testRevokedAccessStillBlocksOverlayAfterCachedWarm() throws {
        let access = CaptureAccess()
        let preview = try WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: makeBackdrop(),
            hasCaptureAccess: { access.check() }
        )
        defer { preview.stop() }

        preview.warm(source: [], destination: [], monitor: monitor)
        access.granted = false
        preview.warm(source: [], destination: [], monitor: monitor)
        XCTAssertEqual(access.checks, 1)
        XCTAssertFalse(preview.begin(source: [], destination: [], monitor: monitor))
        XCTAssertFalse(preview.isVisible)
        XCTAssertEqual(access.checks, 2)
    }

    private func makeBackdrop() throws -> WorkspaceSwipeBackdrop {
        let cache = OverviewWallpaperCache()
        cache.desktopImageURL = { _ in nil }
        let image = try makeWallpaperImage()
        cache.captureWallpaper = { _ in image }
        return WorkspaceSwipeBackdrop(wallpaperCache: cache)
    }

    private func makeWallpaperImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 4800,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }

    private var monitor: Monitor {
        makeMonitor(backingScale: 1)
    }

    private func makeMonitor(backingScale: CGFloat) -> Monitor {
        Monitor(
            id: .init(displayId: 999), displayId: 999,
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            visibleFrame: CGRect(x: 0, y: 30, width: 1200, height: 750),
            hasNotch: false, backingScale: backingScale, name: "Preview test"
        )
    }

    private func orderedTokens(in items: [WorkspaceSwipePreview.Item], ranks: [UInt32: Int]) -> [WindowToken] {
        var tokens: [WindowToken] = []
        WorkspaceSwipePreview.forEachBackToFrontIndex(in: items, ranks: ranks) { tokens.append(items[$0].token) }
        return tokens
    }

    private func item(windowId: Int = 456) -> WorkspaceSwipePreview.Item {
        .init(
            handle: WindowHandle(id: WindowToken(pid: 123, windowId: windowId)),
            frame: CGRect(x: 50, y: 50, width: 400, height: 300)
        )
    }

    private func publishRequestedFrames(
        _ streams: ArraySlice<OverviewPreviewTestStream>, into capture: OverviewThumbnailCapture
    ) async throws {
        for stream in streams {
            let frame = try makeOverviewPreviewFrame(
                width: stream.request.pixelWidth, height: stream.request.pixelHeight
            )
            try await publish(frame, through: stream, into: capture)
        }
    }

    private func publish(
        _ frame: OverviewPreviewFrame,
        through stream: OverviewPreviewTestStream,
        into capture: OverviewThumbnailCapture
    ) async throws {
        let published = expectation(description: "swipe preview published")
        capture.onPreview = { _, preview in if preview === frame { published.fulfill() } }
        stream.output.offer(frame)
        guard await XCTWaiter.fulfillment(of: [published], timeout: failureBound) == .completed else {
            XCTFail("Expected preview publication")
            throw OverviewPreviewTestWaitError.publication
        }
    }

    private final class CaptureAccess {
        var granted = true
        var checks = 0

        func check() -> Bool {
            checks += 1
            return granted
        }
    }
}
