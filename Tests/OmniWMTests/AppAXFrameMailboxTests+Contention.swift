// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

extension AppAXFrameMailboxTests {
    func testNextLeaderFollowsTheWriterEvenWhenASkippedWindowDrainedFirst() {
        let mailbox = AppAXFrameMailbox()
        let generations = LockedWindowGenerationMap()
        let (low, mid, high, top) = (40, 41, 43, 45)
        let pid = pid_t(700_000 + mid)
        let frames = [low, mid, high, top].map {
            request(id: UInt64($0), windowId: $0, generations: generations, pid: pid)
        }
        XCTAssertNotNil(mailbox.enqueue(frames) { _ in }.drain)
        XCTAssertNil(mailbox.enqueue(frames) { _ in }.drain)
        XCTAssertEqual(mailbox.pendingCount, frames.count)
        func drained(_ windowIds: [Int], wrote writer: Int) -> [AXFrameApplyResult] {
            windowIds.map { windowId in
                let skipped = skippedFrameApplyResult(
                    for: request(id: UInt64(windowId), windowId: windowId, generations: generations, pid: pid),
                    reason: .cancelled
                )
                return AXFrameApplyResult(
                    requestId: skipped.requestId, pid: pid, windowId: windowId,
                    expectedWindow: skipped.expectedWindow, targetFrame: skipped.targetFrame,
                    currentFrameHint: nil, writeResult: skipped.writeResult, didAttemptWrite: windowId == writer
                )
            }
        }
        XCTAssertEqual(mailbox.nextLeader(after: drained([high, mid, top], wrote: mid)), high)
        XCTAssertEqual(mailbox.nextLeader(after: drained([high, mid, low], wrote: mid)), high)
        XCTAssertEqual(mailbox.nextLeader(after: drained([mid, top, high], wrote: top)), mid)
    }

    func testPartialReplacementPreservesResultOrderAcrossBatchSizes() throws {
        let mailbox = AppAXFrameMailbox()
        let generations = LockedWindowGenerationMap()
        let pid = pid_t(700_000)
        var nextId: UInt64 = 0
        func frame(_ windowId: Int) -> AppAXFrameWriteRequest {
            nextId += 1
            return request(id: nextId, windowId: windowId, generations: generations, pid: pid)
        }

        let (left, middle, right) = (41, 42, 43)
        for windows in [[left, middle, right], [left, middle]] {
            let active = frame(left)
            let first = try XCTUnwrap(mailbox.enqueue([active]) { _ in }.drain)
            let pending = windows.map(frame)
            var original: [[AXFrameApplyResult]] = []
            var replacement: [[AXFrameApplyResult]] = []
            let queued = mailbox.enqueue(pending) { original.append($0) }
            let newer = frame(middle)
            let replaced = mailbox.enqueue([newer]) { replacement.append($0) }
            XCTAssertNil(queued.drain)
            XCTAssertNil(replaced.drain)
            XCTAssertTrue(queued.deliveries.isEmpty)
            XCTAssertTrue(replaced.deliveries.isEmpty)

            let finished = mailbox.finish(
                drainId: first.id,
                results: [skippedFrameApplyResult(for: active, reason: .suppressed)]
            )
            finished.deliveries.forEach { $0.deliver() }
            XCTAssertTrue(original.isEmpty)
            XCTAssertTrue(replacement.isEmpty)
            let next = try XCTUnwrap(finished.drain)
            let results = next.items.map { skippedFrameApplyResult(for: $0.request, reason: .suppressed) }
            let settled = mailbox.finish(drainId: next.id, results: results)
            settled.deliveries.forEach { $0.deliver() }

            XCTAssertNil(settled.drain)
            XCTAssertEqual(original.map { $0.map(\.requestId) }, [pending.map(\.requestId)])
            XCTAssertEqual(replacement.map { $0.map(\.requestId) }, [[newer.requestId]])
            XCTAssertEqual(
                original.first?.map(\.writeResult.failureReason),
                windows.map { $0 == middle ? .cancelled : .suppressed }
            )
        }
    }

    func testEverySameAppWindowLeadsADrainWhileNewerFramesKeepArriving() throws {
        for windowIds in [[41, 42], [51, 52, 53]] {
            try assertEveryWindowLeadsOneContendedRound(windowIds)
        }
    }

    private func assertEveryWindowLeadsOneContendedRound(_ windowIds: [Int]) throws {
        let mailbox = AppAXFrameMailbox()
        let generations = LockedWindowGenerationMap()
        let pid = pid_t(700_000 + windowIds[0])
        var nextRequestId: UInt64 = 0
        func latestFrames() -> [AppAXFrameWriteRequest] {
            windowIds.map { windowId in
                nextRequestId += 1
                return request(id: nextRequestId, windowId: windowId, generations: generations, pid: pid)
            }
        }
        let opening = latestFrames()
        var submitted = [opening]
        var delivered: [[AXFrameApplyResult]] = []
        var drain = try XCTUnwrap(mailbox.enqueue(opening) { delivered.append($0) }.drain)
        var leaders: [Int] = []

        func execute(_ item: AppAXFrameMailbox.Item, submitDuringWrite: Bool) -> AXFrameApplyResult {
            applyFrameWriteRequest(item.request, pid: pid, generations: generations) { _, target, _, components, _ in
                if submitDuringWrite {
                    leaders.append(item.request.windowId)
                    let newer = latestFrames()
                    submitted.append(newer)
                    let held = mailbox.enqueue(newer) { delivered.append($0) }
                    XCTAssertNil(held.drain)
                    XCTAssertTrue(held.deliveries.isEmpty)
                }
                return AXFrameWriteResult(
                    observedFrame: target,
                    writeOrder: .sizeThenPosition,
                    sizeError: .success,
                    positionError: .success,
                    failureReason: nil,
                    components: components
                )
            }
        }

        for _ in windowIds.indices {
            let results = drain.items.map { execute($0, submitDuringWrite: true) }
            let finished = mailbox.finish(drainId: drain.id, results: results)
            finished.deliveries.forEach { $0.deliver() }
            drain = try XCTUnwrap(finished.drain)
            let latest = try XCTUnwrap(submitted.last)
            XCTAssertEqual(Set(drain.items.map(\.request.requestId)), Set(latest.map(\.requestId)))
        }

        let settled = drain.items.map { execute($0, submitDuringWrite: false) }
        let final = mailbox.finish(drainId: drain.id, results: settled)
        final.deliveries.forEach { $0.deliver() }
        XCTAssertNil(final.drain)
        XCTAssertEqual(mailbox.pendingCount, 0)
        XCTAssertEqual(mailbox.inFlightCount, 0)
        assertDeliveries(delivered, match: submitted, leaders: leaders, windowIds: windowIds)
    }

    private func assertDeliveries(
        _ delivered: [[AXFrameApplyResult]],
        match submitted: [[AppAXFrameWriteRequest]],
        leaders: [Int],
        windowIds: [Int]
    ) {
        XCTAssertEqual(Set(leaders), Set(windowIds), "\(windowIds)")
        XCTAssertEqual(delivered.map { $0.map(\.requestId) }, submitted.map { $0.map(\.requestId) })
        for results in delivered.dropLast() {
            XCTAssertEqual(results.filter(\.didAttemptWrite).count, 1)
            XCTAssertTrue(results.allSatisfy { $0.writeResult.failureReason == .cancelled })
        }
    }
}
