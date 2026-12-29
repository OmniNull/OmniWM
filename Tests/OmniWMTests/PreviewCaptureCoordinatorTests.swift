// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class PreviewCaptureCoordinatorTests: XCTestCase {
    func testOnlyPictureBeforeStartReturnsSurvivesRepeatedDemand() async throws {
        let consumers: [OverviewFrameTrace.PreviewConsumer] = [
            .overview, .workspaceBarHover, .workspaceSwipe, .windowSwitcher
        ]
        for consumer in consumers {
            let driver = OverviewPreviewTestDriver()
            let capture = driver.makeCapture(consumer: consumer)
            defer {
                capture.clear()
                driver.finish()
            }
            let window = handle(1)
            let visible = [request(window)]
            let once = consumer == .windowSwitcher
            capture.reconcile(represented: [window], visible: visible, firstFrameOnly: once)
            try await driver.waitForStarts(1)
            let original = try XCTUnwrap(driver.streams.first)
            let frame = try makeOverviewPreviewFrame()
            try await publish(frame, for: window, into: capture, driver: driver)
            XCTAssertFalse(capture.hasPendingFirstFrames)
            if once {
                original.completeStart()
                try await driver.waitForStops(1)
            } else {
                try await settleStarts(1, in: capture, driver: driver)
            }
            capture.reconcile(represented: [window], visible: visible, firstFrameOnly: once)
            XCTAssertFalse(capture.hasPendingFirstFrames)
            XCTAssertTrue(capture.preview(for: window) === frame)
            XCTAssertEqual(original.stopCount, once ? 1 : 0)
            XCTAssertEqual(driver.streams.count, 1)
        }
    }

    func testRefusedOnlyLiveSwipePictureReleasesReservationAndCanBeRequestedAgain() async throws {
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe)
        defer {
            capture.clear()
            driver.finish()
        }
        let window = handle(1)
        let target = request(window)
        capture.reconcile(represented: [window], visible: [target])
        try await driver.waitForStarts(1)
        try await settleStarts(1, in: capture, driver: driver)
        XCTAssertGreaterThan(capture.budgetUsage.reservedBytes, 0)
        let first = try XCTUnwrap(driver.streams.first)
        let short = try makeOverviewPreviewFrame(width: target.pixelWidth, height: target.pixelHeight / 2)
        XCTAssertFalse(short.covers(target))
        var settled = false
        capture.onReadinessChange = { [weak capture] in settled = capture?.hasPendingFirstFrames == false }
        first.output.offer(short)
        try await driver.waitForStops(1)
        XCTAssertTrue(settled)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertNil(capture.preview(for: window))
        XCTAssertEqual(capture.budgetUsage.reservedBytes, 0)

        capture.reconcile(represented: [window], visible: [target])
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        let full = try makeOverviewPreviewFrame(width: target.pixelWidth, height: target.pixelHeight)
        first.output.offer(full)
        XCTAssertNil(first.output.take())
        try await publish(full, for: window, into: capture, driver: driver)
        XCTAssertTrue(capture.preview(for: window) === full)
    }

    func testReturningSpaceRestartsOnlyStillWantedPreviewsWithoutAnotherReconcile() async throws {
        let driver = OverviewPreviewTestDriver()
        let frame = try makeOverviewPreviewFrame()
        let bytes = frame.surface.allocationSize
        let capture = driver.makeCapture(maximumRetainedBytes: bytes)
        defer {
            capture.clear()
            driver.finish()
        }
        let reservation = try XCTUnwrap(capture.reserveSnapshot(bytes: bytes))
        let removed = handle(1)
        let wanted = handle(2)
        let windows = [removed, wanted]
        capture.reconcile(represented: Set(windows), visible: windows.map { request($0) })
        try await driver.waitForStarts(windows.count)
        try await settleStarts(windows.count, in: capture, driver: driver)
        for stream in driver.streams { stream.output.offer(frame) }
        try await driver.waitForStops(windows.count)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertEqual(capture.cachedByteCount, 0)

        XCTAssertTrue(reservation.resize(to: 0))
        capture.remove(handle: removed)
        try await driver.waitForStarts(windows.count + 1)
        let replacement = try XCTUnwrap(driver.streams.last)
        XCTAssertTrue(replacement.request.handle === wanted)
        replacement.completeStart()
        let current = try makeOverviewPreviewFrame()
        try await publish(current, for: wanted, into: capture, driver: driver)
        XCTAssertTrue(capture.preview(for: wanted) === current)
        XCTAssertNil(capture.preview(for: removed))
    }

    func testRefusedUpdateKeepsDisplayedFrameUntilPinReleaseAllowsFreshCapture() async throws {
        let driver = OverviewPreviewTestDriver()
        let displayed = try makeOverviewPreviewFrame()
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, maximumRetainedBytes: displayed.surface.allocationSize
        )
        defer {
            capture.clear()
            driver.finish()
        }
        let window = handle(1)
        capture.reconcile(represented: [window], visible: [request(window)])
        try await driver.waitForStarts(1)
        try await settleStarts(1, in: capture, driver: driver)
        try await publish(displayed, for: window, into: capture, driver: driver)
        let pin = try XCTUnwrap(capture.pinPresentation([displayed]))
        let blocked = try makeOverviewPreviewFrame()
        try XCTUnwrap(driver.streams.first).output.offer(blocked)
        try await driver.waitForStops(1)
        XCTAssertTrue(capture.preview(for: window) === displayed)
        XCTAssertEqual(capture.budgetUsage.pinnedBytes, displayed.surface.allocationSize)

        pin.release(displayed)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        let current = try makeOverviewPreviewFrame()
        try await publish(current, for: window, into: capture, driver: driver)
        XCTAssertTrue(capture.preview(for: window) === current)
    }

    func testBlockedLiveSwipeStartsWhenItsFirstReservationFits() async throws {
        let driver = OverviewPreviewTestDriver()
        let frame = try makeOverviewPreviewFrame()
        let bytes = frame.surface.allocationSize
        let capture = driver.makeCapture(consumer: .workspaceSwipe, maximumRetainedBytes: bytes)
        defer {
            capture.clear()
            driver.finish()
        }
        let window = handle(1)
        let reservation = try XCTUnwrap(capture.reserveSnapshot(bytes: bytes))
        capture.reconcile(represented: [window], visible: [request(window)])
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertEqual(capture.budgetUsage.reservedBytes, bytes)
        XCTAssertTrue(reservation.resize(to: 0))
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publish(frame, for: window, into: capture, driver: driver)
        XCTAssertTrue(capture.preview(for: window) === frame)
        XCTAssertEqual(capture.budgetUsage.reservedBytes, 0)
    }

    func testOlderSharedPictureCannotMaskEvictionOfTheOnlyLiveSwipePicture() async throws {
        let driver = OverviewPreviewTestDriver()
        let overview = driver.makeCapture()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            overview.clear()
            capture.clear()
            driver.finish()
        }
        let window = handle(1)
        let target = request(window)
        overview.reconcile(represented: [window], visible: [target])
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let old = try makeOverviewPreviewFrame()
        try await publish(old, for: window, into: overview, driver: driver)
        capture.reconcile(represented: [window], visible: [target], requiresFreshFrames: true)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        try await publish(makeOverviewPreviewFrame(), for: window, into: capture, driver: driver)
        driver.coordinator.handleMemoryPressure(.warning)
        XCTAssertNil(capture.preview(for: window))
        driver.coordinator.handleMemoryPressure(.normal)
        XCTAssertTrue(capture.preview(satisfying: target) === old)
        capture.reconcile(represented: [window], visible: [target], requiresFreshFrames: true)
        try await driver.waitForStops(1)
        try await driver.waitForStarts(3)
        driver.completeAllStarts()
        let current = try makeOverviewPreviewFrame()
        try await publish(current, for: window, into: capture, driver: driver)
        XCTAssertTrue(capture.preview(for: window) === current)
    }

    func testProvisionalConsumerShowsNewestFrameFromAnotherConsumer() async throws {
        let driver = OverviewPreviewTestDriver()
        let overview = driver.makeCapture()
        let swipe = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let hover = driver.makeCapture(consumer: .workspaceBarHover)
        defer {
            overview.clear()
            swipe.clear()
            hover.clear()
            driver.finish()
        }
        let window = handle(1)
        overview.reconcile(represented: [window], visible: [request(window)])
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let older = try makeOverviewPreviewFrame()
        try await publish(older, for: window, into: overview, driver: driver)
        swipe.reconcile(
            represented: [window],
            visible: [request(window, width: 160, height: 120)],
            retainingUnrepresentedPreviews: true
        )
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        let newer = try makeOverviewPreviewFrame(width: 160, height: 120)
        try await publish(newer, for: window, into: swipe, driver: driver)

        XCTAssertTrue(hover.preview(for: window) === newer)
        XCTAssertEqual(driver.streams.count, 2)
        overview.clear()
        swipe.clear()
        try await driver.waitForStops(2)
    }

    func testARequiredFreshSwipeFrameCannotBeSatisfiedByAnotherConsumersCache() async throws {
        let driver = OverviewPreviewTestDriver()
        let overview = driver.makeCapture()
        let swipe = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            overview.clear()
            swipe.clear()
            driver.finish()
        }
        let window = handle(1)
        let visible = [request(window)]
        overview.reconcile(represented: [window], visible: visible)
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let old = try makeOverviewPreviewFrame()
        try await publish(old, for: window, into: overview, driver: driver)
        var published: [OverviewPreviewFrame] = []
        swipe.onPreview = { _, frame in
            if let frame { published.append(frame) }
        }
        swipe.reconcile(represented: [window], visible: visible, requiresFreshFrames: true)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        XCTAssertTrue(published.isEmpty)
        XCTAssertNil(swipe.preview(for: window))
        let fresh = try makeOverviewPreviewFrame()
        try await publish(fresh, for: window, into: swipe, driver: driver)
        XCTAssertEqual(published.count, 1)
        XCTAssertTrue(published.first === fresh)
    }

    func testRefreshingASnapshotChargesAndReturnsExactlyItsShareOfTheBudget() throws {
        let frame = try makeOverviewPreviewFrame()
        let size = frame.surface.allocationSize
        let budget = size * 2
        let driver = OverviewPreviewTestDriver()
        let swipe = driver.makeCapture(consumer: .workspaceSwipe, maximumRetainedBytes: budget)
        let current = try XCTUnwrap(swipe.reserveSnapshot(bytes: size))
        let next = try XCTUnwrap(swipe.reserveSnapshot(bytes: size))
        XCTAssertEqual(swipe.budgetUsage.reservedBytes, budget)
        XCTAssertNil(swipe.reserveSnapshot(bytes: size))
        XCTAssertTrue(current.resize(to: 0))
        XCTAssertTrue(next.resize(to: budget))
        XCTAssertEqual(swipe.budgetUsage.reservedBytes, budget)
        XCTAssertTrue(next.resize(to: 0))
        XCTAssertEqual(swipe.budgetUsage.reservedBytes, 0)
    }

    func testSufficientOnlyConsumerAdoptsLargeEnoughFramesAndSkipsTheirWarmup() async throws {
        let driver = OverviewPreviewTestDriver()
        let overview = driver.makeCapture()
        let swipe = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        defer {
            overview.clear()
            swipe.clear()
            driver.finish()
        }
        let small = handle(1)
        let large = handle(2)
        overview.reconcile(represented: [small, large], visible: [request(small), request(large)])
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        let smallFrame = try makeOverviewPreviewFrame(width: 80, height: 60)
        let largeFrame = try makeOverviewPreviewFrame(width: 800, height: 600)
        try await publish(smallFrame, for: small, into: overview, driver: driver)
        try await publish(largeFrame, for: large, into: overview, driver: driver)
        XCTAssertNil(swipe.preview(for: small))

        swipe.reconcile(
            represented: [small, large],
            visible: [request(small, width: 400, height: 300), request(large, width: 400, height: 300)],
            retainingUnrepresentedPreviews: true,
            firstFrameOnly: true
        )
        try await driver.waitForStarts(3)

        XCTAssertEqual(driver.streams.count, 3)
        XCTAssertTrue(driver.streams[2].request.handle === small)
        XCTAssertTrue(swipe.preview(for: large) === largeFrame)
        XCTAssertNil(swipe.preview(for: small))
        driver.completeAllStarts()
        overview.clear()
        swipe.clear()
        try await driver.waitForStops(3)
    }

    func testSufficientOnlyConsumerRejectsFramesShortOnEitherAxis() async throws {
        for (width, height) in [(800, 200), (200, 800)] {
            let driver = OverviewPreviewTestDriver()
            let overview = driver.makeCapture()
            let swipe = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
            defer {
                overview.clear()
                swipe.clear()
                driver.finish()
            }
            let window = handle(1)
            overview.reconcile(represented: [window], visible: [request(window, width: width, height: height)])
            try await driver.waitForStarts(1)
            driver.completeAllStarts()
            let wide = try makeOverviewPreviewFrame(width: width, height: height)
            try await publish(wide, for: window, into: overview, driver: driver)

            swipe.reconcile(
                represented: [window],
                visible: [request(window, width: 400, height: 300)],
                retainingUnrepresentedPreviews: true,
                firstFrameOnly: true
            )

            XCTAssertNil(swipe.preview(for: window))
            XCTAssertTrue(swipe.hasPendingFirstFrames)
            guard swipe.hasPendingFirstFrames else { continue }
            try await driver.waitForStarts(2)
            XCTAssertTrue(driver.streams[1].request.handle === window)
            driver.completeAllStarts()
            overview.clear()
            swipe.clear()
            try await driver.waitForStops(2)
        }
    }

    func testSharedBudgetEvictsLeastRecentIdleFramesAndKeepsActiveConsumerFrames() async throws {
        let frames = try (0 ..< 3).map { _ in try makeOverviewPreviewFrame() }
        let budget = frames[0].surface.allocationSize * 2
        let driver = OverviewPreviewTestDriver()
        let active = driver.makeCapture(maximumRetainedBytes: budget)
        let idle = driver.makeCapture(consumer: .workspaceBarHover, maximumRetainedBytes: budget)
        defer {
            active.clear()
            idle.clear()
            driver.finish()
        }
        let handles = (1 ... 3).map(handle)
        idle.reconcile(
            represented: [handles[1], handles[2]],
            visible: [request(handles[1]), request(handles[2])],
            prioritizing: handles[1]
        )
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        try await publish(frames[1], for: handles[1], into: idle, driver: driver)
        try await publish(frames[2], for: handles[2], into: idle, driver: driver)
        idle.clear()
        try await driver.waitForStops(2)
        XCTAssertEqual(idle.cachedByteCount, budget)

        active.reconcile(represented: [handles[0]], visible: [request(handles[0])])
        try await driver.waitForStarts(3)
        driver.completeAllStarts()
        try await publish(frames[0], for: handles[0], into: active, driver: driver)
        driver.coordinator.trimRetainedPreviews()

        XCTAssertTrue(active.retainedPreview(matching: handles[0].token)?.frame === frames[0])
        XCTAssertTrue(idle.retainedPreview(matching: handles[1].token)?.frame === frames[1])
        XCTAssertNil(idle.retainedPreview(matching: handles[2].token))
        active.clear()
        try await driver.waitForStops(3)
    }

    func testFrameSharedByConsumersCountsOnceAgainstBudget() async throws {
        let frame = try makeOverviewPreviewFrame()
        let driver = OverviewPreviewTestDriver()
        let owner = driver.makeCapture(maximumRetainedBytes: frame.surface.allocationSize)
        let adopter = driver.makeCapture(
            consumer: .workspaceBarHover,
            maximumRetainedBytes: frame.surface.allocationSize
        )
        defer {
            owner.clear()
            adopter.clear()
            driver.finish()
        }
        let window = handle(1)
        owner.reconcile(represented: [window], visible: [request(window)])
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publish(frame, for: window, into: owner, driver: driver)
        owner.clear()
        try await driver.waitForStops(1)

        XCTAssertTrue(adopter.preview(for: window) === frame)
        driver.coordinator.trimRetainedPreviews()

        XCTAssertTrue(owner.retainedPreview(matching: window.token)?.frame === frame)
        XCTAssertTrue(adopter.retainedPreview(matching: window.token)?.frame === frame)
    }

    func testSwipeSnapshotAndOverlappingLayerHoldsShareOneBudget() throws {
        let displayed = try makeOverviewPreviewFrame()
        let replacement = try makeOverviewPreviewFrame()
        let frameBytes = displayed.surface.allocationSize
        let driver = OverviewPreviewTestDriver()
        let swipe = driver.makeCapture(consumer: .workspaceSwipe, maximumRetainedBytes: frameBytes * 2)
        let pin = try XCTUnwrap(swipe.pinPresentation([displayed, displayed]))
        let snapshot = try XCTUnwrap(swipe.reserveSnapshot(bytes: frameBytes))
        defer { withExtendedLifetime(snapshot) {} }

        XCTAssertEqual(swipe.budgetUsage.retainedBytes, frameBytes)
        XCTAssertEqual(swipe.budgetUsage.pinnedBytes, frameBytes)
        XCTAssertEqual(swipe.budgetUsage.reservedBytes, frameBytes)
        XCTAssertFalse(snapshot.resize(to: frameBytes + replacement.surface.allocationSize))
        XCTAssertFalse(pin.retain(replacement))

        pin.release(displayed)
        XCTAssertFalse(pin.retain(replacement))
        pin.release(displayed)
        XCTAssertTrue(pin.retain(replacement))
        XCTAssertEqual(swipe.budgetUsage.pinnedBytes, replacement.surface.allocationSize)
    }

    func testDiscardingAnInsufficientSwipeFrameBeforeReservationKeepsAnIdleConsumer() async throws {
        let stale = try makeOverviewPreviewFrame()
        let idleFrame = try makeOverviewPreviewFrame()
        let budget = stale.surface.allocationSize + idleFrame.surface.allocationSize
        let driver = OverviewPreviewTestDriver()
        let idle = driver.makeCapture(maximumRetainedBytes: budget)
        let swipe = driver.makeCapture(consumer: .workspaceSwipe, maximumRetainedBytes: budget)
        defer {
            idle.clear()
            swipe.clear()
            driver.finish()
        }
        let idleWindow = handle(1)
        let swipeWindow = handle(2)
        let low = request(swipeWindow, width: stale.surface.width, height: stale.surface.height)
        let high = request(swipeWindow, width: low.pixelWidth * 2, height: low.pixelHeight * 2)
        idle.reconcile(represented: [idleWindow], visible: [request(idleWindow)])
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publish(idleFrame, for: idleWindow, into: idle, driver: driver)
        idle.clear()
        try await driver.waitForStops(1)

        swipe.reconcile(represented: [swipeWindow], visible: [low], firstFrameOnly: true)
        try await driver.waitForStarts(2)
        driver.completeAllStarts()
        try await publish(stale, for: swipeWindow, into: swipe, driver: driver)
        try await driver.waitForStops(2)
        swipe.discardInsufficientPreviews(for: [high])
        let snapshot = try XCTUnwrap(swipe.reserveSnapshot(bytes: stale.surface.allocationSize))

        XCTAssertNil(swipe.preview(satisfying: high))
        XCTAssertTrue(idle.retainedPreview(matching: idleWindow.token)?.frame === idleFrame)
        XCTAssertEqual(snapshot.bytes + swipe.budgetUsage.retainedBytes, budget)
    }

    func testPriorityDemandReclaimsSpeculationBeforeEvictingIdlePreview() async throws {
        for isSnapshot in [true, false] {
            let driver = OverviewPreviewTestDriver()
            let frame = try makeOverviewPreviewFrame()
            let idleWindow = handle(1)
            let swipeWindow = handle(2)
            let speculative = request(swipeWindow, width: frame.surface.width, height: frame.surface.height)
            let speculativeBytes = speculative.pixelWidth * speculative.pixelHeight * MemoryLayout<UInt32>.stride
            let priorityBytes = isSnapshot ? speculativeBytes : frame.surface.allocationSize
            let budget = frame.surface.allocationSize + priorityBytes
            let idle = driver.makeCapture(maximumRetainedBytes: budget)
            let swipe = driver.makeCapture(consumer: .workspaceSwipe, maximumRetainedBytes: budget)
            defer {
                idle.clear()
                swipe.clear()
                driver.finish()
            }

            idle.reconcile(represented: [idleWindow], visible: [request(idleWindow)])
            try await driver.waitForStarts(1)
            driver.completeAllStarts()
            try await publish(frame, for: idleWindow, into: idle, driver: driver)
            idle.clear()
            try await driver.waitForStops(1)

            swipe.reconcile(represented: [swipeWindow], visible: [speculative], firstFrameOnly: true)
            try await driver.waitForStarts(2)
            try await settleStarts(1, in: swipe, driver: driver)
            XCTAssertEqual(swipe.budgetUsage.reservedBytes, speculativeBytes)

            let snapshot: PreviewCaptureCoordinator.Reservation?
            if isSnapshot {
                snapshot = try XCTUnwrap(swipe.reserveSnapshot(bytes: priorityBytes))
            } else {
                snapshot = nil
                let replacement = try makeOverviewPreviewFrame(width: frame.surface.width, height: frame.surface.height)
                XCTAssertTrue(driver.coordinator.admitPreview(
                    replacement, replacing: handle(3), in: swipe, prioritizingPresentation: true
                ))
            }
            XCTAssertTrue(idle.retainedPreview(matching: idleWindow.token)?.frame === frame)
            XCTAssertEqual(swipe.budgetUsage.reservedBytes, snapshot?.bytes ?? 0)
            try await driver.waitForStops(2)
        }
    }

    func testRemovingAStartedSwipeSourceRefillsTheFreedFirstFrameSlot() async throws {
        let driver = OverviewPreviewTestDriver()
        let swipe = driver.makeCapture(consumer: .workspaceSwipe)
        defer {
            swipe.clear()
            driver.finish()
        }
        let capacity = OverviewThumbnailCapture.concurrentStartsLimit
        let handles = (1 ... capacity + 1).map(handle)
        swipe.reconcile(represented: Set(handles), visible: handles.map { request($0) }, firstFrameOnly: true)
        try await driver.waitForStarts(capacity)
        try await settleStarts(capacity, in: swipe, driver: driver)
        XCTAssertEqual(driver.streams.count, capacity)

        driver.coordinator.windowRemoved(handles[0].token)

        try await driver.waitForStops(1)
        try await driver.waitForStarts(handles.count)
        XCTAssertTrue(driver.streams.last?.request.handle === handles.last)
    }

    private func settleStarts(
        _ count: Int, in capture: OverviewThumbnailCapture, driver: OverviewPreviewTestDriver
    ) async throws {
        let settled = XCTestExpectation(description: "Preview starts acknowledged")
        settled.expectedFulfillmentCount = count
        let previous = capture.onReadinessChange
        defer { capture.onReadinessChange = previous }
        capture.onReadinessChange = { settled.fulfill() }
        driver.completeAllStarts()
        guard await XCTWaiter.fulfillment(of: [settled], timeout: failureBound) == .completed else {
            throw OverviewPreviewTestWaitError.starts(count)
        }
    }

    func testWindowRemovalReleasesTheFrameFromEveryConsumer() async throws {
        let frame = try makeOverviewPreviewFrame()
        let driver = OverviewPreviewTestDriver()
        let owner = driver.makeCapture()
        let adopter = driver.makeCapture(consumer: .workspaceBarHover)
        defer {
            owner.clear()
            adopter.clear()
            driver.finish()
        }
        let window = handle(1)
        owner.reconcile(represented: [window], visible: [request(window)])
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        try await publish(frame, for: window, into: owner, driver: driver)
        owner.clear()
        try await driver.waitForStops(1)
        XCTAssertTrue(adopter.preview(for: window) === frame)
        var released: [WindowHandle] = []
        adopter.onPreview = { handle, preview in if preview == nil { released.append(handle) } }

        driver.coordinator.windowRemoved(window.token)

        XCTAssertNil(owner.retainedPreview(matching: window.token))
        XCTAssertNil(adopter.retainedPreview(matching: window.token))
        XCTAssertEqual(released.count, 1)
        XCTAssertTrue(released.first === window)
    }

    private func handle(_ windowId: Int) -> WindowHandle {
        WindowHandle(id: WindowToken(pid: 321, windowId: windowId))
    }

    private func request(_ handle: WindowHandle, width: Int = 80, height: Int = 60) -> OverviewPreviewRequest {
        OverviewPreviewRequest(handle: handle, pixelWidth: width, pixelHeight: height)
    }

    private func publish(
        _ frame: OverviewPreviewFrame,
        for handle: WindowHandle,
        into capture: OverviewThumbnailCapture,
        driver: OverviewPreviewTestDriver
    ) async throws {
        let stream = try XCTUnwrap(driver.streams.last { $0.request.handle === handle })
        let published = expectation(description: "frame published")
        let forward = capture.onPreview
        capture.onPreview = { candidate, preview in
            forward(candidate, preview)
            if candidate === handle, preview === frame { published.fulfill() }
        }
        stream.output.offer(frame)
        await fulfillment(of: [published], timeout: failureBound)
        capture.onPreview = forward
    }
}
