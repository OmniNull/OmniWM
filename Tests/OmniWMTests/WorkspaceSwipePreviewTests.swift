// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceSwipePreviewTests: XCTestCase {
    func testCaptureRequestsUseNativeResolutionOnStandardAndRetinaDisplays() {
        let item = item()
        let retina = makeMonitor(backingScale: 2)
        for display in [monitor, retina] {
            let request = item.captureRequest(backingScale: display.backingScale)
            XCTAssertEqual(request.pixelWidth, Int(ceil(item.frame.width * display.backingScale)))
            XCTAssertEqual(request.pixelHeight, Int(ceil(item.frame.height * display.backingScale)))
        }
        let capped = item.captureRequest(backingScale: retina.backingScale * retina.backingScale)
        let native = item.captureRequest(backingScale: retina.backingScale)
        XCTAssertEqual(capped.pixelWidth, native.pixelWidth)
        XCTAssertEqual(capped.pixelHeight, native.pixelHeight)
    }

    func testWarmupReplacesCachedAndLivePreviewsAfterBackingScaleChanges() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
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
        let firstStream = driver.streams[0]
        let first = try await publishWorkspaceSwipeTestFrame(through: firstStream, into: capture)
        XCTAssertTrue(capture.preview(for: items[0].handle) === first)

        let retina = makeMonitor(backingScale: 2)
        preview.warm(source: items, destination: [], monitor: retina)
        let retinaRequest = items[0].captureRequest(backingScale: retina.backingScale)
        XCTAssertNil(capture.preview(satisfying: retinaRequest))
        XCTAssertTrue(preview.isWarming)
        try await driver.waitForStops(1)
        try await driver.waitForStarts(2)
        let retinaStream = driver.streams[1]
        XCTAssertEqual(retinaStream.request.pixelWidth, retinaRequest.pixelWidth)
        XCTAssertEqual(retinaStream.request.pixelHeight, retinaRequest.pixelHeight)
        firstStream.output.offer(first)
        XCTAssertNil(firstStream.output.take())
        XCTAssertFalse(preview.begin(source: items, destination: [], monitor: retina))

        retinaStream.completeStart()
        try await publishWorkspaceSwipeTestFrame(through: retinaStream, into: capture)
        try await driver.waitForStops(2)
        XCTAssertTrue(preview.begin(source: items, destination: [], monitor: retina))
    }

    func testPresentationRejectsInsufficientCropAfterBackingScaleIncreases() async throws {
        for replacing in [false, true] {
            let driver = OverviewPreviewTestDriver()
            let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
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
            let stream = driver.streams[0]
            let retina = makeMonitor(backingScale: 2)
            let full = items[0].captureRequest(backingScale: retina.backingScale)
            let cropped = try makeOverviewPreviewFrame(
                width: full.pixelWidth, height: full.pixelHeight,
                contentRect: CGRect(x: 0, y: 0, width: stream.request.pixelWidth, height: stream.request.pixelHeight)
            )
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture, frame: cropped)
            try await driver.waitForStops(1)

            if replacing {
                XCTAssertTrue(preview.begin(source: items, destination: [], monitor: monitor))
                XCTAssertFalse(preview.replace(source: items, destination: [], monitor: retina))
            } else {
                XCTAssertFalse(preview.begin(source: items, destination: [], monitor: retina))
            }
        }
    }

    func testRetinaFrameSurvivesWarmupAndChainingAtStandardScale() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: try makeBackdrop(), hasCaptureAccess: { true }
        )
        defer {
            preview.stop()
            driver.finish()
        }
        let items = [item()]
        let retina = makeMonitor(backingScale: 2)
        preview.warm(source: items, destination: [], monitor: retina)
        try await driver.waitForStarts(items.count)
        driver.completeAllStarts()
        let frame = try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        try await driver.waitForStops(items.count)

        preview.warm(source: items, destination: [], monitor: monitor)
        XCTAssertFalse(preview.isWarming)
        XCTAssertEqual(driver.streams.count, items.count)
        XCTAssertTrue(preview.begin(source: items, destination: [], monitor: retina))
        XCTAssertTrue(preview.replace(source: items, destination: [], monitor: monitor))
        XCTAssertTrue(capture.preview(for: items[0].handle) === frame)
    }

    func testWarmSetBeyondTheBudgetFallsBackToStandardResolutionAndBegins() async throws {
        let (driver, capture, preview) = try makeBudgetedPreview()
        defer {
            preview.stop()
            driver.finish()
        }
        let retina = makeMonitor(backingScale: 2)
        let count = PreviewCaptureCoordinator.workspaceSwipeBudget / displaySizedBytes(on: retina) + 1
        let items = displaySizedWindows(0 ..< count, on: retina)
        let source = Array(items.prefix(count / 2))
        let destination = Array(items.dropFirst(count / 2))

        preview.warm(source: source, destination: destination, monitor: retina)
        try await publishStandardFirstFrames(count, of: items[0], through: driver, into: capture)

        XCTAssertFalse(preview.isWarming)
        XCTAssertTrue(preview.begin(source: source, destination: destination, monitor: retina))
    }

    func testKeyboardSwitchKeepsTheWarmedStandardResolution() async throws {
        let (driver, capture, preview) = try makeBudgetedPreview()
        defer {
            preview.stop()
            driver.finish()
        }
        let retina = makeMonitor(backingScale: 2)
        let windowBytes = displaySizedBytes(on: retina)
        let perWorkspace = (WorkspaceSwipeDisplaySnapshot.sharpSetBudget / windowBytes - 1) / 2
        XCTAssertGreaterThan((3 * perWorkspace + 1) * windowBytes, WorkspaceSwipeDisplaySnapshot.sharpSetBudget)
        let source = displaySizedWindows(0 ..< perWorkspace, on: retina)
        let previous = displaySizedWindows(perWorkspace ..< 2 * perWorkspace, on: retina)
        let next = displaySizedWindows(2 * perWorkspace ..< 3 * perWorkspace, on: retina)

        preview.warm(source: source, destination: previous + next, monitor: retina)
        try await publishStandardFirstFrames(3 * perWorkspace, of: source[0], through: driver, into: capture)
        preview.prepare(source: source, destination: next, monitor: retina)

        XCTAssertTrue(preview.begin(source: source, destination: next, monitor: retina))
    }

    func testPrefetchLowersOnlyUpcomingWindowsAndKeepsOnScreenStreams() async throws {
        let (driver, capture, preview) = try makeBudgetedPreview()
        defer {
            preview.stop()
            driver.finish()
        }
        let retina = makeMonitor(backingScale: 2)
        let shown = displaySizedWindows(0 ..< 1, on: retina)
        let upcomingCount = WorkspaceSwipeDisplaySnapshot.sharpSetBudget / displaySizedBytes(on: retina) - 1
        let upcoming = displaySizedWindows(shown.count ..< shown.count + upcomingCount, on: retina)
        let sharp = shown[0].captureRequest(backingScale: retina.backingScale)
        let standard = upcoming[0].captureRequest(backingScale: monitor.backingScale)

        preview.warm(source: shown, destination: [], monitor: retina)
        try await driver.waitForStarts(shown.count)
        driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        try await driver.waitForStops(shown.count)
        XCTAssertTrue(preview.begin(source: shown, destination: [], monitor: retina))
        preview.startPresentationCaptures()
        try await driver.waitForStarts(shown.count + 1)
        let live = driver.streams[shown.count]
        XCTAssertEqual(live.request, sharp)
        live.completeStart()
        try await publishWorkspaceSwipeTestFrame(through: live, into: capture)

        preview.prefetch(shown: shown, upcoming: upcoming, monitor: retina)
        try await driver.waitForStarts(shown.count + 2)
        XCTAssertEqual(live.stopCount, 0)
        let next = driver.streams[shown.count + 1]
        XCTAssertEqual(next.request.pixelWidth, standard.pixelWidth)
        XCTAssertEqual(next.request.pixelHeight, standard.pixelHeight)
    }

    func testActivePrefetchUpgradesCachedTargetBeforeAChainedSlide() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: try makeBackdrop(), hasCaptureAccess: { true }
        )
        defer {
            preview.stop()
            driver.finish()
        }
        let shown = [item(windowId: 457)]
        let upcoming = [item()]
        preview.warm(source: shown, destination: upcoming, monitor: monitor)
        let warmed = shown.count + upcoming.count
        try await driver.waitForStarts(warmed)
        driver.completeAllStarts()
        for stream in driver.streams {
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        }
        try await driver.waitForStops(warmed)
        XCTAssertTrue(preview.begin(source: shown, destination: [], monitor: monitor))
        preview.startPresentationCaptures()
        try await driver.waitForStarts(warmed + shown.count)
        driver.streams[warmed].completeStart()

        let retina = makeMonitor(backingScale: 2)
        preview.prefetch(shown: shown, upcoming: upcoming, monitor: retina)
        let started = warmed + shown.count
        try await driver.waitForStarts(started + warmed)
        for stream in driver.streams[started...] {
            let item = try XCTUnwrap((shown + upcoming).first { $0.handle === stream.request.handle })
            XCTAssertEqual(stream.request, item.captureRequest(backingScale: retina.backingScale))
            stream.completeStart()
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        }
        XCTAssertTrue(preview.replace(source: shown, destination: upcoming, monitor: retina))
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
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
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
        let frame = try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        XCTAssertFalse(preview.isVisible)
        XCTAssertTrue(capture.preview(for: item.handle) === frame)
        preview.stop()
        try await driver.waitForStops(1)
    }

    func testStopRetainsCacheAndRetiresCaptureUntilNextPreparation() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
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
        let frame = try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        preview.stop()
        try await driver.waitForStops(1)
        XCTAssertTrue(capture.preview(for: item.handle) === frame)
        driver.streams[0].output.offer(frame)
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
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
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
        try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        preview.stop()
        try await driver.waitForStops(1)

        item.handle.id = WindowToken(pid: item.token.pid, windowId: item.token.windowId + 1)
        XCTAssertFalse(preview.begin(source: [item], destination: [], monitor: monitor))
        let rekeyed = WorkspaceSwipePreview.Item(handle: item.handle, frame: item.frame)
        preview.prepare(source: [rekeyed], destination: [], monitor: monitor)
        try await driver.waitForStarts(2)
        XCTAssertNil(capture.preview(for: item.handle))
        XCTAssertFalse(preview.begin(source: [rekeyed], destination: [], monitor: monitor))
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

    private func makeBudgetedPreview() throws
        -> (driver: OverviewPreviewTestDriver, capture: OverviewThumbnailCapture, preview: WorkspaceSwipePreview)
    {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, adoptsProvisionalPreviews: false,
            maximumRetainedBytes: PreviewCaptureCoordinator.workspaceSwipeBudget
        )
        let preview = WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: try makeBackdrop(), hasCaptureAccess: { true }
        )
        return (driver, capture, preview)
    }

    private func displaySizedBytes(on display: Monitor) -> Int {
        WorkspaceSwipeDisplaySnapshot.estimatedBytes(
            of: display.visibleFrame, scale: WorkspaceSwipeDisplaySnapshot.captureScale(display.backingScale)
        )
    }

    private func displaySizedWindows(_ ids: Range<Int>, on display: Monitor) -> [WorkspaceSwipePreview.Item] {
        ids.map { .init(handle: WindowHandle(id: WindowToken(pid: 123, windowId: $0)), frame: display.visibleFrame) }
    }

    private func publishStandardFirstFrames(
        _ count: Int, of item: WorkspaceSwipePreview.Item,
        through driver: OverviewPreviewTestDriver, into capture: OverviewThumbnailCapture
    ) async throws {
        let standard = item.captureRequest(backingScale: monitor.backingScale)
        for index in 0 ..< count {
            try await driver.waitForStarts(index + 1)
            let stream = driver.streams[index]
            XCTAssertEqual(stream.request.pixelWidth, standard.pixelWidth)
            XCTAssertEqual(stream.request.pixelHeight, standard.pixelHeight)
            stream.completeStart()
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
            try await driver.waitForStops(index + 1)
        }
    }

    private func makeBackdrop() throws -> WorkspaceSwipeBackdrop {
        let cache = OverviewWallpaperCache()
        cache.desktopImageURL = { _ in nil }
        let image = try makeWallpaperImage()
        cache.captureWallpaper = { _ in image }
        return WorkspaceSwipeBackdrop(wallpaperCache: cache)
    }

    private func makeWallpaperImage() throws -> CGImage {
        let size = monitor.frame.size
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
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

    private final class CaptureAccess {
        var granted = true
        var checks = 0

        func check() -> Bool {
            checks += 1
            return granted
        }
    }
}

func makeWorkspaceSwipeTestFrame(for request: OverviewPreviewRequest) throws -> OverviewPreviewFrame {
    try makeOverviewPreviewFrame(width: request.pixelWidth, height: request.pixelHeight)
}

@MainActor @discardableResult
func publishWorkspaceSwipeTestFrame(
    through stream: OverviewPreviewTestStream, into capture: OverviewThumbnailCapture,
    frame suppliedFrame: OverviewPreviewFrame? = nil
) async throws -> OverviewPreviewFrame {
    let frame = try suppliedFrame ?? makeWorkspaceSwipeTestFrame(for: stream.request)
    let published = XCTestExpectation(description: "swipe preview frame published")
    let onPreview = capture.onPreview
    capture.onPreview = { handle, preview in
        onPreview(handle, preview)
        if preview === frame { published.fulfill() }
    }
    defer { capture.onPreview = onPreview }
    stream.output.offer(frame)
    guard await XCTWaiter.fulfillment(of: [published], timeout: failureBound) == .completed else {
        XCTFail("Expected preview publication")
        throw OverviewPreviewTestWaitError.publication
    }
    return frame
}
