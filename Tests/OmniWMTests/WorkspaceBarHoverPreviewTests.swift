// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceBarHoverPreviewTests: XCTestCase {
    @MainActor
    private final class ManualScheduler {
        private(set) var pending: [(delay: Duration, action: @MainActor () -> Void, cancelled: Bool)] = []

        var scheduler: WorkspaceBarHoverPreviewController.Scheduler {
            { [self] delay, action in
                let index = pending.count
                pending.append((delay, action, false))
                return { [self] in pending[index].cancelled = true }
            }
        }

        var liveDelays: [Duration] {
            pending.filter { !$0.cancelled }.map(\.delay)
        }

        func fireLatest() {
            guard let index = pending.lastIndex(where: { !$0.cancelled }) else { return }
            pending[index].cancelled = true
            pending[index].action()
        }
    }

    private let workspaceId = WorkspaceDescriptor.ID()

    private func target(_ windowIds: [Int], token: WindowToken? = nil) -> WorkspaceBarHoverTarget {
        let windows = windowIds.map { id in
            WorkspaceBarHoverTarget.Window(
                handle: WindowHandle(id: WindowToken(pid: 50, windowId: id)),
                title: "Window \(id)",
                appName: "App",
                icon: nil
            )
        }
        return WorkspaceBarHoverTarget(
            key: .window(workspaceId, token ?? windows[0].handle.id),
            windows: windows,
            attachment: PopupAttachment(sourceFrame: CGRect(x: 100, y: 800, width: 20, height: 20), edge: .below),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            level: .statusBar
        )
    }

    private func makeController(
        driver: OverviewPreviewTestDriver,
        scheduler: ManualScheduler,
        hasCaptureAccess: Bool = true
    ) -> WorkspaceBarHoverPreviewController {
        let controller = WorkspaceBarHoverPreviewController(
            capture: driver.makeCapture(),
            hasCaptureAccess: { hasCaptureAccess },
            scheduleAfter: scheduler.scheduler
        )
        addTeardownBlock { @MainActor in
            controller.dismiss()
            driver.finish()
        }
        return controller
    }

    func testPreviewOpensAfterTheHoverDelayAndStreamsOnlyWhileVisible() async throws {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let hovered = target([1])

        XCTAssertFalse(controller.isActive)
        controller.hoverBegan(hovered)
        XCTAssertTrue(controller.isActive)
        XCTAssertNil(controller.visibleTarget)
        XCTAssertEqual(scheduler.liveDelays, [WorkspaceBarHoverPreviewController.openDelay])
        XCTAssertTrue(driver.streams.isEmpty)

        scheduler.fireLatest()
        XCTAssertTrue(controller.isActive)
        XCTAssertEqual(controller.visibleTarget, hovered)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()

        controller.hoverEnded(hovered.key)
        XCTAssertEqual(scheduler.liveDelays, [WorkspaceBarHoverPreviewController.closeGrace])
        XCTAssertTrue(controller.isActive)
        XCTAssertEqual(controller.visibleTarget, hovered)
        scheduler.fireLatest()
        XCTAssertFalse(controller.isActive)
        XCTAssertNil(controller.visibleTarget)
        try await driver.waitForStops(1)
    }

    func testAnIconWithoutRoomForAPreviewLeavesThePreviewIdle() {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let roomy = target([1])
        let available = roomy.attachment.availableSize(in: roomy.visibleFrame)
        let narrowest = CGFloat(roomy.windows.count + 2) * WorkspaceBarPreviewPanel.padding * 4 / 3
        func shrunk(width: CGFloat = 0, height: CGFloat = 0) -> WorkspaceBarHoverTarget {
            let frame = roomy.visibleFrame
            return WorkspaceBarHoverTarget(
                key: roomy.key,
                windows: roomy.windows,
                attachment: roomy.attachment,
                visibleFrame: CGRect(
                    x: frame.minX, y: frame.minY + height, width: frame.width - width, height: frame.height - height
                ),
                level: roomy.level
            )
        }
        let tooLow = shrunk(height: available.height - WorkspaceBarPreviewPanel.minimumHeight + 1)
        let tooNarrow = shrunk(width: available.width - narrowest)

        for cramped in [tooLow, tooNarrow] {
            controller.hoverBegan(cramped)
            XCTAssertFalse(controller.isActive)
            XCTAssertTrue(scheduler.liveDelays.isEmpty)

            controller.hoverBegan(roomy)
            controller.targetsDidChange { _ in cramped }
            XCTAssertFalse(controller.isActive)
            XCTAssertTrue(scheduler.liveDelays.isEmpty)

            controller.hoverBegan(roomy)
            scheduler.fireLatest()
            XCTAssertEqual(controller.visibleTarget, roomy)
            controller.targetsDidChange { _ in cramped }
            XCTAssertFalse(controller.isActive)

            controller.hoverBegan(roomy)
            scheduler.fireLatest()
            XCTAssertEqual(controller.visibleTarget, roomy)
            controller.hoverBegan(cramped)
            XCTAssertFalse(controller.isActive)
        }

        controller.hoverBegan(shrunk(
            width: available.width - narrowest - 1,
            height: available.height - WorkspaceBarPreviewPanel.minimumHeight
        ))
        XCTAssertTrue(controller.isActive)
    }

    func testLeavingBeforeTheDelayCancelsTheOpen() {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let hovered = target([2])

        controller.hoverBegan(hovered)
        controller.hoverEnded(hovered.key)
        scheduler.fireLatest()

        XCTAssertNil(controller.visibleTarget)
        XCTAssertTrue(scheduler.liveDelays.isEmpty)
        XCTAssertTrue(driver.streams.isEmpty)
    }

    func testSwitchingIconsKeepsTheEarlierIconFrameForAnInstantRevisit() async throws {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let capture = driver.makeCapture()
        let controller = WorkspaceBarHoverPreviewController(
            capture: capture,
            hasCaptureAccess: { true },
            scheduleAfter: scheduler.scheduler
        )
        defer {
            controller.dismiss()
            driver.finish()
        }
        let first = target([11])
        let second = target([12])
        controller.hoverBegan(first)
        scheduler.fireLatest()
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let frame = try makeOverviewPreviewFrame()
        let published = expectation(description: "first icon frame published")
        let forward = capture.onPreview
        capture.onPreview = { handle, preview in
            forward(handle, preview)
            if preview === frame { published.fulfill() }
        }
        driver.streams[0].output.offer(frame)
        await fulfillment(of: [published], timeout: failureBound)

        controller.hoverBegan(second)
        try await driver.waitForStarts(2)

        XCTAssertTrue(capture.preview(for: first.windows[0].handle) === frame)
        driver.completeAllStarts()
        controller.dismiss()
        try await driver.waitForStops(2)
    }

    func testMovingToAnotherIconWhilePreviewingSwitchesInstantly() async throws {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let first = target([3])
        let second = target([4])

        controller.hoverBegan(first)
        scheduler.fireLatest()
        try await driver.waitForStarts(1)
        controller.hoverEnded(first.key)
        controller.hoverBegan(second)

        XCTAssertEqual(controller.visibleTarget, second)
        XCTAssertTrue(scheduler.liveDelays.isEmpty)
        try await driver.waitForStarts(2)
        XCTAssertEqual(driver.streams.map(\.request.handle), [first.windows[0].handle, second.windows[0].handle])
    }

    func testPointerInsideThePreviewKeepsItOpen() {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let grouped = target([5, 6])

        controller.hoverBegan(grouped)
        scheduler.fireLatest()
        controller.hoverEnded(grouped.key)
        controller.pointerInPanelChanged(true)
        XCTAssertTrue(scheduler.liveDelays.isEmpty)
        XCTAssertEqual(controller.visibleTarget, grouped)

        controller.pointerInPanelChanged(false)
        scheduler.fireLatest()
        XCTAssertNil(controller.visibleTarget)
    }

    func testClickingSuppressesReopeningUntilThePointerLeavesTheIcon() {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let hovered = target([7])

        controller.hoverBegan(hovered)
        scheduler.fireLatest()
        controller.dismiss(suppressing: hovered.key)
        XCTAssertNil(controller.visibleTarget)

        controller.hoverBegan(hovered)
        XCTAssertTrue(scheduler.liveDelays.isEmpty)
        controller.hoverEnded(hovered.key)
        controller.hoverBegan(hovered)
        XCTAssertEqual(scheduler.liveDelays, [WorkspaceBarHoverPreviewController.openDelay])
    }

    func testWithoutScreenRecordingThePreviewShowsWithoutStreams() {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler, hasCaptureAccess: false)
        let hovered = target([8])

        controller.hoverBegan(hovered)
        scheduler.fireLatest()

        XCTAssertEqual(controller.visibleTarget, hovered)
        XCTAssertTrue(driver.streams.isEmpty)
    }

    func testBarUpdatesRefreshChangedContentAndDismissMovedOrRemovedIcons() {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let hovered = target([9, 19])
        let retitled = WorkspaceBarHoverTarget(
            key: hovered.key,
            windows: [hovered.windows[0]],
            attachment: hovered.attachment,
            visibleFrame: hovered.visibleFrame,
            level: hovered.level
        )
        let moved = WorkspaceBarHoverTarget(
            key: hovered.key,
            windows: retitled.windows,
            attachment: PopupAttachment(
                anchor: CGPoint(x: hovered.attachment.anchor.x + 40, y: hovered.attachment.anchor.y),
                edge: hovered.attachment.edge
            ),
            visibleFrame: hovered.visibleFrame,
            level: hovered.level
        )

        controller.hoverBegan(hovered)
        scheduler.fireLatest()
        controller.targetsDidChange { _ in hovered }
        XCTAssertEqual(controller.visibleTarget, hovered)
        controller.targetsDidChange { _ in retitled }
        XCTAssertEqual(controller.visibleTarget, retitled)
        controller.targetsDidChange { _ in moved }
        XCTAssertNil(controller.visibleTarget)

        controller.hoverEnded(hovered.key)
        controller.hoverBegan(hovered)
        controller.targetsDidChange { _ in nil }
        XCTAssertTrue(scheduler.liveDelays.isEmpty)
        scheduler.fireLatest()
        XCTAssertNil(controller.visibleTarget)
    }

    func testGroupedPreviewsFitNarrowDisplaysWithoutCoveringAnyBarEdge() throws {
        let panel = WorkspaceBarPreviewPanel(ownedWindowRegistry: OwnedWindowRegistry())
        defer { panel.hide() }
        let base = target([11, 12, 13, 14])
        let visible = CGRect(x: -800, y: -500, width: 320, height: 180)
        let cases: [(WorkspaceBarPosition, CGRect)] = [
            (.overlappingMenuBar, CGRect(x: -800, y: -344, width: 320, height: 24)),
            (.bottom, CGRect(x: -800, y: -500, width: 320, height: 24)),
            (.left, CGRect(x: -800, y: -500, width: 32, height: 180)),
            (.right, CGRect(x: -512, y: -500, width: 32, height: 180))
        ]
        for (position, bar) in cases {
            let hovered = WorkspaceBarHoverTarget(
                key: base.key, windows: base.windows,
                attachment: PopupAttachment(sourceFrame: bar, edge: position.popupEdge),
                visibleFrame: visible, level: base.level
            )
            for thumbnails in [true, false] {
                panel.show(
                    hovered, windows: hovered.windows, overflowCount: 17,
                    showsThumbnails: thumbnails, cachedPreview: { _ in nil }
                )
                XCTAssertTrue(visible.contains(panel.frame), "\(position)")
                XCTAssertFalse(panel.frame.intersects(bar), "\(position)")
                let content = try XCTUnwrap(panel.contentView)
                XCTAssertEqual(content.subviews.count, 5)
                for tile in content.subviews {
                    XCTAssertTrue(content.bounds.contains(tile.frame))
                    XCTAssertGreaterThan(tile.frame.width, 0)
                }
            }
        }
    }

    func testAWideWindowsFrameMapsItsTopAnchoredContentToTheTopOfALayer() throws {
        let wide = try makeOverviewPreviewFrame(
            width: 240, height: 150, contentRect: CGRect(x: 0, y: 0, width: 240, height: 100)
        )
        XCTAssertEqual(wide.contentsRect, CGRect(x: 0, y: 0, width: 1, height: 100.0 / 150))
        XCTAssertEqual(wide.layerContentsRect.minX, 0)
        XCTAssertEqual(wide.layerContentsRect.minY, 50.0 / 150, accuracy: 1e-9)
        XCTAssertEqual(wide.layerContentsRect.maxY, 1, accuracy: 1e-9)

        let exact = try makeOverviewPreviewFrame(width: 240, height: 100)
        XCTAssertEqual(exact.layerContentsRect, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func sized(_ target: WorkspaceBarHoverTarget, _ sizes: [CGSize]) -> WorkspaceBarHoverTarget {
        WorkspaceBarHoverTarget(
            key: target.key,
            windows: zip(target.windows, sizes).map { window, size in
                var window = window
                window.size = size
                return window
            },
            attachment: target.attachment, visibleFrame: target.visibleFrame, level: target.level
        )
    }

    func testThumbnailsTakeTheShapeOfTheirWindows() {
        let wide = CGSize(width: 3840, height: 1600)
        let tall = CGSize(width: 800, height: 1600)
        XCTAssertEqual(
            WorkspaceBarPreviewPanel.thumbnailSize(for: wide, windowCount: 1),
            CGSize(width: 240, height: 100)
        )
        XCTAssertEqual(
            WorkspaceBarPreviewPanel.thumbnailSize(for: tall, windowCount: 1),
            CGSize(width: 75, height: 150)
        )
        let grouped = WorkspaceBarPreviewPanel.thumbnailSize(for: wide, windowCount: 2)
        XCTAssertEqual(grouped.width, 160)
        XCTAssertEqual(grouped.height, 200.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(
            WorkspaceBarPreviewPanel.thumbnailSize(for: nil, windowCount: 1),
            CGSize(width: 240, height: 150)
        )
        XCTAssertEqual(
            WorkspaceBarPreviewPanel.thumbnailSize(for: .zero, windowCount: 1),
            CGSize(width: 240, height: 150)
        )
    }

    func testPanelIsSizedByTheWindowsItShows() throws {
        let panel = WorkspaceBarPreviewPanel(ownedWindowRegistry: OwnedWindowRegistry())
        defer { panel.hide() }
        let wide = sized(target([21]), [CGSize(width: 3840, height: 1600)])
        panel.show(wide, windows: wide.windows, overflowCount: 0, showsThumbnails: true, cachedPreview: { _ in nil })
        XCTAssertEqual(panel.frame.size, CGSize(width: 256, height: 150))

        let mixed = sized(target([22, 23]), [CGSize(width: 3840, height: 1600), CGSize(width: 800, height: 1600)])
        panel.show(mixed, windows: mixed.windows, overflowCount: 0, showsThumbnails: true, cachedPreview: { _ in nil })
        let tiles = try XCTUnwrap(panel.contentView).subviews
        XCTAssertEqual(tiles.map(\.frame.width), [160, 96])
        XCTAssertEqual(tiles.map(\.frame.height), [134, 134])
        XCTAssertEqual(panel.frame.size, CGSize(width: 280, height: 150))
    }

    func testCaptureIsRequestedInTheShapeOfTheWindow() async throws {
        let driver = OverviewPreviewTestDriver()
        let scheduler = ManualScheduler()
        let controller = makeController(driver: driver, scheduler: scheduler)
        let hovered = sized(target([31]), [CGSize(width: 3840, height: 1600)])

        controller.hoverBegan(hovered)
        scheduler.fireLatest()
        try await driver.waitForStarts(1)
        driver.completeAllStarts()

        let request = try XCTUnwrap(driver.streams.first?.request)
        XCTAssertEqual(Double(request.pixelWidth) / Double(request.pixelHeight), 2.4, accuracy: 0.02)
    }

    func testPanelIsClickableOnlyForGroupedPreviews() throws {
        let registry = OwnedWindowRegistry()
        let panel = WorkspaceBarPreviewPanel(ownedWindowRegistry: registry)
        let single = target([10])
        panel.show(
            single,
            windows: single.windows,
            overflowCount: 0,
            showsThumbnails: true,
            cachedPreview: { _ in nil }
        )
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertTrue(single.visibleFrame.contains(panel.frame))
        XCTAssertGreaterThan(panel.frame.width, WorkspaceBarPreviewPanel.tileSize(forWindowCount: 1).width)
        panel.updatePreview(try makeOverviewPreviewFrame(), for: single.windows[0].handle)

        let grouped = target([11, 12, 13, 14, 15])
        panel.show(
            grouped,
            windows: Array(grouped.windows.prefix(WorkspaceBarHoverPreviewController.maximumTiles)),
            overflowCount: 1,
            showsThumbnails: false,
            cachedPreview: { _ in nil }
        )
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.level.rawValue, NSWindow.Level.statusBar.rawValue + 1)
        panel.hide()
        XCTAssertFalse(panel.isVisible)
    }
}
