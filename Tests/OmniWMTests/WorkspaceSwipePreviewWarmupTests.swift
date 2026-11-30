// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceSwipePreviewWarmupTests: XCTestCase {
    func testWarmupStopsEachStreamAtFirstFrameAndCompletesWithoutPanel() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        let first = item(1)
        let second = item(2)
        preview.warm(source: [first], destination: [second], monitor: monitor)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        XCTAssertTrue(preview.isWarming)
        XCTAssertTrue(capture.hasPendingFirstFrames)

        try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        try await driver.waitForStops(1)
        XCTAssertTrue(preview.isWarming)
        XCTAssertTrue(capture.hasPendingFirstFrames)
        XCTAssertEqual(driver.streams[0].stopCount, 1)
        XCTAssertEqual(driver.streams[1].stopCount, 0)
        try await publishWorkspaceSwipeTestFrame(through: driver.streams[1], into: capture)
        try await driver.waitForStops(2)

        XCTAssertFalse(preview.isWarming)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertFalse(preview.isVisible)
        XCTAssertNotNil(capture.preview(for: first.handle))
        XCTAssertNotNil(capture.preview(for: second.handle))
        driver.streams[0].output.offer(try makeWorkspaceSwipeTestFrame(for: driver.streams[0].request))
        XCTAssertNil(driver.streams[0].output.take())
        XCTAssertEqual(driver.streams.count, 2)
    }

    func testWarmupCompletesWhenOneRequestFailsAndOtherPublishes() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        let first = item(1)
        let second = item(2)
        preview.warm(source: [first], destination: [second], monitor: monitor)
        try await driver.waitForStarts(2)
        let failed = try XCTUnwrap(driver.streams.first { $0.request.handle === first.handle })
        let successful = try XCTUnwrap(driver.streams.first { $0.request.handle === second.handle })
        failed.completeStart(error: NSError(domain: "Warmup test", code: 1))
        successful.completeStart()
        try await driver.waitForStops(1)
        XCTAssertTrue(preview.isWarming)

        try await publishWorkspaceSwipeTestFrame(through: successful, into: capture)
        try await driver.waitForStops(2)

        XCTAssertFalse(preview.isWarming)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertNil(capture.preview(for: first.handle))
        XCTAssertNotNil(capture.preview(for: second.handle))
        XCTAssertFalse(preview.isVisible)
    }

    func testDestinationCandidatesGetFirstFrameSlotsBeforeSourceFallback() async throws {
        for isSufficient in [true, false] {
            let driver = OverviewPreviewTestDriver()
            let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
            let preview = makePreview(capture)
            defer {
                preview.stop()
                driver.finish()
            }
            let capacity = OverviewThumbnailCapture.concurrentStartsLimit
            let destination = (0 ..< capacity).map { item($0 + 1) }
            let source = item(capacity + 1)
            preview.warm(source: [source], destination: destination, monitor: monitor)
            try await driver.waitForStarts(destination.count)
            XCTAssertEqual(Set(driver.streams.map(\.request.token)), Set(destination.map(\.token)))

            let first = driver.streams[0]
            first.completeStart()
            if isSufficient {
                try await publishWorkspaceSwipeTestFrame(through: first, into: capture)
            } else {
                try first.output.offer(makeOverviewPreviewFrame(
                    width: first.request.pixelWidth / 2, height: first.request.pixelHeight
                ))
                try await driver.waitForStops(1)
                XCTAssertNil(capture.preview(satisfying: first.request))
            }
            try await driver.waitForStarts(destination.count + 1)
            XCTAssertTrue(driver.streams[destination.count].request.handle === source.handle)
        }
    }

    func testPreparationConvertsWarmupToContinuousCapture() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        let item = item(1)
        preview.warm(source: [item], destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        preview.prepare(source: [item], destination: [], monitor: monitor)
        XCTAssertFalse(preview.isWarming)

        try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        XCTAssertEqual(driver.streams[0].stopCount, 0)
        let second = try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        XCTAssertTrue(capture.preview(for: item.handle) === second)
        XCTAssertEqual(driver.streams.count, 1)
        preview.stop()
        try await driver.waitForStops(1)
    }

    func testCandidateChangesRetainImagesAndRekeyInvalidatesUnrepresentedCache() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        let first = item(1)
        let second = item(2)
        preview.warm(source: [first], destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let firstFrame = try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        try await driver.waitForStops(1)

        preview.warm(source: [second], destination: [], monitor: monitor)
        try await driver.waitForStarts(2)
        XCTAssertTrue(capture.preview(for: first.handle) === firstFrame)
        driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: driver.streams[1], into: capture)
        try await driver.waitForStops(2)
        XCTAssertTrue(capture.preview(for: first.handle) === firstFrame)

        first.handle.id = WindowToken(pid: first.token.pid, windowId: second.token.windowId + 1)
        XCTAssertNil(capture.preview(for: first.handle))
        let rekeyed = WorkspaceSwipePreview.Item(handle: first.handle, frame: first.frame)
        preview.prepare(source: [rekeyed], destination: [], monitor: monitor)
        try await driver.waitForStarts(3)
        XCTAssertNil(capture.preview(for: first.handle))
        XCTAssertNotNil(capture.preview(for: second.handle))
        driver.completeAllStarts()
        preview.stop()
        try await driver.waitForStops(3)
    }

    func testLateRetiredSourceCannotCompleteReplacementWarmup() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        let original = item(1)
        let replacement = item(1)
        preview.warm(source: [original], destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        preview.warm(source: [replacement], destination: [], monitor: monitor)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        try await driver.waitForStops(1)
        driver.streams[0].output.offer(try makeWorkspaceSwipeTestFrame(for: driver.streams[0].request))
        XCTAssertNil(driver.streams[0].output.take())
        XCTAssertTrue(preview.isWarming)
        XCTAssertNil(capture.preview(for: replacement.handle))

        try await publishWorkspaceSwipeTestFrame(through: driver.streams[1], into: capture)
        try await driver.waitForStops(2)
        XCTAssertFalse(preview.isWarming)
        XCTAssertNotNil(capture.preview(for: replacement.handle))
        XCTAssertNil(capture.preview(for: original.handle))
    }

    func testRetainedCandidateImagesStillRespectBudgetAfterWarmup() async throws {
        let first = item(1)
        let second = item(2)
        let frame = try makeWorkspaceSwipeTestFrame(for: first.captureRequest(backingScale: monitor.backingScale))
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, adoptsProvisionalPreviews: false,
            maximumRetainedBytes: frame.surface.allocationSize
        )
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        preview.warm(source: [first], destination: [], monitor: monitor)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture, frame: frame)
        try await driver.waitForStops(1)
        preview.warm(source: [second], destination: [], monitor: monitor)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        let recent = try await publishWorkspaceSwipeTestFrame(through: driver.streams[1], into: capture)
        try await driver.waitForStops(2)

        XCTAssertFalse(preview.isWarming)
        XCTAssertEqual(capture.cachedByteCount, recent.surface.allocationSize)
        XCTAssertTrue(capture.preview(for: second.handle) === recent)
        XCTAssertNil(capture.preview(for: first.handle))
        capture.releaseCache()
        XCTAssertEqual(capture.cachedByteCount, 0)
    }

    func testSevenRetinaCandidatesRemainCachedAfterWarmup() async throws {
        let budget = PreviewCaptureCoordinator.workspaceSwipeBudget
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, adoptsProvisionalPreviews: false, maximumRetainedBytes: budget
        )
        defer {
            capture.clear()
            driver.finish()
        }
        let tall = CGRect(x: 0, y: 0, width: 1259, height: 1380)
        let wide = CGRect(x: 0, y: 0, width: 2554, height: 1404)
        let frames = Array(repeating: tall, count: 6) + [wide]
        let items = frames.enumerated().map { index, frame in
            WorkspaceSwipePreview.Item(
                handle: WindowHandle(id: WindowToken(pid: 123, windowId: 100 + index)),
                frame: frame
            )
        }
        let requests = items.map { $0.captureRequest(backingScale: 2) }
        capture.reconcile(
            represented: Set(items.map(\.handle)),
            visible: requests,
            retainingUnrepresentedPreviews: true,
            firstFrameOnly: true
        )
        let capacity = OverviewThumbnailCapture.concurrentStartsLimit
        try await driver.waitForStarts(capacity)
        XCTAssertEqual(driver.streams.count, capacity)
        for index in requests.indices {
            try await driver.waitForStarts(index + 1)
            let stream = driver.streams[index]
            stream.completeStart()
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
            try await driver.waitForStops(index + 1)
        }
        XCTAssertEqual(driver.streams.count, requests.count)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        for item in items {
            XCTAssertNotNil(
                capture.preview(for: item.handle),
                "Every requested candidate must publish before retirement"
            )
        }

        capture.clear()

        XCTAssertLessThanOrEqual(capture.cachedByteCount, budget)
        for item in items {
            XCTAssertNotNil(
                capture.preview(for: item.handle),
                "Warmup evicted current candidate \(item.handle.token.windowId) before the gesture could use it"
            )
        }
        XCTAssertTrue(driver.streams.allSatisfy { $0.stopCount == 1 })
    }

    func testWarmCacheHitKeepsUsedImageAheadOfUnusedImageAtSameBudget() async throws {
        let first = item(1)
        let reused = item(2)
        let third = item(3)
        let frames = try [first, reused, third].map {
            try makeWorkspaceSwipeTestFrame(for: $0.captureRequest(backingScale: monitor.backingScale))
        }
        let budget = frames[0].surface.allocationSize + frames[1].surface.allocationSize
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, adoptsProvisionalPreviews: false, maximumRetainedBytes: budget
        )
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        preview.warm(source: [first], destination: [reused], monitor: monitor)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        for (item, frame) in zip([first, reused], frames) {
            let stream = try XCTUnwrap(driver.streams.first { $0.request.handle === item.handle })
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture, frame: frame)
        }
        try await driver.waitForStops(2)
        preview.warm(source: [reused], destination: [], monitor: monitor)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertEqual(driver.streams.count, 2)
        preview.warm(source: [third], destination: [], monitor: monitor)
        try await driver.waitForStarts(3)
        driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: driver.streams[2], into: capture, frame: frames[2])
        try await driver.waitForStops(3)
        XCTAssertEqual(capture.cachedByteCount, budget)
        XCTAssertNil(capture.preview(for: first.handle))
        XCTAssertTrue(capture.preview(for: reused.handle) === frames[1])
        XCTAssertTrue(capture.preview(for: third.handle) === frames[2])
        preview.stop()
        capture.releaseCache()
    }

    func testWorldRemovalReleasesAnUnrepresentedSwipePreviewAndRejectsLateFrames() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            capture.clear()
            driver.finish()
        }
        let preview = makePreview(capture)
        defer { preview.stop() }
        controller.layoutRefreshController.workspaceSwipe = WorkspaceSwipePresentation(
            refreshController: controller.layoutRefreshController, previewSurface: preview
        )
        defer {
            preview.stop()
            controller.axEventHandler.cleanup()
            controller.layoutRefreshController.resetState()
            controller.axManager.cleanup()
        }
        let workspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        var items: [WorkspaceSwipePreview.Item] = []
        for index in 0 ..< 3 {
            let token = WindowToken(pid: 999_971, windowId: 999_972 + index)
            _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
            items.append(.init(
                handle: try XCTUnwrap(controller.workspaceManager.handle(for: token)),
                frame: CGRect(x: 0, y: 30, width: 800, height: 600)
            ))
        }
        let frames = try items.dropLast().map {
            try makeWorkspaceSwipeTestFrame(for: $0.captureRequest(backingScale: monitor.backingScale))
        }
        for index in frames.indices {
            preview.warm(source: [items[index]], destination: [], monitor: monitor)
            try await driver.waitForStarts(index + 1)
            driver.completeAllStarts()
            try await publishWorkspaceSwipeTestFrame(
                through: driver.streams[index], into: capture, frame: frames[index]
            )
            try await driver.waitForStops(index + 1)
        }
        XCTAssertTrue(capture.preview(for: items[0].handle) === frames[0])
        controller.workspaceManager.removeWindow(pid: items[0].handle.pid, windowId: items[0].handle.windowId)
        XCTAssertNil(capture.preview(for: items[0].handle))
        XCTAssertEqual(capture.cachedByteCount, frames[1].surface.allocationSize)
        XCTAssertTrue(capture.preview(for: items[1].handle) === frames[1])

        preview.warm(source: [items[2]], destination: [], monitor: monitor)
        try await driver.waitForStarts(3)
        controller.workspaceManager.removeWindow(pid: items[2].handle.pid, windowId: items[2].handle.windowId)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        driver.streams[2].output.offer(frames[0])
        XCTAssertNil(driver.streams[2].output.take())
        XCTAssertNil(capture.preview(for: items[2].handle))
        preview.stop()
        driver.completeAllStarts()
        try await driver.waitForStops(3)
        capture.releaseCache()
    }

    private func makePreview(_ capture: OverviewThumbnailCapture) -> WorkspaceSwipePreview {
        let wallpaper = OverviewWallpaperCache()
        wallpaper.desktopImageURL = { _ in nil }
        wallpaper.captureWallpaper = { _ in nil }
        return WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: WorkspaceSwipeBackdrop(wallpaperCache: wallpaper), hasCaptureAccess: { true }
        )
    }

    private var monitor: Monitor {
        Monitor(
            id: .init(displayId: 999), displayId: 999,
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            visibleFrame: CGRect(x: 0, y: 30, width: 1200, height: 750),
            hasNotch: false, name: "Preview warmup test"
        )
    }

    private func item(_ id: Int) -> WorkspaceSwipePreview.Item {
        .init(
            handle: WindowHandle(id: WindowToken(pid: 123, windowId: id)),
            frame: CGRect(x: 50, y: 50, width: 400, height: 300)
        )
    }
}
