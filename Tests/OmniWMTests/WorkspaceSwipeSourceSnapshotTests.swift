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

    func testDestinationArrivingFirstWaitsForCombinedSourceWithoutStartingDuplicateOutgoingStreams() async throws {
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
        preview.startPresentationCaptures()
        preview.prefetch(shown: source + destination, upcoming: source, monitor: monitor)
        try await driver.waitForStarts(visibleCount + destination.count)
        let live = driver.streams.dropFirst(visibleCount)
        XCTAssertEqual(live.map(\.request.token), destination.map(\.token))
        let destinationStream = try XCTUnwrap(live.first)
        driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: destinationStream, into: capture)
        XCTAssertFalse(preview.isVisible)
        try await gate.deliver(image, finishing: snapshot)

        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === image)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(driver.streams.count, visibleCount + destination.count)
        XCTAssertEqual(destinationStream.stopCount, 0)
        XCTAssertNil(preview.contents[source[0].handle])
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
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === image)
        XCTAssertFalse(preview.isVisible)
        let content = try XCTUnwrap(preview.contents[destination[0].handle]?.first)
        XCTAssertNil(content.layer.contents)
        preview.startPresentationCaptures()
        try await driver.waitForStarts(source.count + destination.count * 2)
        let next = try XCTUnwrap(driver.streams.last)
        XCTAssertTrue(next.request.handle === destination[0].handle)
        next.completeStart()
        let frame = try await publishWorkspaceSwipeTestFrame(through: next, into: capture)
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(content.layer.contents as AnyObject? === frame.surface)
    }

    func testHeldSwipeRefreshesAndStopsAtCommitWithOneCaptureOutstanding() async throws {
        let gate = SnapshotGate()
        let preview = try makeSnapshotPreview(gate)
        defer {
            preview.stop()
            gate.finish()
        }
        let first = try makeSnapshotImage()
        let second = try makeSnapshotImage()
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(first, finishing: initial)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: [], monitor: monitor))
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === first)

        try await gate.waitForCapture()
        let refresh = try XCTUnwrap(preview.sourceSnapshotTask)
        preview.refreshSource(monitor: monitor)
        XCTAssertEqual(preview.sourceSnapshotTask, refresh)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === first)
        try await gate.deliver(second, finishing: refresh)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === second)
        XCTAssertEqual(gate.frames, [monitor.visibleFrame, monitor.visibleFrame])

        preview.refreshSource(monitor: monitor)
        let late = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.waitForCapture()
        preview.freezeSource()
        try await gate.deliver(first, finishing: late)
        preview.refreshSource(monitor: monitor)
        XCTAssertNil(preview.sourceSnapshotTask)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === second)
    }

    func testDestinationNeedsAllCurrentFramesEvenIfOnePublishesTwice() async throws {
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
        let destination = [item(2), item(3)]
        try await cachePictures(of: destination, in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertTrue(preview.begin(source: source, destination: destination, monitor: monitor))
        preview.startPresentationCaptures()
        try await driver.waitForStarts(destination.count * 2)
        driver.completeAllStarts()
        let first = try XCTUnwrap(driver.streams.dropFirst(destination.count).first)
        let last = try XCTUnwrap(driver.streams.last)
        for _ in destination {
            try await publishWorkspaceSwipeTestFrame(through: first, into: capture)
            XCTAssertFalse(preview.isVisible)
        }
        try await publishWorkspaceSwipeTestFrame(through: last, into: capture)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(driver.streams.count, destination.count * 2)
    }

    func testCommitBeforeLastIncomingFrameDoesNotRevealLater() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let destination = [item(2)]
        try await cachePictures(of: destination, in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: destination, monitor: monitor))
        preview.startPresentationCaptures()
        try await driver.waitForStarts(destination.count * 2)
        driver.completeAllStarts()
        XCTAssertFalse(preview.isVisible)
        preview.freezeSource()
        try await publishWorkspaceSwipeTestFrame(through: XCTUnwrap(driver.streams.last), into: capture)
        XCTAssertFalse(preview.isVisible)
    }

    func testChainedDestinationWarmsPastAnOldCachedFrame() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let upcoming = [item(3)]
        preview.warm(source: [], destination: upcoming, monitor: monitor)
        try await driver.waitForStarts(upcoming.count)
        driver.completeAllStarts()
        try await publishWorkspaceSwipeTestFrame(through: driver.streams[0], into: capture)
        try await driver.waitForStops(upcoming.count)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: [], monitor: monitor))

        preview.prefetch(shown: [], upcoming: upcoming, monitor: monitor)
        try await driver.waitForStarts(upcoming.count * 2)
        driver.completeAllStarts()
        let stream = try XCTUnwrap(driver.streams.last)
        let frame = try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        try await driver.waitForStops(upcoming.count * 2)
        XCTAssertTrue(preview.replace(source: [], destination: upcoming, monitor: monitor))
        let content = try XCTUnwrap(preview.contents[upcoming[0].handle]?.first)
        XCTAssertTrue(content.preview === frame)
    }

    func testChainTowardAnOldPictureMovesAtOnceAndFillsInWhenFresh() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let upcoming = [item(3)]
        try await cachePictures(of: upcoming, in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: [], monitor: monitor))
        XCTAssertTrue(preview.replace(source: [], destination: upcoming, monitor: monitor))
        XCTAssertTrue(preview.isVisible)
        let content = try XCTUnwrap(preview.contents[upcoming[0].handle]?.first)
        XCTAssertNil(content.layer.contents)
        try await driver.waitForStarts(upcoming.count * 2)
        driver.completeAllStarts()
        let frame = try await publishWorkspaceSwipeTestFrame(through: XCTUnwrap(driver.streams.last), into: capture)
        XCTAssertTrue(content.layer.contents as AnyObject? === frame.surface)
    }

    func testArrivingWindowWithoutAnyPictureKeepsTheSwipePending() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let destination = [item(2)]
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertFalse(preview.begin(source: [item(1)], destination: destination, monitor: monitor))
        try await cachePictures(of: destination, in: preview, capture: capture, driver: driver)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: destination, monitor: monitor))
        XCTAssertTrue(preview.isVisible)
    }

    func testArrivingWindowThatStopsDeliveringDoesNotHideTheSwipe() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let destination = [item(2)]
        try await cachePictures(of: destination, in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: destination, monitor: monitor))
        preview.startPresentationCaptures()
        try await driver.waitForStarts(destination.count * 2)
        XCTAssertFalse(preview.isVisible)
        let failed = expectation(description: "arriving stream failed")
        let onReadinessChange = capture.onReadinessChange
        capture.onReadinessChange = {
            onReadinessChange()
            if !capture.hasPendingFirstFrames { failed.fulfill() }
        }
        try XCTUnwrap(driver.streams.last).completeStart(error: CocoaError(.featureUnsupported))
        await fulfillment(of: [failed], timeout: failureBound)
        capture.onReadinessChange = onReadinessChange
        XCTAssertTrue(preview.isVisible)
    }

    func testContactTakesOnePictureAndRecognitionStartsTheRefresh() async throws {
        let gate = SnapshotGate()
        let preview = try makeSnapshotPreview(gate)
        defer {
            preview.stop()
            gate.finish()
        }
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        preview.refreshSource(monitor: monitor)
        XCTAssertNil(preview.sourceSnapshotTask)
        XCTAssertEqual(gate.frames, [monitor.visibleFrame])
        XCTAssertTrue(preview.begin(source: [item(1)], destination: [], monitor: monitor))
        preview.refreshSource(monitor: monitor)
        XCTAssertNotNil(preview.sourceSnapshotTask)
    }

    func testPictureFromBeforeALongRestIsRetakenAtRecognition() async throws {
        let gate = SnapshotGate()
        var time = DispatchTime.now()
        let preview = try makeSnapshotPreview(gate, now: { time })
        defer {
            preview.stop()
            gate.finish()
        }
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        let beat = WorkspaceSwipeDisplaySnapshot.refreshInterval
        time = time + beat + beat
        XCTAssertFalse(preview.begin(source: [item(1)], destination: [], monitor: monitor))
        let retake = try XCTUnwrap(preview.sourceSnapshotTask)
        let current = try makeSnapshotImage()
        try await gate.deliver(current, finishing: retake)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: [], monitor: monitor))
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === current)
    }

    func testExpiredContactStillInFlightAtRecognitionCannotSupplyTheLeavingPage() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        var time = DispatchTime.now()
        let preview = try makeSnapshotPreview(gate, capture: capture, now: { time })
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let destination = [item(2)]
        try await cachePictures(of: destination, in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let contact = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.waitForCapture()
        let beat = WorkspaceSwipeDisplaySnapshot.refreshInterval
        time = time + beat + beat
        XCTAssertFalse(preview.begin(source: [], destination: destination, monitor: monitor))
        XCTAssertEqual(preview.sourceSnapshotTask, contact)
        try await gate.deliver(makeSnapshotImage(), finishing: contact)
        XCTAssertNil(preview.presentedSourceSnapshot)
        XCTAssertTrue(preview.begin(source: [], destination: destination, monitor: monitor))
        let retake = try XCTUnwrap(preview.sourceSnapshotTask)
        let fresh = try makeSnapshotImage()
        try await gate.deliver(fresh, finishing: retake)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === fresh)
        XCTAssertFalse(preview.isVisible)
    }

    func testKeyboardSlideCannotUseCombinedPagesOldWindowWhileWarmupIsOutstanding() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let left = item(1)
        let incoming = item(2)
        try await cachePictures(of: [left, incoming], in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertTrue(preview.begin(source: [left], destination: [incoming], monitor: monitor))
        XCTAssertFalse(preview.isVisible)
        preview.stop()
        preview.warm(source: [], destination: [left], monitor: monitor)
        XCTAssertTrue(capture.hasPendingFirstFrames)
        let offset = NSScreen.screens.reduce(CGRect.zero) { $0.union($1.frame) }.maxX + monitor.frame.width
        let page = monitor.visibleFrame.offsetBy(dx: offset, dy: 0)
        let returning = WorkspaceSwipePreview.Item(handle: left.handle, frame: left.frame.offsetBy(dx: offset, dy: 0))
        preview.prepare(source: [], destination: [returning], monitor: monitor, workingFrame: page)
        XCTAssertFalse(preview.begin(source: [], destination: [returning], monitor: monitor, workingFrame: page))
        XCTAssertNil(preview.contents[left.handle])
    }

    func testClosedUncachedSourceIsReleasedAfterCombinedCapture() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let destination = [item(2)]
        try await cachePictures(of: destination, in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        weak var closedDuring: WindowHandle?
        weak var closedAfter: WindowHandle?
        do {
            let first = item(1)
            let last = item(3)
            closedDuring = first.handle
            closedAfter = last.handle
            XCTAssertTrue(preview.begin(source: [first, last], destination: destination, monitor: monitor))
            XCTAssertFalse(preview.isVisible)
            preview.remove(token: first.token)
            preview.stop()
            preview.remove(token: last.token)
        }
        XCTAssertNil(closedDuring)
        XCTAssertNil(closedAfter)
    }

    func testWindowsOfAPageLeftAsOnePictureAreRetakenOnceAfterwards() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let left = [item(1)]
        try await cachePictures(of: left, in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        XCTAssertTrue(preview.begin(source: left, destination: [], monitor: monitor))
        preview.stop()
        try await cachePictures(of: left, in: preview, capture: capture, driver: driver)
        XCTAssertEqual(driver.streams.count, left.count * 2)
        preview.warm(source: left, destination: [], monitor: monitor)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertEqual(driver.streams.count, left.count * 2)
    }

    func testReversingAChainHoldsThePresentedPairUntilAFreshReturnFrame() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .workspaceSwipe, adoptsProvisionalPreviews: false)
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        let outgoing = item(1)
        let incoming = item(2)
        let original = WorkspaceDescriptor.ID()
        try await cachePictures(of: [incoming], in: preview, capture: capture, driver: driver)
        preview.captureSource(monitor: monitor, sourceWorkspace: original)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        let image = try makeSnapshotImage()
        try await gate.deliver(image, finishing: initial)
        XCTAssertTrue(preview.begin(
            source: [outgoing], destination: [incoming], monitor: monitor, sourceWorkspace: original
        ))
        preview.startPresentationCaptures()
        try await driver.waitForStarts(2)
        let live = try XCTUnwrap(driver.streams.last)
        live.completeStart()
        try await publishWorkspaceSwipeTestFrame(through: live, into: capture)
        let previous = try XCTUnwrap(preview.contents[incoming.handle]?.first?.layer.superlayer)
        let root = try XCTUnwrap(previous.superlayer)
        let originalPage = try XCTUnwrap(root.sublayers?.first { $0.contents as AnyObject? === image })
        let stride = monitor.visibleFrame.height
        let quarter = stride / 4
        preview.update(
            sourceOffset: CGVector(dx: 0, dy: stride - quarter),
            destinationOffset: CGVector(dx: 0, dy: -quarter)
        )
        preview.prefetch(shown: [outgoing, incoming], upcoming: [outgoing], monitor: monitor)
        XCTAssertFalse(capture.hasPendingFirstFrames)
        XCTAssertTrue(preview.replace(
            source: [incoming], destination: [outgoing], monitor: monitor, destinationWorkspace: original
        ))
        preview.freezeSource()
        let returning = try XCTUnwrap(preview.contents[outgoing.handle]?.first)
        XCTAssertNil(returning.layer.contents)
        XCTAssertTrue(previous.superlayer === root)
        XCTAssertNil(returning.layer.superlayer?.superlayer)
        let half = stride / 2
        preview.update(sourceOffset: CGVector(dx: 0, dy: -half), destinationOffset: CGVector(dx: 0, dy: half))
        let presentedSource = previous.affineTransform()
        let presentedDestination = originalPage.affineTransform()
        XCTAssertEqual(presentedSource, CGAffineTransform(translationX: 0, y: -half))
        XCTAssertEqual(presentedDestination, CGAffineTransform(translationX: 0, y: half))
        XCTAssertFalse(previous.isHidden)
        try await driver.waitForStarts(3)
        let next = try XCTUnwrap(driver.streams.last)
        XCTAssertTrue(next.request.handle === outgoing.handle)
        next.completeStart()
        let fresh = try await publishWorkspaceSwipeTestFrame(through: next, into: capture)
        XCTAssertTrue(returning.layer.contents as AnyObject? === fresh.surface)
        XCTAssertNil(previous.superlayer)
        XCTAssertTrue(returning.layer.superlayer?.superlayer === root)
        let sourcePage = try XCTUnwrap(preview.contents[incoming.handle]?.first?.layer.superlayer)
        XCTAssertEqual(sourcePage.affineTransform(), presentedSource)
        XCTAssertEqual(returning.layer.superlayer?.affineTransform(), presentedDestination)
        XCTAssertEqual(returning.layer.superlayer?.isHidden, false)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(live.stopCount, 0)
    }

    func testRefreshBudgetMustCoverTheDisplayedAndInFlightImagesTogether() async throws {
        let gate = SnapshotGate()
        let driver = OverviewPreviewTestDriver()
        let image = try makeSnapshotImage()
        let single = image.bytesPerRow * image.height
        let budget = single + single
        let capture = driver.makeCapture(
            consumer: .workspaceSwipe, adoptsProvisionalPreviews: false, maximumRetainedBytes: budget
        )
        let preview = try makeSnapshotPreview(gate, capture: capture)
        defer {
            preview.stop()
            gate.finish()
            driver.finish()
        }
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(image, finishing: initial)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: [], monitor: monitor))
        XCTAssertEqual(capture.budgetUsage.reservedBytes, single)
        let competing = try XCTUnwrap(capture.reserveSnapshot(bytes: single))
        preview.refreshSource(monitor: monitor)
        XCTAssertNil(preview.sourceSnapshotTask)
        XCTAssertEqual(gate.frames, [monitor.visibleFrame])
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === image)
        XCTAssertEqual(capture.budgetUsage.reservedBytes, budget)
        XCTAssertTrue(competing.resize(to: 0))
        XCTAssertEqual(capture.budgetUsage.reservedBytes, single)
        preview.refreshSource(monitor: monitor)
        let resumed = try XCTUnwrap(preview.sourceSnapshotTask)
        let next = try makeSnapshotImage()
        try await gate.deliver(next, finishing: resumed)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === next)
    }

    func testMissedRefreshKeepsCurrentImageUntilTheNextBeatButPermissionLossHidesIt() async throws {
        let gate = SnapshotGate()
        let preview = try makeSnapshotPreview(gate)
        defer {
            preview.stop()
            gate.finish()
        }
        let first = try makeSnapshotImage()
        let second = try makeSnapshotImage()
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(first, finishing: initial)
        XCTAssertTrue(preview.begin(source: [item(1)], destination: [], monitor: monitor))

        preview.refreshSource(monitor: monitor)
        let missed = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(nil, finishing: missed)
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === first)

        preview.refreshSource(monitor: monitor)
        let resumed = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.deliver(second, finishing: resumed)
        XCTAssertTrue(preview.isVisible)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === second)

        preview.refreshSource(monitor: monitor)
        let denied = try XCTUnwrap(preview.sourceSnapshotTask)
        gate.granted = false
        try await gate.deliver(first, finishing: denied)
        XCTAssertNil(preview.sourceSnapshotTask)
        XCTAssertFalse(preview.isVisible)
        XCTAssertTrue(preview.presentedSourceSnapshot as AnyObject? === second)
    }

    func testNoRefreshOrRevealWhenPermissionChangesDuringCapture() async throws {
        let gate = SnapshotGate()
        let preview = try WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), backdrop: makeBackdrop(), hasCaptureAccess: { gate.granted },
            captureDisplay: { _, frame in await gate.capture(frame) }
        )
        defer {
            preview.stop()
            gate.finish()
        }
        preview.captureSource(monitor: monitor)
        let initial = try XCTUnwrap(preview.sourceSnapshotTask)
        try await gate.waitForCapture()
        gate.granted = false
        try await gate.deliver(makeSnapshotImage(), finishing: initial)
        preview.refreshSource(monitor: monitor)
        XCTAssertNil(preview.sourceSnapshotTask)
        XCTAssertFalse(preview.begin(source: [], destination: [], monitor: monitor))
        XCTAssertFalse(preview.isVisible)
        XCTAssertNil(preview.presentedSourceSnapshot)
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

    private actor PictureSource: WorkspaceSwipePictureSource {
        let ordered: [UInt32]
        let picture: CGImage
        private(set) var requests: [[UInt32]] = []
        private(set) var queries = 0

        init(ordered: [UInt32], picture: CGImage) {
            self.ordered = ordered
            self.picture = picture
        }

        func windows(in _: CGRect) -> [UInt32] {
            queries += 1
            return ordered
        }

        func image(in _: CGRect, scale _: CGFloat, windows: consuming [UInt32]) -> CGImage? {
            requests.append(windows)
            return picture
        }
    }

    func testDisplayCaptureOmitsExcludedSurfacesWithoutChangingOrder() async throws {
        let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        let front: UInt32 = 1
        let overlay: UInt32 = 2
        let back: UInt32 = 3
        registry.registerWindowNumber(
            surfaceId: name, policy: SurfacePolicy(
                kind: .workspaceSwipe, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            ), windowNumber: Int(overlay), frameProvider: { nil }, visibilityProvider: { true }
        )
        let picture = try makeSnapshotImage()
        let worker = PictureSource(ordered: [front, overlay, back], picture: picture)
        let image = await WorkspaceSwipeDisplaySnapshot.capture(
            monitor: monitor, frame: monitor.visibleFrame, registry: registry, worker: worker,
            permission: ScreenCapturePermissionMonitor(preflight: { true })
        )
        let requests = await worker.requests
        XCTAssertTrue(image === picture)
        XCTAssertEqual(requests, [[front, back]])
    }

    func testDisplayCaptureWithoutPermissionNeverAsksForWindowsOrPictures() async throws {
        let worker = try PictureSource(ordered: [1], picture: makeSnapshotImage())
        let image = await WorkspaceSwipeDisplaySnapshot.capture(
            monitor: monitor, frame: monitor.visibleFrame, registry: OwnedWindowRegistry(), worker: worker,
            permission: ScreenCapturePermissionMonitor(preflight: { false })
        )
        let requests = await worker.requests
        let queries = await worker.queries
        XCTAssertNil(image)
        XCTAssertEqual(queries, 0)
        XCTAssertTrue(requests.isEmpty)
    }

    private func makeSnapshotPreview(
        _ gate: SnapshotGate, capture: OverviewThumbnailCapture? = nil,
        now: @escaping @MainActor () -> DispatchTime = { .now() }
    ) throws -> WorkspaceSwipePreview {
        try WorkspaceSwipePreview(
            ownedWindowRegistry: OwnedWindowRegistry(), previewCapture: capture,
            backdrop: makeBackdrop(),
            hasCaptureAccess: { gate.granted },
            captureDisplay: { _, frame in await gate.capture(frame) },
            now: now
        )
    }

    private func cachePictures(
        of items: [WorkspaceSwipePreview.Item], in preview: WorkspaceSwipePreview, capture: OverviewThumbnailCapture,
        driver: OverviewPreviewTestDriver
    ) async throws {
        let started = driver.streams.count
        preview.warm(source: [], destination: items, monitor: monitor)
        try await driver.waitForStarts(started + items.count)
        driver.completeAllStarts()
        for stream in driver.streams.dropFirst(started) {
            try await publishWorkspaceSwipeTestFrame(through: stream, into: capture)
        }
        try await driver.waitForStops(started + items.count)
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
    final class SnapshotGate {
        var granted = true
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
